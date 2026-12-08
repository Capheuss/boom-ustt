#!/usr/bin/env bash
# [boom-ustt] #64: the final F2 runs, unattended, on the instance switched to f2.6xlarge. Calls run-images.sh for
# each phase, then uploads the results and powers the instance off whatever happened.
#   1. bare metal on all five configs: the three attacks (tests/spectre, make f2) and the #11 benchmarks
#   2. Linux smoke test on the baseline: smoke.img (502.gcc_r only) must reach SPEC_DONE with nonzero cycle and
#      instret counts
#   3. if it did: spec9.img (SPEC CPU2017 intrate minus x264) on all five configs
#   4. then x264.img on the baseline and uSTT (user, 2026-12-08; the other three only if budget remains)
#   5. the baseline's bare-metal set again, into runs/baseline-repeat, to check nothing drifted in the session
#      (the Coral project's F2_REPEAT_FIRST)
#
#   sudo systemd-run --unit=ustt-final ... [--setenv=SKIP_BARE=1] /home/ubuntu/boom-ustt-f2/run-final.sh
#
# Expects in ~/boom-ustt-f2: run-images.sh, drivers/<name>/, bin/*.riscv, linux/{spec-bin,smoke.img,spec9.img,x264.img}.
set -u
H=/home/ubuntu/boom-ustt-f2
R=$H/runs
L=$R/progress.log
mkdir -p "$R"
say() { echo "$(date -u '+%F %T') final: $*" | tee -a "$L"; }

BASE=baseline=agfi-0f77f3f52d2c12d19
CONS=conservative=agfi-01191b34c933aba7a
STT=stt=agfi-06c64a8c12945955b
AGE=agematrix=agfi-0743800ea08877847
USTT=ustt4=agfi-02fae6d8699f7f556
ALL="$BASE $CONS $STT $AGE $USTT"
BIN=$H/linux/spec-bin

say "start"
if [ "${SKIP_BARE:-0}" = 1 ]; then
  say "bare metal skipped (SKIP_BARE=1)"
else
  # shellcheck disable=SC2086
  "$H/run-images.sh" $ALL; say "bare metal rc=$?"
fi

LINUX_TAG=linux-smoke T_LINUX=1800 "$H/run-images.sh" --linux "$BIN" "$H/linux/smoke.img" $BASE
s=$R/baseline/linux-smoke/uartlog
# The counters must count: OpenSBI inhibits them unless the kernel starts them through perf events.
if grep -q '^SPEC_DONE' "$s" 2>/dev/null && grep -q -E '^HPM name=502.gcc_r cycles=[1-9][0-9]* instret=[1-9]' "$s"; then
  say "linux smoke passed: $(grep '^HPM' "$s")"
  # shellcheck disable=SC2086
  LINUX_TAG=spec9 T_LINUX=10800 "$H/run-images.sh" --linux "$BIN" "$H/linux/spec9.img" $ALL; say "spec9 rc=$?"
  LINUX_TAG=x264 T_LINUX=36000 "$H/run-images.sh" --linux "$BIN" "$H/linux/x264.img" $BASE $USTT; say "x264 rc=$?"
else
  say "linux smoke FAILED; skipping SPEC. tail of uartlog:"; tail -20 "$s" 2>/dev/null | tee -a "$L"
fi

mkdir -p "$H/drivers/baseline-repeat" && cp -a "$H/drivers/baseline/." "$H/drivers/baseline-repeat/"
"$H/run-images.sh" baseline-repeat=agfi-0f77f3f52d2c12d19; say "baseline repeat rc=$?"

say "uploading and shutting down"
. ~/.f2_flow.env   # S3 bucket and team prefix, kept out of the repo
tar czf "$H/runs-final.tgz" -C "$H" runs
aws s3 cp "$H/runs-final.tgz" "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs-final.tgz" > /dev/null
aws s3 cp "$L" "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs-final-progress.log" > /dev/null
echo done | aws s3 cp - "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs-final-done" > /dev/null
sudo shutdown -h +1
