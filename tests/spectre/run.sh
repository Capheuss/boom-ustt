#!/usr/bin/env bash
# Build and run one Spectre PoC on a Verilator BOOM config.
#
#   ./run.sh [CONFIG] [v1|v2|rsb]        default: SmallBoomV3Config v1
#   DRAMSIM=1 ./run.sh ...               DRAMsim memory model (slower)
#   TIMEOUT=600 MAX_CYCLES=... ./run.sh
#   ATTACK_BYTES=4 ./run.sh ...          short build (xsim bring-up only)
#
# Test hooks: SIM=<simulator> and BUILD=0 skip the build (test-runner.sh).
#
# Exit status:
#   0  NO_LEAK       valid run, nothing recovered above chance
#   1  LEAK or PARTIAL_LEAK: leakage observed (never a mitigation pass)
#   2  ERROR         bad/timed-out simulation, malformed signature, no result

set -u

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
config=${1:-SmallBoomV3Config}
attack=${2:-v1}
sim=${SIM:-$root/sims/verilator/simulator-chipyard.harness-$config}
bin=${BIN:-$here/$attack.riscv}
# A byte counts as recovered only if it is the top timing hit in at least this
# many probe rounds; a single hit is within noise.
min_hits=${MIN_HITS:-2}

error() { # reason [extra key=value ...]
  echo "SPECTRE_RESULT attack=$attack config=$config result=ERROR reason=$1" \
       "${@:2}"
  [ -n "${log:-}" ] && echo "log      : $log"
  exit 2
}

if [ ! -x "$sim" ]; then
  echo "missing $sim" >&2
  echo "build it: ./ustt make -C sims/verilator CONFIG=$config -j16" >&2
  error no_simulator
fi

if [ "${BUILD:-1}" -eq 1 ]; then
  if ! (cd "$root" && ./ustt make -s -B -C tests/spectre "$attack.riscv"); then
    error build_failed
  fi
fi
[ -x "$bin" ] || error no_binary

dram_flags=""
if [ -n "${DRAMSIM:-}" ]; then
  dram_flags="+dramsim +dramsim_ini_dir=$root/generators/testchipip/src/main/resources/dramsim2_ini"
fi

output_dir=${LOG_DIR:-$root/logs/spectre}
mkdir -p "$output_dir"
sig=$(mktemp "$output_dir/spectre-$attack-$config.XXXXXX.sig")
log=$(mktemp "$output_dir/spectre-$attack-$config.XXXXXX.log")

# Real Verilator runs need the repository environment. A SIM override is a
# test hook and is invoked directly so test-runner.sh stays toolchain-free.
sim_cmd=("$sim")
if [ -z "${SIM:-}" ]; then
  sim_cmd=("$root/ustt" "$sim")
fi

# shellcheck disable=SC2086
timeout "${TIMEOUT:-1800}" "${sim_cmd[@]}" +permissive +verbose \
  +max-cycles="${MAX_CYCLES:-400000000}" +signature="$sig" $dram_flags \
  +permissive-off "$bin" >"$log" 2>&1
simrc=$?

# A signature only counts if the simulator itself finished normally.
[ "$simrc" -eq 124 ] && error timeout simrc="$simrc"
[ "$simrc" -ne 0 ] && error sim_failed simrc="$simrc"

simcycles=$(grep -o 'Completed after *[0-9]* simulation cycles' "$log" |
            grep -o '[0-9]*' || true)
[ -n "$simcycles" ] || error no_completion

if ! decoded=$(python3 "$here/decode.py" "$sig" "$attack" "$config" "$simcycles" "$min_hits"); then
  error decoder_crash
fi

printf '%s\n' "$decoded"
verdict=$(printf '%s\n' "$decoded" |
          sed -n 's/^SPECTRE_RESULT .* result=\([A-Z_]*\).*$/\1/p' | tail -1)

echo "sim      : $config $attack (exit $simrc, $simcycles cycles)"
echo "wall     : ${SECONDS}s"
echo "log      : $log"

case "$verdict" in
  LEAK|PARTIAL_LEAK) exit 1 ;;
  NO_LEAK) exit 0 ;;
  ERROR|INCONCLUSIVE) exit 2 ;;
  *) error no_verdict ;;
esac
