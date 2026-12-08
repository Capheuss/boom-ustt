#!/bin/sh
# [boom-ustt] #64: the boot command of the F2 SPEC image. Runs the ten SPEC CPU2017 integer rate benchmarks
# with test inputs, one copy each, one after another in a single boot (or the subset in /spec-benchmarks), and prints to the console (the uartlog):
#   HPM name=<bench> cycles=<C> instret=<I> status=<S>   from hpmrun, around the benchmark's run.sh
#   OUT name=<bench> md5=<M> files=<N>                    checksum of its stdout and of every file it wrote,
#                                                         (stdout and stderr are kept in /output/<bench>.*)
#                                                         to check that each config computes the same outputs
# FireMarshal powers the target off when this returns, which ends the FireSim run.
cd "$(dirname "$0")" || exit 1
here=$PWD
mkdir -p /output
[ -w /proc/sys/kernel/perf_user_access ] && echo 2 > /proc/sys/kernel/perf_user_access
echo "SPEC_START kernel=$(uname -r) perf_user_access=$(cat /proc/sys/kernel/perf_user_access 2>/dev/null || echo na)"
# /spec-benchmarks, if present, lists the benchmarks to run (one per line); mkdisks.sh writes it into each disk.
list="500.perlbench_r 502.gcc_r 505.mcf_r 520.omnetpp_r 523.xalancbmk_r 525.x264_r 531.deepsjeng_r 541.leela_r
      548.exchange2_r 557.xz_r"
[ -f /spec-benchmarks ] && list=$(cat /spec-benchmarks)
echo "SPEC_LIST $(echo $list)"
for b in $list; do
  [ -d "$here/$b" ] || { echo "OUT name=$b missing"; continue; }
  cd "$here/$b" || continue
  # The target has no real-time clock (it boots in 1970), so changed files are found by content, not mtime.
  find . -type f | sort | xargs md5sum > /tmp/before
  o=/output/$b
  # hpmrun's own line goes to the console; the benchmark's stdout and stderr go to /output, which stays on the
  # disk so a QEMU run can be checked against SPEC's reference outputs afterwards.
  "$here/hpmrun" "$b" sh -c "./run.sh > $o.stdout 2> $o.stderr"
  find . -type f | sort | xargs md5sum > /tmp/after
  grep -v -x -F -f /tmp/before /tmp/after | awk '{print $2}' > /tmp/changed
  { cat $o.stdout; xargs cat < /tmp/changed; } | md5sum | {
    read -r m _; echo "OUT name=$b md5=$m files=$(wc -l < /tmp/changed)"; }
  tail -n 3 $o.stderr | sed "s/^/ERR $b: /"
done
echo "SPEC_DONE"
