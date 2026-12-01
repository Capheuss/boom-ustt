# Final project plan: µSTT in SonicBOOM

ECE 382N Hardware Security, Fall 2026. Deadlines: technical work complete **Nov 30**, presentation ready **Dec 1**, final report due **Dec 11**. Status: draft for team review, written 2026-11-14 from the midterm report.

This plan covers what we build, in what order, who owns it, and how we check it. Rules for working in the repository are in [AGENTS.md](../AGENTS.md). Tasks, status and results live in the GitHub issues, tracked in #17. Paths are relative to the repository root. Every number is tagged:

- **[M]** measured by us (source given).
- **[E]** estimate or inference. Treat it as a hypothesis until a task replaces it with a measurement.

Sources: `project-docs/midterm-report/` (all sections), issues #1 to #17, #39 and #40, the BOOM v3 source in `generators/boom/src/main/scala/v3/`, and `reference/uSTT`.

---

## 1. Summary

1. **Goal.** Build STT, then the two µSTT mechanisms (Age Matrix, impede micro-op), into the RTL of SonicBOOM (BOOMv3). µSTT has only run in gem5 on ARM and as a standalone rename circuit, and neither evaluation ran an attack.
2. **Four configurations**, each behind switches that default to off: Baseline, Conservative, STT, µSTT (section 4).
3. **Three axes for every reported configuration, all on Mega BOOM with prefetching off (#66):** security (Spectre PoCs) and performance (cycles and IPC), both measured with FireSim on an AWS F2 FPGA (#64), and hardware cost (Vivado 2023.2 on the VCU118 part in #16, plus sky130 ASIC synthesis in #59). Small and Medium are the development and verification configs, in Verilator. A result counts only when all three are reported.
4. **Four tracks, one owner each:** A rename side (Christopher), B issue side (Samir), C security, verification and performance (Vincent), D hardware cost (Kuei Chen).
5. **Order:** baselines, then the conservative stand-in, then baseline STT, then µSTT. Security is checked before anything is timed.
6. **Cut line.** If integration runs late, a correct baseline STT with a full evaluation comes before the µSTT mechanisms. The report then says which mechanisms are incomplete.

What shapes the schedule:

- **A and B meet at one interface** (#3). It is the only hard dependency between tracks, and nothing in M3 can start without it. It is due first.
- **Sixteen days remain for all technical work, and they include Thanksgiving** (Nov 26). Everything through M5 is due Nov 30, the day before the presentation has to be ready.
- **Two of four environments are not confirmed** (#1). Tracks B and D cannot start their own issues until theirs are.

---

## 2. Facts established

### 2.1 Environment and baseline

| Item | Value |
| --- | --- |
| Repository | Fork of Chipyard 1.15.0, BOOM `ba03175` in the tree. Tag `baseline-v0` is the frozen baseline |
| Toolchain | `./ustt` wrapper: conda + Chipyard, Verilator, Spike; `./ustt --vivado` adds Vivado 2023.2 |
| `SmallBoomV3Config` Verilator build | 5 min wall time with `-j32` on koopa [M, #1 and `logs/m0-smallboom.log`] |
| `rv64ui-p-add` on it | Passed after 101,106 simulation cycles [M, #1] |
| Vivado | v2023.2, license from `2100@harrison.ece.utexas.edu`; synthesis for `xcvu9p` is licensed [M, #1]. The department license is capped at 2023.10 |
| M0 status | Done: Capheuss, vinle0. Not confirmed: erickan2002-del, SamirJoshiGit [#1, 2026-11-14] |
| CI | Only the report build runs on GitHub. All design builds and tests are local |

### 2.2 Core sizes (from `common/config-mixins.scala`)

| Config | Decode width | ROB | Int phys regs | Issue entries (mem/int/fp) | LDQ/STQ | Max branches |
| --- | --- | --- | --- | --- | --- | --- |
| Small | 1 | 32 | 52 | 8 / 8 / 8 | 8 / 8 | 8 |
| Medium | 2 | 64 | 80 | 12 / 20 / 16 | 16 / 16 | 12 |
| Large | 3 | 96 | 100 | 16 / 32 / 24 | 24 / 24 | 16 |
| Mega | 4 | 128 | 128 | 24 / 40 / 32 | 32 / 32 | 20 |

Consequences:

- **Medium is the primary development and results config.** Its decode width of 2 exercises same-group taint propagation and the Age Matrix, keeping development aligned with the reported configuration. Small has a decode width of 1 and cannot exercise intra-group comparisons; retain it for fast smoke tests (quick builds and ISA checks). This follows [@vinle0's decision comment on #2](https://github.com/Capheuss/boom-ustt/issues/2#issuecomment-6885670157).
- uSTT's standalone RTL assumes an 8-wide core with 380 physical registers and a 512-entry ROB, well above Mega. #14 has to re-parameterize it before its numbers can be compared with ours.
- The existing `BoomVCU118Config` is `MegaBoomV3Config` at 50 MHz (`fpga/src/main/scala/vcu118/Configs.scala`). The selected evaluation target is a new `MediumBoomVCU118Config`, with corresponding protected variants, using the full VCU118 flow at the same 50 MHz target. These configurations are planned additions in #12/#16, not existing build targets.

### 2.3 What BOOM already has

| Existing piece | Where | Use for us |
| --- | --- | --- |
| `br_mask` on every uop | `common/micro-op.scala` | Non-zero means the uop is under an unresolved branch. The conservative stand-in needs nothing else |
| `unsafe` (loads, stores, branches, `jalr`) | `common/micro-op.scala:152` | The same set of instructions as STT's transmitters. A starting point for `is_transmitter` [E: confirm in #3] |
| Point of no return (`rob_pnr_idx`) | `exu/rob.scala` | The ROB already tracks the oldest instruction that can still cause a squash. A possible basis for the VP [E: confirm in #3; it also counts exceptions, which the Spectre model does not need] |
| Issue request | `exu/issue-units/issue-slot.scala:241` (`io.request`) | The one place where issue can be held back |
| Busy table | `exu/rename/rename-busytable.scala` | The pattern to copy for the taint table |
| Spike co-simulation | `MediumBoomV3CosimConfig` | Lockstep check of every committed instruction |

---

## 3. Background

**STT (Speculative Taint Tracking).** An *access* instruction (a load) that runs speculatively produces a secret, so its destination register is *tainted*. Taint spreads to any instruction that reads a tainted register. A *transmitter* is an instruction whose timing can leak an operand: a load or store through its address, a branch or `jalr` through its outcome. A tainted transmitter cannot execute until its taint is cleared. Taint is cleared once the root load reaches the *visibility point* (VP), where it can no longer be squashed.

- **Spectre model (ours):** the VP is the oldest unresolved branch.
- **Futuristic model (stretch goal):** the VP is the ROB head.

Each register's taint is stored as its **YRoT** (youngest root of taint): the ROB index of the youngest access load it depends on. An instruction's YRoT is the youngest among its sources, and it is safe once its YRoT is older than the VP.

**µSTT** (`reference/uSTT`, ICCD'25) fixes two hardware costs of STT:

| Cost | µSTT fix | Reference code |
| --- | --- | --- |
| Computing YRoT at rename compares ages across the whole decode group, which is slow | **Age Matrix**: a shallow circuit that propagates taint | `reference/uSTT/rtl/src/stt_age.v`, `stt_control.v`. Baseline circuit: `stt_og.v`, `younger.v`. Test generators in `rtl/test/` |
| Every issue-queue entry needs logic to hold back a tainted transmitter, which costs area | **Impede micro-op**: a special uop in front of each transmitter waits until the VP passes its YRoT. The transmitter depends on it, so ordinary wakeup delays the transmitter | gem5 only: `reference/uSTT/gem5/src/cpu/o3/{rename,iew,inst_queue,rob}.cc`, `src/arch/arm/isa/insts/*stt.isa`. Search `[Boru, STT]` |

Threat model, in short (midterm report section 3): attacker and victim share an address space, bare-metal; the attacker trains predictors, the victim holds a Spectre gadget, and the secret is recovered by timing a probe array in the L1 data cache with `rdcycle`. Out of scope: data read non-speculatively, speculative store bypass, exception-based attacks, physical attacks.

---

## 4. What we build

### 4.1 Configurations

| Configuration | Taint (rename) | Delay (issue and LSU) | Switches | Issues |
| --- | --- | --- | --- | --- |
| Baseline | none | none | all off; Verilog identical to `baseline-v0` | |
| Conservative | none | every transmitter waits while `br_mask =/= 0` | conservative flag | #6 |
| STT | taint table + same-cycle bypass | `isSafe(yrot)` at issue, and on every LSU path | `enableSTT` | #4, #7 |
| µSTT | Age Matrix | impede micro-op | `enableSTT`, Age Matrix flag, `impedeUop` | #5, #8 |

Each exists as a Chipyard config at three sizes. Small and Medium are for development and functional verification in Verilator. Mega with prefetching off (#66) is for the reported results, which are measured on F2 (#64) and the VCU118 (#16). Switch and config names are fixed in #3.

The primary hardware comparison uses full-system Medium VCU118 synthesis, placement and routing for Baseline, Conservative, STT and µSTT. Keep the part (`xcvu9p-flga2104-2L-e`), target clock (50 MHz), shell, memory/peripheral configuration and implementation/reporting procedure consistent across variants. Tile-only synthesis (#13) supports iteration and attribution; it does not replace the full-system comparison. The existing Mega configuration may supply supplemental results, but cannot serve as the baseline for Medium deltas. The frozen `baseline-v0` core remains the reference; adding the Medium FPGA wrapper does not move that tag.

Full implementation supplies integrated resource and timing evidence, not proof of security. Combine it with the functional regression in Verilator and the #9 attacks on the Mega configs on F2 (#64). F2 runs a Vivado-synthesized build of the same RTL on an FPGA, which exercises the synthesized STT logic. The VCU118 netlist itself is not executed; #16 checks it structurally (every STT module present, no STT logic removed except simulation-only tags). xsim of the full system (#15) was dropped as redundant with F2. Vectorless power is an estimate, and negative timing slack must be reported as a failure to meet the target.

### 4.2 Where it goes in BOOM v3

Paths are relative to `generators/boom/src/main/scala/v3/`.

| STT piece | Location | Notes |
| --- | --- | --- |
| YRoT and transmitter flag on each uop | `common/micro-op.scala` | `yrot` (ROB index + valid bit), next to `rob_idx`, `br_mask`, `prs1/2`, `pdst` |
| Per-physical-register taint table | `exu/rename/rename-stage.scala`, modeled on `rename-busytable.scala` | Read for the sources, write for `pdst`. A load's `pdst` gets the load's own `rob_idx`. Restored on mispredict and exception, as the rename table is |
| YRoT within a rename group | `exu/rename/rename-stage.scala` | The bypass between instructions in the same group is where the Age Matrix replaces the age comparisons |
| VP and `isSafe(yrot)` | `exu/rob.scala`, branch masks | ROB index of the oldest unresolved branch, plus an age comparison that handles wraparound |
| Holding back transmitters | `exu/issue-units/issue-slot.scala` | STT: AND `request` with `yrot_safe` for transmitters. µSTT: impede uops replace this |
| Load and store paths outside the issue queue | `lsu/lsu.scala` | Retries, speculative wakeup, TLB-miss replay, store-to-load forwarding, the prefetcher. Every one must respect taint |
| Branches | `exu/execution-units/functional-unit.scala`, `exu/core.scala` (`brupdate`) | A tainted branch must not resolve or redirect. Delaying its issue is the simplest correct approach |
| Switches and configs | `common/parameters.scala`, `common/config-mixins.scala`, `generators/chipyard/src/main/scala/config/BoomConfigs.scala` | `enableSTT`, `impedeUop`, `threatModel`, all default off |

### 4.3 Design questions still to answer

| Question | Decided in | Options |
| --- | --- | --- |
| How does a cleared taint wake a waiting transmitter? | #3 | Broadcast when the VP moves, or re-check `isSafe` every cycle |
| Where does the VP come from? | #3 | New logic over branch masks, or BOOM's existing point of no return (section 2.3) |
| How does an impede uop fit a core that does not crack instructions? | #8 | An extra uop at dispatch, or an issue-queue entry reserved at dispatch |
| How do LSU paths that skip the issue queue respect taint under µSTT? | #7, #8 | A transmitter that is replayed or retried in the LSU skips its impede uop, so the LSU needs its own check |

---

## 5. Tracks, owners and tasks

Owners are from the midterm report (section 6), which calls them provisional. Integration, review, the presentation and the reports are shared by everyone.

| Track | Owner | GitHub | Issues |
| --- | --- | --- | --- |
| A. Rename side: taint tracking, Age Matrix | Christopher Rodolph | @Capheuss | #3 (with B), #4, #5 |
| B. Issue side: transmitter delay, impede uop | Samir Joshi | @SamirJoshiGit | #3 (with A), #6, #7, #8 |
| C. Security, verification, performance | Vincent Le | @vinle0 | #9, #10, #11 |
| D. Hardware cost, VCU118, Vivado | Kuei Chen Kan | @erickan2002-del | #12, #13, #14, #16, #59 (#15 dropped) |
| Everyone | | | #1 (environment), #2 (decisions), #39 (presentation), #40 (final report) |
| Tracker | Christopher Rodolph | @Capheuss | #17 |

Each issue carries a *Done when* checklist and its blockers; the issue is the authoritative copy, and this table is the overview. A box is ticked only with evidence on the issue (AGENTS.md section 3). Blockers are also recorded as GitHub issue dependencies.

| # | Task | Done when | Blocked by |
| --- | --- | --- | --- |
| 1 | Environment (everyone) | Each person builds `SmallBoomV3Config`, passes `run-asm-tests-fast`, sees Vivado v2023.2, and comments with machine and commit | |
| 2 | Decisions | No open objection; the choices in section 9 are recorded on the issue | |
| 3 | A1 Interface spec | `project-docs/spec-interface.md` merged with B's review: uop fields, VP signal, `isSafe` with wraparound, how taint clears, switch and config names | |
| 4 | A2 Taint propagation | ChiselTest cases pass (load as root, same-cycle bypass, restore after mispredict and exception); riscv-tests pass on Small and Medium with `enableSTT`; switches off gives identical Verilog | #3 |
| 5 | A3 Age Matrix | Produces the same YRoTs as #4's bypass on random rename groups (uSTT's generator); riscv-tests pass; behind its own flag | #4 |
| 6 | B1 Conservative stand-in | riscv-tests and benchmarks pass with no timeout on Small and Medium; every attack in #9 fails; switches off gives identical Verilog | #9 for the attack check |
| 7 | B2 STT delay and LSU audit | Written list of every load-firing path in `lsu.scala` and how each respects taint; the assertion of section 6 is in and never fires; attacks fail; riscv-tests pass | #3, #4, #6 |
| 8 | B3 Impede micro-op | Design note merged first; then the same checks as #7 with the per-entry delay logic removed | #7 |
| 9 | C1 Spectre PoCs | v1, v2 and RSB each recover a known secret on baseline Small and Medium, with a PASS/LEAK line a script can read; cycles per attack recorded | |
| 10 | C2 Regression script | One command runs riscv-tests, the attacks, co-simulation and the switches-off Verilog diff for a config, treats a timeout as a failure, and prints a summary | #9 |
| 11 | C3 Performance harness | Cycles and IPC for CoreMark, Dhrystone and the riscv-tests benchmarks, normalized to baseline, written to a CSV with config and commit | |
| 12 | D1 VCU118 baseline | Add the Medium VCU118 config and complete its full flow at 50 MHz; hierarchical utilization, WNS/TNS and vectorless power collected by a script into a CSV; run time and peak memory recorded | |
| 13 | D2 Out-of-context synthesis | Stretch goal, low priority: tile-only synthesis for Small, Medium and Mega, reported by the same script | #12 for the script |
| 14 | D3 uSTT RTL reproduction | `stt_og` and `stt_age` synthesized at uSTT's parameters and at BOOM's; uSTT's testbenches pass in xsim; area and delay compared with the paper | |
| 15 | D4 Vivado simulation | Dropped (2026-11-28): F2 runs the synthesized RTL (#64), and #16 checks the VCU118 netlist structurally | |
| 16 | D5 Cost comparison | One full-system Mega (prefetching off) table: LUT, FF, BRAM, DSP, WNS and power for all five configs, same part, 50 MHz clock target and flow, with deltas attributed to rename, issue, ROB and LSU, and the netlist structural check; plus the sky130 comparisons | #7, #8, #12, #59, #66 |
| 39 | Presentation (everyone) | Slides ready and rehearsed by Dec 1; every number already on its issue; measured and planned work kept apart | #10, #11, #16 |
| 40 | Final report (everyone) | Midterm sections carried into `project-docs/final-report/`, evaluation added, builds in CI, submitted by Dec 11 | #39, #10, #11, #16, #64 |

---

## 6. Verification

STT only delays instructions. It never changes what they compute. So a protected core must produce exactly the baseline's architectural results and differ only in timing.

| Level | What runs | Pass criterion | Issue |
| --- | --- | --- | --- |
| Module | ChiselTest on the taint table: load takes its own ROB index, same-cycle bypass, restore after mispredict and exception | Zero failures | #4 |
| Equivalence | Age Matrix against the baseline bypass on random rename groups, using uSTT's generator | Identical YRoTs | #5 |
| Switches off | Diff of `generated-src` against `baseline-v0` | Identical Verilog | #10 |
| Functional | riscv-tests ISA in Verilator; the benchmarks run on F2 (#64) | All pass; a timeout is a failure (it catches a transmitter waiting on a taint that never clears) | #10 |
| Co-simulation | Spike lockstep (`MediumBoomV3CosimConfig` and its STT variants) | No divergence | #10 |
| Assertion | At every point a transmitter can fire, including LSU retry, replay and forwarding: stop simulation if its YRoT is not yet safe | Never fires on any test | #7 |
| Security | Spectre v1, v2, RSB | Leak on baseline; nothing beyond chance on every protected config | #9 |
| Synthesized design | uSTT's testbenches in xsim (#14); the synthesized RTL run on F2 (#64); structural check of the VCU118 netlist (#16) | Testbenches pass; attacks and assertions as in section 7; every STT module present, nothing removed but simulation-only tags | #14, #16, #64 |

The conservative stand-in is strictly stronger than STT. An attack that succeeds against it points to a path that bypasses the issue queue, not to a flaw in taint tracking.

These are tests, not proofs. They show the known variants are blocked and the assertion never fires on our workloads. Formal analysis is out of scope.

Reporting rule: module tests, riscv-tests, co-simulation, attack runs, Verilator cycle counts, synthesis, implementation and xsim are separate checks. Every result says which ones ran.

---

## 7. Evaluation

| Axis | Measurement | Tool | Reported as |
| --- | --- | --- | --- |
| Security | Secret recovered or not, per attack | FireSim on AWS F2, Mega configs (#64) | Leak / no leak, per config |
| Performance | Cycles and IPC: CoreMark, Dhrystone, riscv-tests benchmarks, plus Embench-IoT and the SPEC CPU2017 integer rate benchmarks (open question 5) | FireSim on AWS F2 (#64), never Spike; one platform config and FPGA frequency for every config | Normalized to the F2 baseline, on Mega (prefetching off) |
| Hardware | LUT, FF, BRAM, DSP, WNS, vectorless power, hierarchical | Vivado 2023.2, full Mega (prefetching off) VCU118 implementation, `xcvu9p-flga2104-2L-e`, 50 MHz target (#16) | Absolute and delta against the Mega prefetch-off baseline, same shell and flow; vectorless power is estimated |

Every number carries its config and commit and is posted on its issue. A mitigation that breaks timing is reported as such.

What we expect to see (midterm report, conclusion), all [E] until measured:

- Each PoC recovers the secret on baseline and fails on every protected config.
- Performance cost of STT and µSTT falls between baseline and the conservative stand-in, with µSTT slightly above STT, as in gem5.
- The Age Matrix shortens the rename path and the impede uop reduces issue-queue area, in a full core and not only in the standalone circuit.

---

## 8. Schedule and risks

### 8.1 Deadlines and order

Three dates are deadlines. Everything else is an order, not a date.

| Date | Deadline | Tracked by |
| --- | --- | --- |
| Mon Nov 30 | **All technical work complete**: M0 to M5, every configuration built, verified and measured on all three axes | Milestone M5; issues #1 to #16 |
| Tue Dec 1 | **Presentation ready**: slides and rehearsal. The sessions are Dec 2 and Dec 7; our slot is not confirmed, so we prepare for the first | #39 |
| Fri Dec 11 | **Final report due** | #40 |

Milestones M0 to M4 have no date. They are reached in this order, and each one gates the next:

| Milestone | Reached when | Issues |
| --- | --- | --- |
| M0: environments work | All four confirmed on #1 | #1 |
| M1: baselines | PoCs leak on baseline; interface spec merged; baseline VCU118 reports and uSTT RTL numbers exist; decisions closed | #2, #3, #9, #12, #13, #14 |
| M2: conservative stand-in | Attacks fail, riscv-tests pass, slowdown measured; regression script and performance harness in use | #6, #10, #11 |
| M3: baseline STT | Taint propagation and `isSafe` delay merged, LSU audit written; STT passes the whole ladder of section 6 and is measured on all three axes | #4, #7 |
| M4: µSTT mechanisms | Age Matrix and impede uop checked as in M3 | #5, #8 |
| M5: hardware evaluation (**Nov 30**) | Hardware comparison across all configs; F2 security and performance runs | #16, #64 |

Sixteen days cover six milestones, so the tracks have to run in parallel from today:

| Track | First | Then | Last, by Nov 30 |
| --- | --- | --- | --- |
| A | Interface spec (#3) | Taint table, bypass, VP (#4) | Age Matrix (#5) |
| B | Environment; spec review; conservative stand-in (#6) | `isSafe` delay and LSU audit (#7) | Impede uop: design note, then build (#8) |
| C | PoCs leak on baseline (#9) | Regression script (#10), harness (#11), conservative results | STT and µSTT results |
| D | Environment; baseline flow (#12), uSTT RTL (#14) | Out-of-context synthesis (#13); each protected config as it lands | All configs (#16) |

Dec 2 to Dec 10 is for the report (#40) and presentation feedback, not for new design work.

### 8.2 Risks

| # | Risk | Why it matters | Mitigation and early test |
| --- | --- | --- | --- |
| 1 | The interface spec (#3) slips | It blocks #4 and #7, and through them #5, #8 and #16 | First task on tracks A and B, before any STT code. Keep it short; B reviews within a day |
| 2 | An LSU path fires a tainted load | The defense is silently incomplete, and the PoCs may not exercise that path | The assertion at every firing point (section 6), and the conservative stand-in as a second reference |
| 3 | Deadlock: a transmitter waits on a taint that never clears, or the oldest branch cannot resolve | Tests hang | Timeout counts as failure. In #6, check the oldest branch can always issue |
| 4 | The PoCs do not leak on our baseline | No security result at all | #9 is the first task on track C. `boom-attacks` was written for BOOM; check its config assumptions against Small and Medium |
| 5 | The impede uop does not fit BOOM cleanly | BOOM does not crack instructions into uops as gem5-ARM does | Design note before code (#8). Cut line: report STT plus the Age Matrix, and the impede uop as designed but not built |
| 6 | The full Medium flow on the VCU118 may be slow | Four implementations plus reruns may not fit; turnaround is not yet measured | Measure run time in #12. Iterate with tile-only synthesis (#13), then run full implementation for each reported variant; report incomplete full-flow coverage explicitly |
| 7 | Simulation and FPGA system configurations differ | Medium core size alone does not establish matching memory, boot or result-transport behavior | Record configuration differences in #64; adapt the #9 gadget harness and re-establish baseline leakage on F2 before evaluating a protected system |
| 8 | Two environments are not set up | B and D cannot start | #1 first. Known `build-setup.sh` workaround is in #1's comment |
| 9 | Sixteen days for M0 to M5, with Thanksgiving inside | #16 sits at the end of the longest chain (#3, #4, #7, #8), so any slip lands on the Nov 30 deadline | Tracks run in parallel; D measures each config as it lands instead of waiting for all four. The cut line (section 1) decides what is dropped: µSTT mechanisms before baseline STT |
| 10 | Verilator time on larger cores | Primary development, regression and benchmarks use Medium for four configs | Use Small for fast smoke tests; validate same-group propagation and the Age Matrix on Medium. Record the run time of the regression in #10; relative simulation cost must be measured |

---

## 9. Decisions

| Decision | Choice | Main tradeoff |
| --- | --- | --- |
| Threat model | Spectre (VP is the oldest unresolved branch). Futuristic is a stretch goal | Does not cover speculative store bypass or exceptions |
| Core | BOOM v3 only | v4 is left alone |
| Development and results configs | Medium for primary development and verification; Small for fast smoke tests. Reported results on Mega with prefetching off (amended on #2, 2026-11-28) | Medium exercises same-group taint propagation in Verilator. Mega adds width 4 and two memory ports, and is practical to run on F2. Prefetching stays off, as protected configs require, which keeps the #7 audit valid |
| Hardware-cost target | VCU118 part (`xcvu9p-flga2104-2L-e`), Vivado 2023.2, full-system implementation reports | It is the cost-measurement flow, and nothing runs on it. On-FPGA runs are on F2 (#64), whose FireSim builds can't give clean cost numbers |
| Security and performance platform | FireSim on AWS F2 for the Mega configs (#64, `project-docs/aws-f2-firesim.md`); Verilator only for functional bugs and corner cases on short programs (Small, Medium, and the Mega gate in #66) | Image builds take hours and run on AWS; FireSim's memory model differs from Verilator's, so the two are never mixed in one comparison |
| Hardware comparison flow | Full-system Mega (prefetching off) VCU118 synthesis through placement and routing at 50 MHz for all five variants (#16); #12's Medium baseline stays as a reference | Integrated timing and resource evidence costs more implementation time; tile-only results are supplemental |
| Order | Conservative stand-in before STT | A week spent on a mechanism that is not the final design; it buys early security testing and an upper bound on cost |
| Switches | Every mechanism behind a parameter, default off, identical Verilog when off | A little more configuration code |
| Cycles | Cycle-exact RTL simulation only: FireSim on F2 for reported results, Verilator for verification | Slower than Spike |
| Cut line | Correct baseline STT and its evaluation before µSTT | µSTT may be reported as partial |
| Workflow | One branch per issue (`<issue>-<short-name>`), PRs into `dev` | |

---

## 10. Open questions

None blocks the work that starts now. Each has an issue that settles it.

1. **Presentation slot:** Dec 2 or Dec 7. Until it is confirmed, we are ready on Dec 1 (#39).
2. **How will the synthesized system be exercised?** Resolved (#2, 2026-11-28): F2 runs a synthesized build of the RTL (#64), so xsim of the full system (#15) was dropped. #16 checks the VCU118 netlist structurally.
3. **Owners are provisional** in the midterm report. Change the assignee on the issue and the table in section 5 if the team moves a task.
4. **How much of uSTT's published evaluation can we compare against?** Its gem5 numbers are ARM and 8-wide. #14 says which claims we can test at BOOM's sizes.
5. **Benchmarks heavier than CoreMark:** run on F2 (#64), where they are no longer limited by Verilator time. #11 records the Verilator benchmark set. The heavier set is Embench-IoT, as Chipyard builds it (`software/embench/build.sh`, embench-iot commit `d9b30cd`): aha-mont64, crc32, cubic, edn, huffbench, matmult-int, minver, nbody, nettle-aes, nettle-sha256, nsichneu, picojpeg, qrduino, sglib-combined, slre, st, statemate, ud and wikisort. These 19 benchmarks are bare-metal HTIF programs, like CoreMark, so they need no Linux image and no license. Each benchmark's run length scales with `CPU_MHZ`, set to 1 in the board header `embench-iot/config/riscv32/boards/ri5cyverilator/boardsupport.h`. `build_all.py --cpu-mhz` doesn't override it, because the header redefines the value, so scaling the runs means editing the header. #64 records the larger value used on F2. The second set is SPEC CPU2017, the suite µSTT ran in gem5 (`reference/uSTT`, `gem5/stt_config/ray_simpoint_restore.py`). We use the ten integer rate benchmarks: 500.perlbench_r, 502.gcc_r, 505.mcf_r, 520.omnetpp_r, 523.xalancbmk_r, 525.x264_r, 531.deepsjeng_r, 541.leela_r, 548.exchange2_r and 557.xz_r. Chipyard's workload builds them (`software/spec2017`, ucb-bar/spec2017-workload `83e3311`). It cross-compiles them with the RISC-V Linux toolchain from a SPEC installation named by `SPEC_DIR`, and runs them under Linux through FireMarshal (`marshal-configs/spec17-intrate*.json`). 548.exchange2_r is Fortran; the toolchain includes `riscv64-unknown-linux-gnu-gfortran`. SPEC is licensed. The kit (v1.0.1; SHA-256 of `install_archives/cpu2017.tar.xz` `ff7a81a9df8273b5372d0fe3bd6332b4695009cd7b655aa8073fb7e66e2ad618`), its installation, the RISC-V binaries built from it and the run directories never go in the repository, a public location or the shared course S3 bucket. The team's working copy is installed on the ECE servers, readable only by its owner; teammates get the kit from the instructor's Box folder. Only our Speckle config, scripts, the benchmark and input list, and results go in the repository. Under SPEC's fair-use rules, our numbers are research estimates, not SPEC results: the runs use non-reportable inputs and our own flags, so they are labeled as estimates and never compared with published SPEC scores. These are ten of the 23 rate benchmarks µSTT reports, so 6c compares the same programs, though on a different ISA, core, simulator and input size. The floating-point rate benchmarks aren't in Chipyard's workload, so µSTT's FP results have no counterpart here. µSTT ran ref inputs at SimPoints. At FireSim's 50 MHz a full ref run takes hours per benchmark per config, so we run the `test` inputs, with one copy, because our system has one core. The workload's configs, `spec17-intrate-test.json` included, run four copies (`--copies 4` in every job), so #64 generates a one-copy variant of the test config next to it in the submodule's `marshal-configs/`, untracked (see the F2 guide). #64 records the input size used. SPEC runs under Linux, so it depends on Linux booting on the Mega images, which #64 tests once the AFIs are built. Without Linux, the F2 set is the bare-metal set above. SPEC replaces the GAP graph kernels, which were planned for this slot before the team had SPEC. The public ChampSim traces of SPEC are x86 instruction traces, not programs BOOM can run.

---

## 11. Getting started (M0)

```bash
git clone https://github.com/Capheuss/boom-ustt.git && cd boom-ustt && git switch dev
cp ustt-env.local.sh.example ustt-env.local.sh   # edit for your machine
./build-setup.sh riscv-tools                     # roughly an hour, one time
./ustt make -C sims/verilator CONFIG=SmallBoomV3Config -j16
./ustt make -C sims/verilator CONFIG=SmallBoomV3Config run-asm-tests-fast   # all ISA tests
./ustt --vivado vivado -version                  # should print Vivado v2023.2
```

Then comment on #1 with your machine and the commit. This Small build is the environment smoke test; use `MediumBoomV3Config` for primary development and reported results.
