#!/usr/bin/env bash
# [boom-ustt] #64: make the F2 SPEC disks from FireMarshal's spec17-intrate-test-f2 image, each with a
# /spec-benchmarks list for run-spec.sh. x264's test input is ~440 billion instructions, about 70% of the suite,
# so it runs as its own disk on fewer configs (user, 2026-12-08).
#
#   mkdisks.sh OUTDIR   ->  OUTDIR/spec9.img (all but x264), OUTDIR/x264.img, OUTDIR/smoke.img (502.gcc_r,
#                           under a second of target time, for run-final.sh's boot check), OUTDIR/xz.img
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
img=$here/../../../software/firemarshal/images/firechip/spec17-intrate-test-f2/spec17-intrate-test-f2.img
out=${1:?usage: mkdisks.sh OUTDIR}
mkdir -p "$out"
mk() { # name benchmarks...
  local d=$out/$1.img l; shift
  l=$(mktemp)
  printf '%s\n' "$@" > "$l"
  cp "$img" "$d"
  /sbin/debugfs -w -R "write $l spec-benchmarks" "$d" > /dev/null
  rm -f "$l"
  echo "$d: $(/sbin/debugfs -R 'cat /spec-benchmarks' "$d" 2>/dev/null | tr '\n' ' ')"
}
mk spec9 500.perlbench_r 502.gcc_r 505.mcf_r 520.omnetpp_r 523.xalancbmk_r 531.deepsjeng_r 541.leela_r \
  548.exchange2_r 557.xz_r
mk x264 525.x264_r
mk smoke 502.gcc_r
# A single benchmark, to rerun one that a config's spec9 run timed out on.
mk xz 557.xz_r
