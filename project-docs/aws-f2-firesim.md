# Running boom-ustt on AWS F2 with FireSim

How to run our BOOM configs on an AWS EC2 F2 FPGA (#64). Only the Mega configs run on F2, with prefetching off (`MegaBoomV3NoPrefetchConfig` and its protected variants, added in #66); Small and Medium stay in Verilator. F2 is used for two things: the Spectre attacks on an FPGA, and cycle counts for benchmarks too long for Verilator. Verification (module tests, riscv-tests, Spike cosim, directed cases, switches-off) stays on Verilator, and hardware cost (#16) stays on the Vivado VCU118 and sky130 flows.

This guide adapts the FireSim F2 documentation that ships with our Chipyard (`sims/firesim/docs/AWS-EC2-F2-Initial-Setup/` and `sims/firesim/docs/Getting-Started-Guides/AWS-EC2-F2-Getting-Started/`), plus lessons from a separate course project's custom F2 port. Read those docs for anything not covered here.

Status: the commands below come from the FireSim 1.22.0 docs and sample configs in this tree. The F2 runs themselves, and any changes to this flow they need, are #64's work; that PR updates this guide with what actually ran. Post evidence on #64.

## 1. Why FireSim, not a custom port

BOOM has no F2 support of its own, but FireSim does, and Chipyard includes it:
- `sims/firesim` is FireSim 1.22.0. F2 support arrived in 1.21.0, and 1.22.0 fixed its timing, PCI and shim issues (`sims/firesim/CHANGELOG.md`).
- `sims/firesim/platforms/f2/` holds the AWS shell integration, and `deploy/bit-builder-recipes/f2.yaml` builds the image with `F2BitBuilder`.
- `sims/firesim-staging/sample_config_build_recipes.yaml` already builds BOOM V3 for F2 (`firesim_boom_singlecore_no_nic_l2_llc4mb_ddr3`).

FireSim supplies what a custom port has to build by hand: the shell wrapper, the host link, a program loader, the DRAM interface and workload management.

## 2. What FireSim numbers mean

- **Cycle-exact, but not the same as Verilator.** FireSim simulates the target RTL cycle by cycle (Golden Gate's FAME-1 transform), so the core behaves as in Verilator. The memory system is FireSim's timing model (`FRFCFS16GBQuadRankLLC4MB`: an LLC plus DDR3 timing) rather than Chipyard's Verilator DRAM model. Cycle counts therefore differ from Verilator's. Compare F2 numbers only with F2 numbers from the same `PLATFORM_CONFIG` and FPGA frequency.
- **Not hardware cost.** FPGA utilization includes FireSim's transforms and bridges, so it says nothing about the cost of STT. Use #16 for that.
- **Assertions.** Adding `WithSynthAsserts` to the `PLATFORM_CONFIG` puts the RTL's assertions, including our `[boom-ustt]` STT checks, on the FPGA. The driver prints the assertion, its module path and cycle, then stops (`sims/firesim/docs/Advanced-Usage/Debugging-and-Profiling-on-FPGA/Assertion-Synthesis.rst`).

## 3. Where each step runs

We reuse the AWS instance and key pair from the Coral NPU course project; Christopher controls both. **The Coral project has priority on the instance**: run boom-ustt builds and simulations only when it is free, and coordinate with him first.

That instance is a general-purpose build machine (an `m7a.2xlarge` with the AWS FPGA Developer AMI, Ubuntu). It is switched to an F2 instance type to run images. FireSim supports exactly this split with "externally provisioned" build and run farms, which use a machine you already have instead of launching new ones:

| Step | Where | Notes |
| --- | --- | --- |
| Development, Verilator, Vivado 2023.2 for #16 | ECE LRC servers | Cannot build F2 images: the AWS F2 HDK needs Vivado 2024.1 or newer, and the ECE license is capped at 2023.10 |
| FireSim manager and image builds | The shared instance, as its usual build type | Build farm: `localhost`. A BOOM build takes a few hours, and Vivado can use more than 32 GiB on large designs |
| Running images | The same instance, stopped and switched to `f2.6xlarge` (1 FPGA) | Run farm: `localhost`. Switch it back when done |

F2 is available in `us-east-1`, `us-west-2` and `eu-west-2`. The shared instance is in `us-east-1`, so images are built there.

FireSim's default AWS mode instead launches its own `z1d.2xlarge` build instances and `f2.6xlarge` run instances. That needs an EC2 key pair named `firesim`, the `firesim` VPC and security groups from `deploy/awstools/aws_setup.py`, and permission to launch instances. We don't use it. If the shared instance's AWS user turns out to allow it, it would allow building the five images in parallel; see `sims/firesim/docs/AWS-EC2-F2-Initial-Setup/`.

## 4. Access

- Use the same key pair and SSH procedure as the Coral NPU project. Ask Christopher for the key; each person keeps it in their own location. Never commit the key, AWS access keys or anything from `~/.aws`.
- Restrict the key once, or SSH refuses it: `chmod 400 <key>.pem`.
- Look up the instance's public DNS name before every session. It changes each time the instance stops and starts, including after an instance-type switch. In the EC2 console: Instances, select the instance, copy "Public IPv4 DNS" (host name only, without `https://`).
- The login user on the FPGA Developer AMI is `ubuntu`:

  ```bash
  ssh -i /path/to/<key>.pem ubuntu@<public-dns>
  ```
- Keep boom-ustt's checkout, builds and results in their own directory on the instance, separate from the Coral project's.
- The shared instance is an `m7a.2xlarge` (8 vCPUs, 32 GiB, 10 GiB swap) running FPGA Developer AMI `1.19.2` (Ubuntu 24.04) with Vivado 2025.2. That AMI is the version FireSim 1.22.0 is tested against (`get_f2_ami_name` in `deploy/awstools/awstools.py`). Its 120 GB root disk has about 30 GB free; most of the rest is the Coral project's tools.
- The instance's AWS CLI is already set up as the team's IAM user, which can create AFIs and write to the team folder of the course S3 bucket (section 8). It can't use SNS, so FireSim's build-notification emails don't work.
- The AWS account is shared by the whole course, and the team user can see other teams' instances. Name our instance's ID explicitly in every AWS command.

## 5. Repository on the manager

Clone this repository rather than upstream Chipyard, so the target configs include our switches:

```bash
git clone https://github.com/Capheuss/boom-ustt.git
cd boom-ustt
git checkout <commit to measure>
./build-setup.sh            # Chipyard's setup: submodules, RISC-V tools, conda env
cd sims/firesim
source sourceme-manager.sh  # every session
firesim managerinit --platform f2
```

- `managerinit` asks for AWS credentials (region `us-east-1`, output format `json`) and an optional email address for build notifications. Then it writes the manager config files in `sims/firesim/deploy/`.
- Point the manager at the instance itself: in `deploy/config_build.yaml`, use the `externally_provisioned` build farm recipe with `build_farm_hosts: [localhost]` and a `default_build_dir`. In `deploy/config_runtime.yaml`, use the `externally_provisioned` run farm recipe with `localhost` as the only run host (`EC2InstanceDeployManager`, one FPGA). The recipes are in `deploy/build-farm-recipes/` and `deploy/run-farm-recipes/`.
- Our `./ustt` wrapper is set up for the ECE servers (`ustt-env.local.sh`, conda under `/misc/scratch`). On the manager, use Chipyard's own environment from `build-setup.sh` and `sourceme-manager.sh` instead.
- Record the commit on #64. Every image and every result must name it.

## 6. First run: the public BOOM image

Before building anything, check the setup with the prebuilt public BOOM image (`firesim_boom_singlecore_no_nic_l2_llc4mb_ddr3` in `sims/firesim-staging/sample_config_hwdb.yaml`, `LargeBoomV3Config`). In `sims/firesim/deploy/config_runtime.yaml`, set `default_hw_config: firesim_boom_singlecore_no_nic_l2_llc4mb_ddr3`. Then follow "Launching a Simulation" in `Running-a-Single-Node-Simulation.rst`:

```bash
H=$CY_DIR/sims/firesim-staging/sample_config_hwdb.yaml
R=$CY_DIR/sims/firesim-staging/sample_config_build_recipes.yaml
firesim launchrunfarm -a $H -r $R      # with an externally provisioned farm, this launches nothing
firesim infrasetup    -a $H -r $R
firesim runworkload   -a $H -r $R
firesim terminaterunfarm -a $H -r $R   # stops the simulation; it does not stop the instance
```

Run these with the instance switched to `f2.6xlarge`.

## 7. Build recipes for our configs

Add one recipe per config to a build-recipes file, for example `sims/firesim-staging/ustt_config_build_recipes.yaml`. Copy the BOOM sample and change only the name and `TARGET_CONFIG`. Every recipe must use the same `PLATFORM_CONFIG` and `fpga_frequency`, so the cycle counts are comparable:

```yaml
ustt_mega_stt:
    PLATFORM: f2
    TARGET_PROJECT: firesim
    TARGET_PROJECT_MAKEFRAG: ../../generators/firechip/chip/src/main/makefrag/firesim
    DESIGN: FireSim
    TARGET_CONFIG: WithDefaultFireSimBridges_WithFireSimTestChipConfigTweaks_chipyard.MegaBoomV3NoPrefetchSTTConfig
    PLATFORM_CONFIG: WithSynthAsserts_WithAutoILA_FRFCFS16GBQuadRankLLC4MB_BaseF2Config
    deploy_quintuplet: null
    platform_config_args:
        fpga_frequency: 50
        build_strategy: TIMING
    post_build_hook: null
    metasim_customruntimeconfig: null
    bit_builder_recipe: bit-builder-recipes/f2.yaml
```

| Recipe | `TARGET_CONFIG` suffix |
| --- | --- |
| `ustt_mega_baseline` | `chipyard.MegaBoomV3NoPrefetchConfig` |
| `ustt_mega_conservative` | `chipyard.MegaBoomV3NoPrefetchConservativeConfig` |
| `ustt_mega_stt` | `chipyard.MegaBoomV3NoPrefetchSTTConfig` |
| `ustt_mega_stt_agematrix` | `chipyard.MegaBoomV3NoPrefetchSTTAgeMatrixConfig` |
| `ustt_mega_ustt` | the Mega µSTT variant (#8, #66) |

The baseline is `MegaBoomV3NoPrefetchConfig`, not upstream `MegaBoomV3Config`, which has prefetching on. FireSim's sample Mega recipe (`firesim_megaboom_singlecore_no_nic_l2_llc4mb_ddr3`) uses 50 MHz. The protected configs add a little logic, so check each build's timing report. If one config fails timing, lower `fpga_frequency` for **all** of them, not just that one. The target's cycle counts don't depend on the FPGA frequency, but a common setting keeps the builds comparable.

## 8. Building the images

List the recipes under `builds_to_run` in `sims/firesim/deploy/config_build.yaml`, then:

```bash
firesim buildbitstream -r $CY_DIR/sims/firesim-staging/ustt_config_build_recipes.yaml
```

- **Builds one at a time:** with the `localhost` build farm, builds run on the shared instance one after another, a few hours each. Start them when the Coral project doesn't need the instance, and plan for the five images to take most of a day.
- **S3 bucket:** don't let FireSim create one (its default is `firesim-<aws user>-<region>`). Use the course bucket's team folder, as the Coral project does, with boom-ustt's files under `<team prefix>/boom-ustt/`. The bucket and prefix are in `~/.f2_flow.env` on the instance. Keep the bucket name out of this repo. With FireSim's manager, set the name in `deploy/bit-builder-recipes/f2.yaml`.
- **Outputs:** `deploy/results-build/<build>/` holds `AGFI_INFO` and the Vivado outputs. The manager also prints a `config_hwdb.yaml` entry with the `agfi:` ID. On AWS you never get a bitstream file, only the AGFI.
- **Records:** add each entry to an hwdb file next to the recipes (for example `ustt_config_hwdb.yaml`), and post the AGFI, config and commit on #64.

## 9. Workloads

- **Bare metal.** The attacks (`tests/spectre/`) and the benchmarks are bare-metal programs. FireSim runs them through FireMarshal's bare-metal base (`deploy/workloads/bare-base.json`, and "FireMarshal" under `sims/firesim/docs/Advanced-Usage/Workloads/`). Build each binary for FireSim's memory map and define a workload that points `common_bootbinary` at it. The workload must collect `uartlog`, where the attack prints its `SPECTRE_RESULT` line.
- **Check the baseline first.** The attacks were calibrated in Verilator, so the probe's hit/miss threshold may need recalibrating against FireSim's memory timing. Run them on the baseline image first and confirm it leaks before trusting a `NO_LEAK` on any protected image.
- **Larger benchmarks.** These are the reason to use F2. The longer bare-metal set is Embench-IoT (`software/embench/build.sh`), scaled with `CPU_MHZ`. The Linux set is the SPEC CPU2017 integer rate benchmarks (`software/spec2017`, `marshal-configs/spec17-intrate-test.json`), built from a SPEC installation named by `SPEC_DIR`, which stays off the repo and off any public bucket. They need a Linux boot on the Mega images first. Run one copy, since the system has one core: every job in the workload's `spec17-intrate-test.json` (at `83e3311`) runs `./intrate.sh <bench> --copies 4`, so use a copy of it with `--copies 1`. That config's paths are relative to the submodule's `marshal-configs/`, so it is generated there, untracked, rather than committed to the submodule; #64's Linux run adds the script that writes it. Use the same binary on every config.

Set `default_hw_config` and `workload_name` in `deploy/config_runtime.yaml`, then use `launchrunfarm`, `infrasetup` and `runworkload` as in section 6, with `-a` pointing at our hwdb file. Results land in `deploy/results-workload/<date>-<workload>/`. Copy what you need off the manager before terminating anything.

## 10. Sharing the instance and cleanup

- The Coral project has priority. Check with Christopher before starting a build or switching the instance type.
- Switch the instance back to its usual build type after each F2 session. F2 instances cost much more per hour.
- Stop the instance when idle; its disk persists. Its DNS name changes on restart (section 4).
- If anything is ever launched outside the shared instance, tag it with the project name and terminate it when done.

## 11. Lessons from a custom F2 port

These come from a separate course project that ported its SoC to F2 by hand. FireSim handles most of them already, but they help when debugging:
- **Vivado version:** F2 images need Vivado 2024.1 or newer, which only the AWS FPGA Developer AMI has here.
- **Simulation defines:** xsim builds of Chisel output need `SYNTHESIS` defined, which drops assertions xsim cannot compile. Unreset registers start as X in xsim, unlike Verilator, so enable randomized initial values.
- **DDR in simulation:** the shell's DDR block must be taken out of reset, or it never calibrates.
- **DNS and login:** the instance's public DNS name changes on every restart, and the login user on the FPGA Developer AMI is `ubuntu`.
- **Two instance types:** build on a general-purpose instance, then run on an F2 instance. The FireSim manager's build and run farms follow the same split.
