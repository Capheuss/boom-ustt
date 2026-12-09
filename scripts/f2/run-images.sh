#!/usr/bin/env bash
# Runs ON the shared instance switched to f2.6xlarge (#64): load each AFI and run a bare-metal workload set on it.
# This does by hand what FireSim's manager does in infrasetup and runworkload on a localhost run farm
# (deploy/runtools/run_farm_deploy_managers.py and runtime_config.py, FireSim 1.22): build the AWS FPGA
# management tools, reserve hugepages, stop XRT's mpd, clear and load the slot, then start the host driver
# with the same plusargs. The manager isn't installed on the instance (lean flow, see build-afis.sh).
#
#   run-images.sh [--shutdown] [--smoke BIN] <name>=<agfi> ...
#   run-images.sh [--shutdown] --linux BOOTBIN DISK <name>=<agfi> ...
#
# <name> is a directory under ~/boom-ustt-f2/drivers/ holding FireSim-f2 and its shared libraries (the driver
# finds them through its $ORIGIN rpath). Binaries are ~/boom-ustt-f2/bin/*.riscv, the same files for every image.
# --smoke BIN: run BIN first on the first image and stop everything if it does not exit 0, before the full set.
# Results: ~/boom-ustt-f2/runs/<name>/<bench>/{uartlog,AUTOCOUNTER0.csv,rc,wall}; progress in runs/progress.log.
# --linux: instead of the bare-metal set, boot BOOTBIN (FireMarshal's -bin, kernel and OpenSBI) with DISK (its
# .img rootfs) as the block device, once per image, into runs/<name>/linux/. Each run gets a fresh copy of DISK,
# deleted afterwards, since the target writes to it. The image's boot command prints the results (run-spec.sh).
# With --shutdown, the results tarball and exit code go to the S3 status folder and the instance powers off.
#
# Env: T_RUN per-binary timeout in s (default 300; CoreMark-100 takes 16 s at 50 MHz), READRATE AutoCounter sample period in target cycles
# (default 1000; a sample is the counter's running total, so the last one is within READRATE cycles of the end).
# T_LINUX: timeout of one --linux run in s (default 10800). LINUX_TAG: its results directory under runs/<name>/
# (default linux), so runs with different disks keep separate results.
set -u
H=/home/ubuntu/boom-ustt-f2
R=$H/runs
L=$R/progress.log
mkdir -p "$R"
say() { echo "$(date -u '+%F %T') $*" | tee -a "$L"; }

shutdown=0; smoke=; linux_bin=; linux_disk=
while [ $# -gt 0 ]; do
  case $1 in
    --shutdown) shutdown=1; shift ;;
    --smoke) smoke=$2; shift 2 ;;
    --linux) linux_bin=$2; linux_disk=$3; shift 3 ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { echo "usage: run-images.sh [--shutdown] [--smoke BIN | --linux BOOTBIN DISK] <name>=<agfi> ..."; exit 2; }
if [ -n "$linux_bin" ]; then
  [ -f "$linux_bin" ] && [ -f "$linux_disk" ] || { echo "--linux: $linux_bin or $linux_disk not found"; exit 2; }
fi

finish() {
  local rc=$1
  say "run finished rc=$rc"
  if [ $shutdown = 1 ]; then
    . ~/.f2_flow.env   # S3 bucket and team prefix, kept out of the repo
    tar czf "$H/runs.tgz" -C "$H" runs
    aws s3 cp "$H/runs.tgz" "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs.tgz" > /dev/null
    aws s3 cp "$L" "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs-progress.log" > /dev/null
    echo $rc | aws s3 cp - "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs-rc" > /dev/null
    sudo shutdown -h +1
  fi
  exit "$rc"
}

# One-time setup per boot.
say "setup"
( cd "$H/aws-fpga-firesim-f2" && source sdk_setup.sh ) > "$R/sdk_setup.log" 2>&1 || { say "sdk_setup failed, see sdk_setup.log"; finish 1; }
command -v fpga-load-local-image > /dev/null || { say "fpga-load-local-image not on PATH after sdk_setup"; finish 1; }
sudo systemctl stop mpd 2>/dev/null
want=16   # FireSim's HUGEPAGES_PER_SIM (8) for one sim, plus its 8 of slack
[ "$(cat /proc/sys/vm/nr_hugepages)" -ge $want ] || sudo sysctl -w vm.nr_hugepages=$want > /dev/null
got=$(cat /sys/kernel/mm/hugepages/hugepages-2048kB/nr_hugepages)
[ "$got" -ge $want ] || { say "only $got of $want hugepages reserved"; finish 1; }
say "setup done: hugepages=$got"

