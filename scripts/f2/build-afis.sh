#!/usr/bin/env bash
# [boom-ustt] Build F2 AFIs on the shared build instance, one after another (#64).
#
# Runs ON the instance, from a directory holding a git clone of aws-fpga-firesim-f2/
# (hdk_setup.sh fetches IP with git-lfs) plus build-bitstream.sh, COMMIT, and the
# cl_<quintuplet> directories from scripts/f2/gen-rtl.sh.
# For each config: Vivado (FireSim's build-bitstream.sh), upload the DCP tarball
# to the course bucket's team folder, submit create-fpga-image, keep the reports,
# then prune the checkpoints. Stops the chain at the first failure.
#
#   build-afis.sh [--shutdown] <ChipyardConfig>[@<option>,...]...
#
# --shutdown: power off when done (or on failure). The instance's
# shutdown behaviour is "stop", so this stops it rather than terminating it.
# Per-config options, for an image that missed timing (Vivado reproduces the
# same placement from the same inputs, so a plain rebuild misses again):
#   place=<directive>  placement directive instead of the HDK's SSI_SpreadLogic_high
#   postroute          one more phys_opt_design (AggressiveExplore) after routing,
#                      which the HDK's build_level_1_cl.tcl doesn't run
# e.g. MegaBoomV3NoPrefetchConfig@place=Explore,postroute
# Needs ~/.f2_flow.env with F2_S3_BUCKET and F2_S3_PREFIX; the bucket name stays
# out of this repo.

