# Running boom-ustt on AWS F2 with FireSim

How to run our BOOM configs on an AWS EC2 F2 FPGA (#64). Only the Mega configs run on F2, with prefetching off (`MegaBoomV3NoPrefetchConfig` and its protected variants, added in #66); Small and Medium stay in Verilator. F2 is used for two things: the Spectre attacks on an FPGA, and cycle counts for benchmarks too long for Verilator. Verification (module tests, riscv-tests, Spike cosim, directed cases, switches-off) stays on Verilator, and hardware cost (#16) stays on the Vivado VCU118 and sky130 flows.

This guide adapts the FireSim F2 documentation that ships with our Chipyard (`sims/firesim/docs/AWS-EC2-F2-Initial-Setup/` and `sims/firesim/docs/Getting-Started-Guides/AWS-EC2-F2-Getting-Started/`), plus lessons from a separate course project's custom F2 port. Read those docs for anything not covered here.

Status (2026-12-01): both sides have run. The six Mega images (section 8) were built with the split in section 3, all met timing at 50 MHz, and are listed with their AGFIs on #64. The run side (sections 6 and 9) has run the smoke test and the impede-table sweep on bare metal with `scripts/f2/run-images.sh`; the attacks, the five-config benchmarks and the Linux boot come next. Correct this guide as you go, and post evidence on #64.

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

That instance is a general-purpose build machine: an `m7a.2xlarge` (8 vCPUs, 32 GiB, 10 GiB swap) with FPGA Developer AMI 1.19.2 (Ubuntu 24.04) and Vivado 2025.2. It is switched to an F2 instance type to run images. Its 120 GB root disk is mostly the Coral project's tools, leaving about 30 GB free. That is too little for Chipyard, a conda env and FireSim's manager, so we don't install them there. Everything except Vivado runs on the ECE servers:

| Step | Where | Notes |
| --- | --- | --- |
| Development, Verilator, Vivado 2023.2 for #16 | ECE LRC servers | Cannot build F2 images: the AWS F2 HDK needs Vivado 2024.1 or newer, and the ECE license is capped at 2023.10 |
| Build inputs: Chipyard elaboration, Golden Gate, host driver | ECE LRC servers | `scripts/f2/gen-rtl.sh`, about 17 minutes per config (section 5) |
| Vivado and AFI creation | The shared instance, as its usual build type | `scripts/f2/build-afis.sh`, one image after another (section 8) |
| Running images | The same instance, stopped and switched to `f2.6xlarge` (1 FPGA) | Switch it back when done |

F2 is available in `us-east-1`, `us-west-2` and `eu-west-2`. The shared instance is in `us-east-1`, so images are built there.

This follows what FireSim's manager does with an "externally provisioned" `localhost` build farm, minus the manager itself: `replace-rtl` locally, then `build-bitstream.sh` and `create-fpga-image` on the build host (`F2BitBuilder` in `deploy/buildtools/bitbuilder.py`). FireSim's default AWS mode, which launches its own `z1d.2xlarge` build and `f2.6xlarge` run instances, needs permissions and a VPC setup the course account doesn't give us.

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
- From an ECE server, the AWS CLI can start, stop, retype and inspect the instance (install it under the git-ignored `.tools/`). The account is shared by the whole course, and the team user can see other teams' instances, so name our instance's ID explicitly in every AWS command.

## 5. Build inputs on the ECE servers

From the commit to measure, in the repository root:

```bash
# Once per checkout: the aws-fpga SDK's static libraries, which the F2 host driver links.
cd sims/firesim/platforms/f2/aws-fpga-firesim-f2/sdk/userspace
source ../../release_version.txt
for d in utils fpga_libs/fpga_pci fpga_libs/fpga_dma fpga_libs/fpga_clkgen fpga_libs/fpga_mgmt; do
  (cd $d && make CC=/usr/bin/gcc OPT="-DCONFIG_LOGLEVEL=0 -DFPGA_PCI_BARS_MAX=64 -DCLI_VERSION='\"$RELEASE_VERSION\"'")
done
cd -

scripts/f2/gen-rtl.sh MegaBoomV3NoPrefetchConfig MegaBoomV3NoPrefetchSTTConfig ...
```

- `gen-rtl.sh` runs FireSim's `make replace-rtl` through `./ustt` for each config. It writes `hdk/cl/developer_designs/cl_<quintuplet>/` inside `aws-fpga-firesim-f2`, with the Vivado inputs in `design/` and the host driver in `driver/FireSim-f2`.
- `./ustt` supplies Chipyard's environment. The script also sets `FIRESIM_ENV_SOURCED` and `FS_DIR`, which is all FireSim's `env.sh` adds on top.
- Progress goes to `logs/64-f2/progress.log`, with a log per config next to it. Each run records the commit and whether the tree was dirty.
- Without the SDK libraries, everything is generated but the driver link fails (`cannot find -lfpga_mgmt`).
- `/misc/scratch` fills up. Point `sims/firesim/sim/generated-src`, `sims/firesim/sim/output` and `sims/firesim-staging/generated-src` at local disk with symlinks, as for the Verilator builds.
- The driver needs some conda libraries (`libriscv`, `libstdc++`, `libgmp` and others; check with `ldd`). Copy them next to it, as FireSim's manager does, before running it on the instance. It needs glibc 2.28 at most, which Ubuntu 24.04 provides.
- Record the commit on #64. Every image and every result must name it.

## 6. Running images

FireSim's manager isn't installed on the instance (section 3), so `scripts/f2/run-images.sh` does by hand what the manager's `infrasetup` and `runworkload` do on a `localhost` run farm (`deploy/runtools/run_farm_deploy_managers.py` and `runtime_config.py`): build the SDK's FPGA management tools (`sdk_setup.sh`), reserve 16 hugepages, stop XRT's `mpd`, clear and load slot 0, then start the host driver with the manager's plusargs. Our own baseline image was the smoke test, rather than the public BOOM image.

```bash
# From the ECE server, with the instance stopped: switch it to F2 and start it (ask the Coral project first).
aws ec2 modify-instance-attribute --instance-id <id> --instance-type '{"Value":"f2.6xlarge"}'
aws ec2 start-instances --instance-ids <id>

# Each driver with its conda libraries (section 5), named for the image; the same binaries for every image.
mkdir -p drivers/<name> && cp <driver dir>/FireSim-f2 drivers/<name>/
ldd drivers/<name>/FireSim-f2 | awk '/=> \/misc/ {print $3}' | xargs -I{} cp -L {} drivers/<name>/
strip --strip-debug drivers/<name>/libriscv.so     # 172 MB to about 20 MB
rsync -a -e "ssh -i <key>.pem" scripts/f2/run-images.sh drivers bin ubuntu@<dns>:boom-ustt-f2/

# On the instance:
sudo systemd-run --unit=ustt-runs --uid=ubuntu --gid=ubuntu --setenv=HOME=/home/ubuntu --setenv=USER=ubuntu \
  /home/ubuntu/boom-ustt-f2/run-images.sh --shutdown --smoke towers.riscv baseline=<agfi> ustt4=<agfi> ...
```

- **Per binary:** the script clears and reloads the slot (about 20 s), then runs `sudo ./FireSim-f2 +permissive +autocounter-readrate=1000 +autocounter-filename-base=<dir>/AUTOCOUNTER +permissive-off +prog0=<binary>`. The program loads over TSI and prints through HTIF; the driver exits with the program's exit code.
- **Results:** `~/boom-ustt-f2/runs/<name>/<bench>/` holds `uartlog` (the driver's output, with `mcycle`/`minstret`), `AUTOCOUNTER0.csv` on impede images, `rc` and `wall`. With `--shutdown`, the whole `runs/` directory, its log and the exit code go to `<F2_S3_PREFIX>/boom-ustt/status/` before the instance stops.
- **Speed:** the images run at the full 50 MHz (FMR 1.00). A binary takes 2 to 17 s plus the reload, so 11 binaries on three images took 16 minutes.

## 7. Build recipes for our configs

Every image uses the same `PLATFORM_CONFIG`, FPGA frequency and build strategy, so the cycle counts are comparable. `scripts/f2/gen-rtl.sh` and `scripts/f2/build-afis.sh` hard-code them. If you run FireSim's manager instead, the equivalent build recipe is:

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
| `ustt_mega_ustt` | `chipyard.MegaBoomV3NoPrefetchUSTTConfig` (4 impede entries, set by the sweep; the same RTL as USTT4, so it uses USTT4's image) |
| `ustt_mega_ustt4`, `ustt_mega_ustt8` | `chipyard.MegaBoomV3NoPrefetchUSTT4Config`, `…USTT8Config`: the rest of the impede-table sweep |

The baseline is `MegaBoomV3NoPrefetchConfig`, not upstream `MegaBoomV3Config`, which has prefetching on. FireSim's sample Mega recipe (`firesim_megaboom_singlecore_no_nic_l2_llc4mb_ddr3`) uses 50 MHz. The protected configs add a little logic, so check each build's timing report. If one config fails timing, lower `fpga_frequency` for **all** of them, not just that one. The target's cycle counts don't depend on the FPGA frequency, but a common setting keeps the builds comparable.

## 8. Building the images

Copy the build inputs to a boom-ustt directory on the instance, kept apart from the Coral project's files:

```bash
# On the instance: hdk_setup.sh needs a real git clone (it fetches IP with git-lfs).
mkdir -p ~/boom-ustt-f2 && cd ~/boom-ustt-f2
git clone https://github.com/firesim/aws-fpga-firesim-f2.git
git -C aws-fpga-firesim-f2 checkout <the submodule commit in our tree>
echo <boom-ustt commit> > COMMIT

# From the ECE server: the generated design directories, FireSim's build script and ours.
rsync -a -e "ssh -i <key>.pem" sims/firesim/platforms/f2/aws-fpga-firesim-f2/hdk/cl/developer_designs/cl_f2-* \
  ubuntu@<dns>:boom-ustt-f2/aws-fpga-firesim-f2/hdk/cl/developer_designs/
rsync -a -e "ssh -i <key>.pem" sims/firesim/platforms/f2/build-bitstream.sh scripts/f2/build-afis.sh ubuntu@<dns>:boom-ustt-f2/

# On the instance: run the chain as a system service, so it outlives the SSH session.
sudo systemd-run --unit=ustt-afis --uid=ubuntu --gid=ubuntu --setenv=HOME=/home/ubuntu \
  --working-directory=/home/ubuntu/boom-ustt-f2 /home/ubuntu/boom-ustt-f2/build-afis.sh --shutdown <Config>...
```

For each config, `build-afis.sh` does four things:
1. Runs `build-bitstream.sh` (FireSim's F2 build: `hdk_setup.sh`, then Vivado at 50 MHz, strategy `TIMING`).
2. Uploads the DCP tarball to the course bucket's team folder, under `<F2_S3_PREFIX>/boom-ustt/dcp/`.
3. Submits `aws ec2 create-fpga-image`.
4. Deletes the checkpoints, since the tarball is in S3.

It reads the bucket and prefix from `~/.f2_flow.env` on the instance (the Coral project's file), so the bucket name stays out of this repo. Don't create a new bucket, and don't let FireSim create one (its default is `firesim-<aws user>-<region>`): use the course bucket's team folder, as the Coral project does.

- **Builds one at a time,** several hours each. Start them when the Coral project doesn't need the instance.
- **Outputs:** in `~/boom-ustt-f2/results/<config>/` on the instance: `vivado.log`, the timing and utilization reports, `memory.log` (sampled once a minute, with the peak), and `create-fpga-image.json` with the AFI and AGFI IDs. `results/progress.log` summarizes the chain. On AWS you never get a bitstream file, only the AGFI.
- **Fails fast:** the chain checks Vivado, the git clone and S3 write access before the first build, and stops at the first failure.
- **`--shutdown`:** at the end, or on failure, the script uploads `progress.log` and the exit code to `<F2_S3_PREFIX>/boom-ustt/status/`, then stops the instance. The instance's shutdown behavior is "stop", not "terminate". Read the result from an ECE server with `aws s3 cp`, without starting the instance.
- **AFI state:** an AFI is usable about an hour after submission: `aws ec2 describe-fpga-images --region us-east-1 --owners self`.
- **Records:** post each AFI, AGFI, config and commit on #64, and keep them in an hwdb file (for example `sims/firesim-staging/ustt_config_hwdb.yaml`) for the run side.

## 9. Workloads

- **Bare metal.** The attacks (`tests/spectre/`) and the benchmarks are bare-metal programs. With FireSim's manager they would run through FireMarshal's bare-metal base (`deploy/workloads/bare-base.json`); with `run-images.sh` they run directly, and the attack's `SPECTRE_RESULT` line lands in each run's `uartlog`.
- **Check the baseline first.** The attacks were calibrated in Verilator, so the probe's hit/miss threshold may need recalibrating against FireSim's memory timing. Run them on the baseline image first and confirm it leaks before trusting a `NO_LEAK` on any protected image.
- **Larger benchmarks.** These are the reason to use F2. The longer bare-metal set is Embench-IoT (`software/embench/build.sh`), scaled with `CPU_MHZ`. The Linux set is the SPEC CPU2017 integer rate benchmarks (`software/spec2017`, `marshal-configs/spec17-intrate-test.json`), built from a SPEC installation named by `SPEC_DIR`, which stays off the repo and off any public bucket. They need a Linux boot on the Mega images first. Run one copy, since the system has one core: every job in the workload's `spec17-intrate-test.json` (at `83e3311`) runs `./intrate.sh <bench> --copies 4`, so use a copy of it with `--copies 1`. That config's paths are relative to the submodule's `marshal-configs/`, so it is generated there, untracked, rather than committed to the submodule; #64's Linux run adds the script that writes it. Use the same binary on every config.
- **Bare-metal binaries run as they are.** The riscv-tests benchmarks and CoreMark built for Verilator run unchanged with `run-images.sh` (section 6): FireSim's TSI loader and HTIF need no FireMarshal workload. Build CoreMark as `scripts/perf/run.sh` does, with `ITERATIONS` set and the counter hook in `scripts/perf/hooks/`.

## 10. Sharing the instance and cleanup

- The Coral project has priority. Check with Christopher before starting a build or switching the instance type.
- Use `build-afis.sh --shutdown` for unattended builds, so the instance stops itself when the chain ends.
- Keep boom-ustt's files in `~/boom-ustt-f2/`; the root disk has about 30 GB free.
- Switch the instance back to its usual build type after each F2 session. F2 instances cost much more per hour.
- Stop the instance when idle; its disk persists. Its DNS name changes on restart (section 4).
- If anything is ever launched outside the shared instance, tag it with the project name and terminate it when done.

## 11. Lessons from our first builds and runs

- **Vivado's settings script and `set -u`:** `/opt/Xilinx/2025.2/Vivado/settings64.sh` reads the unset `PYTHONPATH`, so a script running under `set -u` exits without a word. Relax `-u` while sourcing it, as `build-afis.sh` does.
- **Vivado isn't on `PATH`** in a `tmux` or non-login shell; source the settings script.
- **Use `systemd-run`, not `tmux` or `nohup`,** for jobs that must outlive the SSH session. Our first `tmux` launch disappeared when the session closed.
- **`hdk_setup.sh` needs a git clone:** an rsync copy without `.git` fails at `git rev-parse` and can't fetch `hdk/common/ip`. FireSim's manager also clones aws-fpga on the build host before copying its files over.
- **Reload the FPGA before every run.** The simulation's state survives the driver's exit. On the first run attempt, three binaries ran on one load, then the fourth deadlocked at target cycle 0 and the fifth hung at startup. FireSim's manager reflashes before each simulation; `run-images.sh` does the same.
- **The AutoCounter covers the whole simulation**, not the benchmark's timed region. The load (stall counter flat), the benchmark, and then HTIF printing show up as separate segments: the core spins on HTIF while the host prints, and on µSTT images that spin stalls at a steady 87.5%. Take the stall share over the benchmark's own window: from the first sample where the counter rises, for `mcycle` cycles.
- **Don't cancel `--shutdown` by racing it.** `shutdown -c` issued before the script's own `shutdown -h +1` cancels nothing, and the pending shutdown blocks SSH logins meanwhile. Run extra binaries in the same chain instead.
- **No email from here:** the ECE servers have no working outgoing mail, and the course account can't use SNS. Check results through S3 instead (section 8).

## 12. Lessons from a custom F2 port

These come from a separate course project that ported its SoC to F2 by hand. FireSim handles most of them already, but they help when debugging:
- **Vivado version:** F2 images need Vivado 2024.1 or newer, which only the AWS FPGA Developer AMI has here.
- **Simulation defines:** xsim builds of Chisel output need `SYNTHESIS` defined, which drops assertions xsim cannot compile. Unreset registers start as X in xsim, unlike Verilator, so enable randomized initial values.
- **DDR in simulation:** the shell's DDR block must be taken out of reset, or it never calibrates.
- **DNS and login:** the instance's public DNS name changes on every restart, and the login user on the FPGA Developer AMI is `ubuntu`.
- **Two instance types:** build on a general-purpose instance, then run on an F2 instance. The FireSim manager's build and run farms follow the same split.
