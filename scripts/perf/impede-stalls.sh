#!/usr/bin/env bash
# Impede-table dispatch stalls (#8 sweep) for one finished scripts/perf/run.sh run of an impede config. Reruns each of that run's riscv-tests benchmarks and its CoreMark binary on the already-built simulator, each with its own stderr, and appends one row per benchmark to logs/perf/impede-stalls.csv.
#
#   scripts/perf/impede-stalls.sh logs/perf/MediumBoomV3STTImpedeConfig-<date>
#
# Env: JOBS parallel runs (default 16), T_RUN per-run timeout in s (default 3600), STALL_CSV (default logs/perf/impede-stalls.csv)
#
# The core prints (with +verbose, which this script passes) "[stt-perf] cycle=C impede_full_stall=S" at each mcycle read (impede configs only, simulation only). setStats reads mcycle at the start and end of the timed region, so the first and last snapshots bracket it: stall_cycles = S_last - S_first. span is C_last - C_first and should be within a few cycles of mcycle; check_span is OK when it is within 1%. status is PASS, FAIL (run failed) or NO_SNAPSHOTS (fewer than two snapshots).

set -u

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
runlog=${1:?usage: scripts/perf/impede-stalls.sh <run.sh log dir>}
[ "${USTT_ROOT:-}" = "$root" ] || exec "$root/ustt" "$0" "$@"

runlog=$(cd "$runlog" && pwd)
config=$(basename "$runlog" | sed 's/-[0-9]\{8\}-[0-9]\{6\}$//')
simdir=$root/sims/verilator
outdir=$simdir/output/chipyard.harness.TestHarness.$config
commit=$(git -C "$root" rev-parse --short HEAD)
[ -n "$(git -C "$root" status --porcelain --untracked-files=no)" ] && commit="$commit (dirty)"
csv=${STALL_CSV:-$root/logs/perf/impede-stalls.csv}
work=$runlog/impede-stalls
mkdir -p "$work"
header="config,commit,bench,status,cycles,instret,stall_cycles,stall_frac,span,check_span,log"
[ -s "$csv" ] || echo "$header" >"$csv"
[ "$(head -1 "$csv")" = "$header" ] || { echo "$csv has an old header; move it aside"; exit 1; }

# Binaries: the ones run.sh ran, from its status files, plus its CoreMark build.
bins=$(cut -f2 "$outdir"/run-fast-status/bmark/*.status 2>/dev/null)
[ -e "$runlog/coremark.bare.riscv" ] && bins="$bins $runlog/coremark.bare.riscv"
[ -n "$bins" ] || { echo "no benchmarks found for $config"; exit 1; }

run_one() { # binary
  local b; b=$(basename "$1" .riscv)
  timeout "${T_RUN:-3600}" make --no-print-directory -C "$simdir" CONFIG="$config" BREAK_SIM_PREREQ=1 \
    EXTRA_SIM_FLAGS=+verbose run-binary-fast BINARY="$1" >"$work/$b.log" 2>"$work/$b.err"
  echo $? >"$work/$b.rc"
}
export -f run_one; export simdir config work
printf '%s\n' $bins | xargs -P "${JOBS:-16}" -I{} bash -c 'run_one "$@"' _ {}

printf '%-16s %-12s %10s %10s %10s %8s %6s\n' BENCH STATUS CYCLES INSTRET STALLS FRAC SPAN
fails=0
for bin in $bins; do
  b=$(basename "$bin" .riscv)
  log=$work/$b.log err=$work/$b.err
  c=$(sed -n 's/^mcycle = \([0-9]*\)$/\1/p' "$log" | tail -1)
  i=$(sed -n 's/^minstret = \([0-9]*\)$/\1/p' "$log" | tail -1)
  read -r n c0 s0 c1 s1 < <(sed -n 's/^\[stt-perf\] cycle= *\([0-9]*\) impede_full_stall= *\([0-9]*\)$/\1 \2/p' "$err" |
    awk 'NR == 1 { c0 = $1; s0 = $2 } { c1 = $1; s1 = $2 } END { print NR + 0, c0 + 0, s0 + 0, c1 + 0, s1 + 0 }')
  st=PASS stall="" frac="" span="" chk=""
  [ "$(cat "$work/$b.rc")" = 0 ] || st=FAIL
  [ "$st" = PASS ] && [ "$n" -lt 2 ] && st=NO_SNAPSHOTS
  if [ "$st" = PASS ]; then
    stall=$((s1 - s0)) span=$((c1 - c0))
    if [ -n "$c" ]; then
      frac=$(awk -v s="$stall" -v c="$c" 'BEGIN { printf "%.4f", s / c }')
      chk=$(awk -v a="$span" -v c="$c" 'BEGIN { d = a - c; if (d < 0) d = -d; print (d <= c / 100) ? "OK" : "MISMATCH" }')
    fi
  fi
  [ "$st" = FAIL ] && fails=$((fails + 1))
  echo "$config,$commit,$b,$st,$c,$i,$stall,$frac,$span,$chk,$err" >>"$csv"
  printf '%-16s %-12s %10s %10s %10s %8s %6s\n' "$b" "$st" "$c" "$i" "$stall" "$frac" "$chk"
done
echo "config $config, commit $commit, logs $work, rows appended to $csv"
[ "$fails" -eq 0 ]