set -u
shutdown=0
if [ "${1:-}" = --shutdown ]; then shutdown=1; shift; fi
[ $# -gt 0 ] || { sed -n '2,23p' "$0"; exit 2; }

top=$(cd "$(dirname "$0")" && pwd)
awsfpga=$top/aws-fpga-firesim-f2
designs=$awsfpga/hdk/cl/developer_designs
results=$top/results
mkdir -p "$results"
log=$results/progress.log
commit=$(cat "$top/COMMIT" 2>/dev/null || echo unknown)
# shellcheck source=platform-config.sh
source "$top/platform-config.sh"
FREQ=50
STRATEGY=TIMING

# shellcheck source=/dev/null
source ~/.f2_flow.env
prefix=$F2_S3_PREFIX/boom-ustt
# A tmux or non-login shell doesn't have Vivado on PATH.
VIVADO_SETTINGS=${VIVADO_SETTINGS:-$(ls -d /opt/Xilinx/20*/Vivado/settings64.sh 2>/dev/null | sort -V | tail -1)}
# shellcheck source=/dev/null
# Xilinx's settings scripts read unset variables (PYTHONPATH), so relax -u around them.
if [ -n "$VIVADO_SETTINGS" ]; then set +u; source "$VIVADO_SETTINGS"; set -u; fi
say() { echo "$(date '+%F %T') $*" | tee -a "$log"; }

mon=
finish() {
  # Stop the memory sampler too: a failure between its start and Vivado's end would leave it running.
  [ -n "$mon" ] && kill "$mon" 2>/dev/null
  say "chain finished rc=$1"
  # Publish the log so a watcher off the instance can report the result once it stops.
  echo "$1" > "$results/rc"
  aws s3 cp "$log" "s3://$F2_S3_BUCKET/$prefix/status/progress.log" >/dev/null 2>&1
  aws s3 cp "$results/rc" "s3://$F2_S3_BUCKET/$prefix/status/rc" >/dev/null 2>&1
  if [ $shutdown = 1 ]; then say "shutting down"; sudo shutdown -h +1; fi
  exit "$1"
}

# Fail fast if the bucket isn't writable, before hours of Vivado.
echo "boom-ustt $commit $(date)" > "$results/s3-check.txt"
aws s3 cp "$results/s3-check.txt" "s3://$F2_S3_BUCKET/$prefix/s3-check.txt" >/dev/null 2>>"$log" \
  || { say "S3 write check FAILED"; finish 1; }
command -v vivado >/dev/null || { say "vivado not found (set VIVADO_SETTINGS)"; finish 1; }
git -C "$awsfpga" rev-parse --git-dir >/dev/null 2>&1 \
  || { say "$awsfpga is not a git clone; hdk_setup.sh needs one (git-lfs fetches hdk/common/ip)"; finish 1; }
aws s3 rm "s3://$F2_S3_BUCKET/$prefix/status/rc" >/dev/null 2>&1
say "start commit=$commit configs=[$*] base_platform=$F2_BASE_PLATFORM_CONFIG freq=${FREQ}MHz strategy=$STRATEGY $(vivado -version | head -1)"

for spec in "$@"; do
  C=${spec%%@*}
  opts=; [ "$spec" != "$C" ] && opts=${spec#*@}
  place=; postroute=0
  for o in ${opts//,/ }; do
    case $o in
      place=?*) place=${o#place=} ;;
      postroute) postroute=1 ;;
      *) say "$C: unknown option $o"; finish 1 ;;
    esac
  done
  P=$(platform_config "$C")
  q=f2-firesim-FireSim-WithDefaultFireSimBridges_WithFireSimTestChipConfigTweaks_chipyard.$C-$P
  cl=$designs/cl_$q
  out=$results/$C
  mkdir -p "$out"
  [ -d "$cl/design" ] || { say "$C: no cl dir"; finish 1; }
  # Per-image commit from gen-rtl.sh; COMMIT is the fallback for older directories.
  img_commit=$(cat "$cl/BOOM_USTT_COMMIT" 2>/dev/null || echo "$commit")

  # Sample memory once a minute; record the peak.
  ( peak=0; while :; do
      u=$(free -m | awk '/^Mem:/ {print $3}'); s=$(free -m | awk '/^Swap:/ {print $3}')
      t=$((u + s)); [ $t -gt $peak ] && peak=$t
      echo "$(date '+%F %T') mem_used_mb=$u swap_used_mb=$s peak_mb=$peak" >> "$out/memory.log"
      sleep 60; done ) &
  mon=$!

  s=$(date +%s)
  say "$C: vivado start commit=$img_commit platform=$P place=${place:-default} postroute=$postroute"
  cp -f "$awsfpga/../build-bitstream.sh" "$cl/"
  # The options patch this image's own copies of the scripts, from a saved original,
  # so a rerun without them builds as the HDK does.
  if [ -n "$place" ]; then
    sed -i "s|^\(\./aws_build_dcp_from_cl\.py .*\)$|\1 --place $place|" "$cl/build-bitstream.sh"
    grep -q -- "--place $place" "$cl/build-bitstream.sh" || { say "$C: could not set the placement directive"; finish 1; }
  fi
  l1=$cl/build/scripts/build_level_1_cl.tcl
  [ -f "$l1.orig" ] || cp "$l1" "$l1.orig"
  cp -f "$l1.orig" "$l1"
  if [ $postroute = 1 ]; then
    sed -i '/^route_design -directive/a phys_opt_design -directive AggressiveExplore' "$l1"
    grep -q '^phys_opt_design -directive AggressiveExplore$' "$l1" || { say "$C: could not add the post-route phys_opt"; finish 1; }
  fi
  "$cl/build-bitstream.sh" --cl_dir "$cl" --frequency $FREQ --strategy $STRATEGY > "$out/vivado.log" 2>&1
  rc=$?
  kill $mon 2>/dev/null; mon=
  say "$C: vivado exit=$rc wall=$(( $(date +%s) - s ))s $(tail -1 "$out/memory.log")"

  # Keep the reports whatever happened.
  cp -rf "$cl/build/reports" "$out/" 2>/dev/null
  cp -f "$cl"/build/scripts/*.log "$out/" 2>/dev/null
  [ $rc = 0 ] || { dmesg 2>/dev/null | grep -i -E "killed process|out of memory" | tail -3 >> "$log"; finish 1; }

  tar=$(ls -t "$cl"/build/checkpoints/*.tar 2>/dev/null | head -1)
  [ -n "$tar" ] || { say "$C: no DCP tarball"; finish 1; }
  key=$prefix/dcp/$C-$(date +%Y%m%d-%H%M%S).tar
  aws s3 cp "$tar" "s3://$F2_S3_BUCKET/$key" >/dev/null 2>>"$log" || { say "$C: upload FAILED"; finish 1; }
  aws ec2 create-fpga-image --region us-east-1 \
    --name "ustt-$C" \
    --description "boom-ustt $img_commit chipyard.$C $P ${FREQ}MHz $STRATEGY${opts:+ $opts}" \
    --input-storage-location "Bucket=$F2_S3_BUCKET,Key=$key" \
    --logs-storage-location "Bucket=$F2_S3_BUCKET,Key=$prefix/afi-logs/" \
    > "$out/create-fpga-image.json" 2>>"$log" || { say "$C: create-fpga-image FAILED"; finish 1; }
  say "$C: submitted $(tr -d '\n ' < "$out/create-fpga-image.json")"

  # The tarball is in S3 now; free the disk for the next build.
  rm -rf "$cl/build/checkpoints"
  say "$C: done, disk free $(df -h / | awk 'NR==2 {print $4}')"
done
finish 0
