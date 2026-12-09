# RTL checks

Scripts for the checks in AGENTS.md section 2 that run on the generated design. Run them from anywhere in the repository; they find the root themselves. Logs go to `logs/` (git-ignored).

| Script | Check | Pass criterion |
| --- | --- | --- |
| `switches-off.sh CONFIG...` | With every switch off, generated Verilog matches `baseline-v0` | Every `.sv`/`.v` file matches, ignoring source locators |
| `riscv-tests.sh CONFIG...` | Build, then `run-asm-tests-fast` and `run-bmark-tests-fast` | Build succeeds, make exits 0 (a timeout is a failure), and every test run finished |
| `verilog-diff.sh REF NEW` | Compare two `generated-src` config directories | Used by `switches-off.sh` |

## Switches-off check

Byte-for-byte identity is impossible once a BOOM file is edited, because the generated Verilog embeds Scala line numbers in `// @[file.scala:line]` comments and in assertion messages. `verilog-diff.sh` removes those and compares everything else.

Record the reference once, on a checkout whose generators match `baseline-v0` (`git diff --stat baseline-v0 -- generators/` is empty):

```bash
scripts/rtl/switches-off.sh --save-ref SmallBoomV3Config MediumBoomV3Config
```

Then, on any branch:

```bash
scripts/rtl/switches-off.sh SmallBoomV3Config MediumBoomV3Config MegaBoomV3NoPrefetchConfig
```

**Exception: config-only additions (#66).** The reported results use `MegaBoomV3NoPrefetchConfig`, which doesn't exist at `baseline-v0`. Its reference is recorded on the tag plus exactly two additions, both config-only:
- the `WithNoBoomPrefetching` mixin in `config-mixins.scala`;
- the `MegaBoomV3NoPrefetchConfig` class in `BoomConfigs.scala`.

They change no hardware source, because `enablePrefetching` is an existing BOOM parameter at the tag. To re-record it:
1. Restore `generators/boom` and `generators/chipyard` to the tag: `git restore --source=baseline-v0 --staged --worktree -- generators/boom generators/chipyard`.
2. Add only those two definitions, copied from this branch.
3. Run `--save-ref MegaBoomV3NoPrefetchConfig`.
4. Restore the branch.

The diff applied to the tag is posted on #66. Every other change to `generators/` must still be absent when recording. Against stock `MegaBoomV3Config`, the prefetch-off reference drops `NLPrefetcher.sv` and differs in four D-cache/MSHR files. A stock `MegaBoomV3Config` reference can be recorded the normal way, as an extra check that upstream Mega is unchanged.

## riscv-tests

```bash
scripts/rtl/riscv-tests.sh MediumBoomV3STTConfig SmallBoomV3STTConfig
tail -f logs/riscv-tests/progress.log   # one line per step
```

A Small build takes a few minutes and Medium is longer. The two suites together take roughly 20-30 minutes per config at `-j32`; check `uptime` first on shared machines.

These scripts cover part of the regression in #10. They do not run the attacks, co-simulation or module tests.
