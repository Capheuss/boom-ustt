#!/usr/bin/env bash
# [boom-ustt] Generate FireSim F2 build inputs on an ECE server (#64).
#
# For each Chipyard config, runs FireSim's replace-rtl: Chipyard elaboration,
# Golden Gate, then copies FireSim-generated.sv, .defines.vh and the .xdc files
# into aws-fpga-firesim-f2/hdk/cl/developer_designs/cl_<quintuplet>/, and links
# the host driver into its driver/ directory. scripts/f2/build-afis.sh then
# runs Vivado on those directories on the build instance.
#
#   scripts/f2/gen-rtl.sh <ChipyardConfig>...
#
# The driver links the aws-fpga SDK's static libraries; build them once first
# (see project-docs/aws-f2-firesim.md, "Build inputs on the ECE servers").
# Progress: logs/64-f2/progress.log; per-config logs: logs/64-f2/gen-<config>.log.

set -u
[ $# -gt 0 ] || { sed -n '2,15p' "$0"; exit 2; }
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
# shellcheck source=platform-config.sh
source "$root/scripts/f2/platform-config.sh"
designs=sims/firesim/platforms/f2/aws-fpga-firesim-f2/hdk/cl/developer_designs
mkdir -p logs/64-f2
L=logs/64-f2/progress.log
echo "$(date) start commit=$(git rev-parse --short HEAD) dirty=[$(git status --short --untracked-files=no | tr '\n' ' ')]" >> "$L"
rc_all=0
for C in "$@"; do
  T=WithDefaultFireSimBridges_WithFireSimTestChipConfigTweaks_chipyard.$C
  P=$(platform_config "$C")
  s=$(date +%s)
  # Golden Gate reads the AutoCounter module list from its output directory.
  gen=sims/firesim/sim/generated-src/f2/f2-firesim-FireSim-$T-$P
  mods=$(autocounter_modules "$C")
  if [ -n "$mods" ]; then mkdir -p "$gen" && echo "$mods" > "$gen/autocounter-covermodules.txt"; fi
  # ./ustt provides the Chipyard environment; these two are what FireSim's env.sh adds on top.
  FIRESIM_ENV_SOURCED=1 FS_DIR=$root/sims/firesim ./ustt make -C sims/firesim/sim PLATFORM=f2 TARGET_PROJECT=firesim \
    TARGET_PROJECT_MAKEFRAG="$root/generators/firechip/chip/src/main/makefrag/firesim" DESIGN=FireSim \
    TARGET_CONFIG="$T" PLATFORM_CONFIG=$P replace-rtl > "logs/64-f2/gen-$C.log" 2>&1
  rc=$?
  [ $rc = 0 ] || rc_all=1
  cl=$designs/cl_f2-firesim-FireSim-$T-$P
  # The commit this image is generated from; build-afis.sh puts it in the AFI description.
  [ -d "$cl" ] && echo "$(git rev-parse --short HEAD)$([ -n "$(git status --porcelain --untracked-files=no)" ] && echo ' (dirty)')" > "$cl/BOOM_USTT_COMMIT"
  echo "$(date) $C exit=$rc wall=$(( $(date +%s) - s ))s design=[$(ls "$cl/design" 2>/dev/null | tr '\n' ' ')] driver=[$(ls "$cl/driver" 2>/dev/null)] platform=$P autocounters=[$(grep -o "\[AutoCounter\] selected [0-9]* signals" "logs/64-f2/gen-$C.log" | tail -1)]" >> "$L"
done
echo "$(date) ALL DONE" >> "$L"
exit $rc_all