load() { # agfi [out dir]
  sudo fpga-clear-local-image -S 0 -A > /dev/null
  until sudo fpga-describe-local-image -S 0 -R -H | grep -q cleared; do sleep 1; done
  sudo fpga-load-local-image -S 0 -I "$1" -A > /dev/null
  timeout 600 bash -c 'until sudo fpga-describe-local-image -S 0 -R -H | grep -q loaded; do sleep 1; done' || return 1
  # As the Coral project's f2_run.sh does: check the slot reports this AGFI, not just that something loaded.
  local d; d=$(sudo fpga-describe-local-image -S 0 -H)
  [ -n "${2:-}" ] && echo "$d" > "$2/loaded.txt"
  echo "$d" | grep -q "$1"
}

# The FPGA keeps the simulation's state after the driver exits: a second run on the same load can
# deadlock at target cycle 0 or hang at startup (seen on the baseline's fourth run). FireSim's manager
# flashes the slot before every simulation, so do the same before every binary (about 20 s each).
run_one() { # name agfi bin -> rc
  local d=$H/drivers/$1 b; b=$(basename "$3" .riscv)
  local o=$R/$1/$b
  mkdir -p "$o"
  load "$2" "$o" || { say "$1 $b: $2 did not load or is not the image on slot 0"; return 1; }
  local s; s=$(date +%s)
  ( cd "$d" && timeout "${T_RUN:-300}" sudo ./FireSim-f2 +permissive \
      +autocounter-readrate="${READRATE:-1000}" +autocounter-filename-base="$o/AUTOCOUNTER" \
      +permissive-off +prog0="$3" ) > "$o/uartlog" 2>&1
  local rc=$?
  echo $rc > "$o/rc"; echo $(( $(date +%s) - s )) > "$o/wall"
  sudo chown -R ubuntu:ubuntu "$o"
  local c; c=$(sed -n 's/^mcycle = \([0-9]*\)$/\1/p' "$o/uartlog" | tail -1)
  say "$1 $b rc=$rc wall=$(cat "$o/wall")s mcycle=${c:-none}"
  return $rc
}

run_linux() { # name agfi -> rc
  local d=$H/drivers/$1 o=$R/$1/${LINUX_TAG:-linux}
  mkdir -p "$o"
  load "$2" "$o" || { say "$1 linux: $2 did not load or is not the image on slot 0"; return 1; }
  cp "$linux_disk" "$o/disk.img" || { say "$1 linux: could not copy $linux_disk"; return 1; }
  local s; s=$(date +%s)
  ( cd "$d" && timeout "${T_LINUX:-10800}" sudo ./FireSim-f2 +permissive \
      +blkdev0="$o/disk.img" +blkdev-log0="$o/blkdev-log0" \
      +permissive-off +prog0="$linux_bin" ) > "$o/uartlog" 2>&1 < /dev/null
  local rc=$?
  echo $rc > "$o/rc"; echo $(( $(date +%s) - s )) > "$o/wall"
  rm -f "$o/disk.img"
  sudo chown -R ubuntu:ubuntu "$o"
  say "$1 ${LINUX_TAG:-linux} rc=$rc wall=$(cat "$o/wall")s hpm=$(grep -c '^HPM ' "$o/uartlog") done=$(grep -c '^SPEC_DONE' "$o/uartlog")"
  return $rc
}

rc=0
first=1
for spec in "$@"; do
  name=${spec%%=*}; agfi=${spec#*=}
  [ -x "$H/drivers/$name/FireSim-f2" ] || { say "$name: no driver in drivers/$name"; finish 1; }
  say "$name: $agfi"
  if [ $first = 1 ] && [ -n "$smoke" ]; then
    run_one "$name" "$agfi" "$H/bin/$smoke" || { say "smoke test failed on $name; stopping"; finish 1; }
    say "smoke test passed on $name"
  fi
  first=0
  if [ -n "$linux_bin" ]; then
    run_linux "$name" "$agfi" || rc=1
    continue
  fi
  for bin in "$H"/bin/*.riscv; do
    run_one "$name" "$agfi" "$bin" || rc=1
  done
done
finish $rc
