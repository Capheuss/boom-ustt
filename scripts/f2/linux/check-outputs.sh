#!/usr/bin/env bash
# [boom-ustt] #64: check a SPEC disk after a QEMU run against SPEC's reference outputs, with SPEC's specdiff.
#
#   check-outputs.sh DISK.img     (SPEC_DIR set to the installed kit; run through ./ustt)
#
# run-spec.sh keeps each benchmark's stdout in /output/<bench>.stdout, one chunk per command, each chunk opened
# by the "Running: ..." line speckle's run.sh echoes. Chunk i is compared with the file the i-th command of
# speckle's .test.cmd redirects to. Every other reference file (gcc's .s, mcf.out, omnetpp's .sca, exchange2's
# s.txt) is one the benchmark writes in its own directory, compared from there; x264's are made from its frame
# dumps with SPEC's host imagevalidate. Prints PASS/FAIL per file.
set -uo pipefail
disk=${1:?usage: check-outputs.sh DISK.img}
here=$(cd "$(dirname "$0")" && pwd)
cmds=$here/../../../software/spec2017/speckle/commands/intrate
: "${SPEC_DIR:?set SPEC_DIR}"
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
/sbin/debugfs -R "rdump /output $w" "$disk" > /dev/null 2>&1
rc=0
for f in "$w"/output/*.stdout; do
  b=$(basename "$f" .stdout)
  ref=$SPEC_DIR/benchspec/CPU/$b/data/test/output
  /sbin/debugfs -R "rdump /$b $w" "$disk" > /dev/null 2>&1
  mkdir -p "$w/$b"
  # stdout chunks, named after each command's redirect target
  mapfile -t outs < <(grep -v '^#' "$cmds/$b.test.cmd" | sed -n 's/.* > \([^ ]*\).*/\1/p')
  awk -v d="$w/chunks-$b" 'BEGIN{n=-1; system("mkdir -p " d)} /^Running: /{n++; next} n>=0{print > (d "/" n)}' "$f"
  i=0
  for o in "${outs[@]}"; do
    [ -f "$w/chunks-$b/$i" ] || : > "$w/chunks-$b/$i"
    cp "$w/chunks-$b/$i" "$w/$b/$o"
    i=$((i + 1))
  done
  # x264's references are imagevalidate's reports on three --dumpyuv frames, made by SPEC's validation step
  # (speckle's run.sh doesn't run it): run the host imagevalidate as SPEC's compare.cmd does.
  if [ "$b" = 525.x264_r ]; then
    for fr in 50 100 155; do
      ( cd "$w/$b" && "$SPEC_DIR/benchspec/CPU/$b/run/run_base_test_host-m64.0000/imagevalidate_525_base.host-m64" \
          -avg -threshold 0.5 -maxthreshold 20 "frame_$fr.yuv" "$SPEC_DIR/benchspec/CPU/$b/data/test/compare/frame_$fr.org.tga" \
          > "imagevalidate_frame_$fr.out" 2> /dev/null )
    done
    tol="--reltol 0.085"
  else
    tol=
  fi
  for r in "$ref"/*; do
    n=$(basename "$r")
    if [ ! -f "$w/$b/$n" ]; then echo "FAIL $b $n missing"; rc=1; continue; fi
    if "$SPEC_DIR/bin/specdiff" -m -l 10 $tol "$r" "$w/$b/$n" > "$w/diff" 2>&1; then
      echo "PASS $b $n"
    else
      echo "FAIL $b $n"; head -5 "$w/diff" | sed 's/^/    /'; rc=1
    fi
  done
done
exit $rc
