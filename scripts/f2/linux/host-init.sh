#!/usr/bin/env bash
# [boom-ustt] #64: FireMarshal host-init for spec17-intrate-test-f2.json. Builds the SPEC CPU2017 integer rate
# binaries and test inputs (Chipyard's software/spec2017; needs SPEC_DIR, the installed kit, which is never
# committed) and hpmrun. Run through ./ustt so the RISC-V Linux toolchain is on PATH.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ -n "${SPEC_DIR:-}" ] || { echo "set SPEC_DIR to the installed SPEC CPU2017 kit"; exit 1; }
spec=$here/../../../software/spec2017
# GCC 14 makes two template errors in SPEC 1.0.1's xalancbmk fatal (-Wtemplate-body); older GCCs accepted them.
# speckle's riscv.cfg is in a submodule, so add the flag to its working copy here rather than in a commit.
grep -q -- '-Wno-template-body' "$spec/speckle/riscv.cfg" ||
  sed -i 's/^\(523.xalancbmk_r,623.xalancbmk_s:.*\)$/\1\n   EXTRA_CXXFLAGS = -Wno-template-body/' "$spec/speckle/riscv.cfg"
# omnetpp registers hypot() as a two-argument function; under C++17 (GCC 11 and later default to it) std::hypot
# also has a three-argument overload, and omnetpp's startup check fails with "SPEC_HYPOT ... should be 3".
# speckle's riscv.cfg has no omnetpp section, so add one before blender's.
grep -q -- '-std=c++14' "$spec/speckle/riscv.cfg" ||
  sed -i 's/^\(526.blender_r:.*\)$/520.omnetpp_r,620.omnetpp_s:  #lang=CXX\n   EXTRA_CXXFLAGS = -std=c++14\n\n\1/' \
    "$spec/speckle/riscv.cfg"
# The workload's make target is the overlay directory itself, so a build that failed partway leaves a partial
# overlay that later builds skip. Regenerate it every time; runcpu reuses binaries it already built.
rm -rf "$spec/speckle/build/overlay/intrate/test"
( cd "$spec" && ./build-intrate.sh test )
# FireMarshal (61fae80) records a base workload's host-init as a file dependency under its command string, which
# for br-base is "host-init.sh " with a trailing space, then fails because no such file exists. Give it one.
brb=$here/../../../software/firemarshal/boards/firechip/base-workloads/br-base
[ -e "$brb/host-init.sh " ] || ln -s host-init.sh "$brb/host-init.sh "
riscv64-unknown-linux-gnu-gcc -O2 -static -o "$here/hpmrun" "$here/hpmrun.c"
