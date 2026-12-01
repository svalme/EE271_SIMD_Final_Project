> **Note (added when the branch was merged):** this file was written by the partner on branch `nr-dev-v2` and is kept unchanged below. It describes the **NWB_ABCE design and its flow**: the design now in `unoptimized_verilog/logical/`, the synthesis flow in `unoptimized_verilog/synth/` and the root `Makefile` (all adopted from that branch). Its measured results and run status are as of the evening of Nov 30. Our own flow, which produced our carry-save results (v2 to v6), is described in `unoptimized_verilog/synth_full/README.md`; the project overview is `README.md`, and our line's description, results and decisions are `README_CARRY_SAVE.md`, `RESULTS_CARRY_SAVE.md` and `DECISIONS_CARRY_SAVE.md`.

# EE271 SIMD Accelerator — Part 3 optimization (`nr-dev-v2`)

**Status: November 30, 2026 (evening, PST).** This branch integrates the NWB_ABCE carry-save architecture into the normal Part 2 RTL and synthesis flow. The intended final configuration is **86 PEs at 0.8 ns**. The handoff records passing official VCS comparisons for all three 86-PE workloads. The latest measured integrated-architecture result reported here is the 16-PE **experimental** ABCE run at 0.8 ns. The 86-PE FoM of approximately **90.1** is a projection; its mapped area, power and timing are pending in this handoff.

This README is a team handoff: how to run the design, why we made the changes, what worked, what failed, and what remains to be checked before submission.

## Quick start

On FarmShare, use a clean checkout of `nr-dev-v2`. Use a separate checkout/worktree for each concurrent synthesis run; the home directory is shared between machines. Do not run different configurations in the same synthesis directory.

```tcsh
# Start tcsh if your login shell is bash.
tcsh
# From the repository root:
module purge
module load base
module load vcs/S-2021.09-SP1
module load dc_shell/S-2021.06-SP5-4
# One-time setup if you do not already have the environment:
# conda env create -n ee271 -f requirements.yml
conda activate ee271
setenv PATH "$PWD/simulator/bin:$PATH"
setenv PYTHONPATH "$PWD/simulator"
setenv SNPSLMD_QUEUE true
setenv SNPS_MAX_WAITTIME 21600
setenv SNPS_MAX_QUEUETIME 21600
chmod +x simulator/bin/ivd-* equivalence_testing/check_results.sh
rehash
```

Use your existing course Python environment if you have one. The explicit module and PATH commands above mirror `load_modules.sh` without relying on its `lsof` path lookup. In the earlier run, the `lsof` warning was nonfatal; sourcing that tcsh script in Bash produced errors. Verify `which vcs`, `which dc_shell-t` and `which ivd-gv` before running. `PYTHONPATH` lets the checkout’s `ivd-*` scripts import `simulator/src`.

### Official functional verification

From the repository root:

```tcsh
make equivalence PE_COUNT=86
```

The root target builds VCS once via the staff `hw` target, then runs `int8_run`, `int16_run` and `int32_run` with `DUMP=0`. It requires a passing comparison in each log. Logs go to `equivalence_testing/logs/main_86/` by default; supply a new `EQ_LOG_DIR` to retain an earlier successful run. Check the cycle count and comparison in every log:

```tcsh
grep -E 'Computation took|Test PASSED|Test FAILED' equivalence_testing/logs/main_86/int{8,16,32}.log
```

To run one mode on its own, use the corresponding staff target, for example `make -C equivalence_testing int8_test PE_COUNT=86 DUMP=0`. The staff `*_run` targets alone reuse the existing simulator; rebuild with `make -C equivalence_testing hw PE_COUNT=86` whenever the RTL or PE count changes. The staff comparison script prints its verdict, so checking for a zero exit status alone does not establish equivalence.

If `check_results.sh` was not executable, fix permissions and run `./check_results.sh result.bits out.bits` immediately, before the next workload overwrites the files. We encountered this on INT8; the comparison subsequently passed. For a clean submission log, rerun that test or record the successful comparison separately.

### Synthesize the integrated design

From the repository root:

```tcsh
make synthesize PE_COUNT=86 CLK_PERIOD=0.8 TARGET_AREA=1000000
make results
```

These are the defaults; `make synthesize` also works without arguments. The root target delegates to `unoptimized_verilog/synth/Makefile`, which generates `defines.sv` with the requested PE count and runs the consolidated `dc_synth.tcl` on the integrated RTL. No experimental variant installation is needed. Use a fresh worktree or archive prior outputs before rerunning: the target refuses to overwrite existing `compile.log`, `results.txt`, `run_config.txt`, `reports/` or `netlist/`.

The main flow runs top-down `compile_ultra` with the supplied Nangate library, without retiming or automatic clock gating. It allows DC to optimize or ungroup the datapath while preserving designated control boundaries. `make results` prints the saved synthesis summary; it does not rerun synthesis or compute FoM.

A queue message such as `Still waiting for feature 'DC-Expert'` is a license wait, not an RTL failure. The queue timeout configured above is six hours. `compile_ultra` may also go silent during active optimization. From another terminal, inspect `unoptimized_verilog/synth/compile.log` and `top -u $USER` (DC may appear as `common_...`, not `dc_shell`).

## 1. Objective and why 86 PEs

The assignment minimizes:

```
FoM = (T8 + T16 + T32)^2.3 * area * power * 1e-15
Tmode = cycle_count * clock_period_ns
area = total mapped cell area (um^2)
power = high-effort net switching + cell leakage (mW)
```

Area must remain below 1,000,000 um² and timing must meet the reported clock. Do not use total power including cell internal power for this FoM.

Each PE has 64 logical accumulator bits. A MAC updates four signed INT8 products into four 16-bit lanes, two signed INT16 products into two 32-bit lanes, or one signed INT32 product into one 64-bit lane. The PE accumulates each dot product over multiple MACs. Each staff workload has 256 groups of outputs when normalized by outputs per PE:

| Mode | Matrix | Outputs | Outputs per PE | PE-sized groups |
|---|---|---:|---:|---:|
| INT8 | 1024 x 1024 | 1024 | 4 | 256 |
| INT16 | 512 x 512 | 512 | 2 | 256 |
| INT32 | 256 x 256 | 256 | 1 | 256 |

The number of passes over the vector is `ceil(256 / PE_COUNT)` for these three workload sizes. At 85 PEs we need four passes; at 86 we need three; at 128 we need two. Adding PEs between these thresholds generally increases area and power without reducing pass count. The 128-PE option is projected to exceed our area budget. Hence 86 is the smallest three-pass configuration and a strong candidate, not a hard requirement of the ISA.

| Mode | MAC cycles at 86 PEs, excluding overhead | ABCE local Verilator cycles |
|---|---:|---:|
| INT8 | 3072 | 3132 |
| INT16 | 1536 | 1609 |
| INT32 | 768 | 841 |
| Total | 5376 | 5582 |

The difference is instruction/setup/serialized rare-operation and pipeline overhead. The cycle column comes from local Verilator runs recorded in `unoptimized_verilog/variants_cs/validation/e_cycles.tsv`; the integrated RTL was also checked locally at 16, 86 and 128 PEs. The handoff records a matching VCS INT8 count and passing VCS comparisons for all modes. Check the saved VCS INT16/INT32 cycle lines before citing 5,582 as an official total.

## 2. Optimization history and lessons

### Synthesis settings and early arithmetic experiments

- **Retiming off:** At 16 PEs and 2 ns, retiming increased sequential state and area substantially. Turning it off reduced area from 198,973 to 169,686 um² and qualifying power from 40.39 to 36.64 mW. This was a clear improvement without changing the RTL.
- **Memory preservation:** Staff warned that placeholder memory outputs can allow DC to remove the output memory and upstream computation. The main Tcl applies `set_dont_touch` to `u_buffer/u_output_mem` immediately after `link` and checks that it is an array placeholder. Verify that the complete datapath survives mapping. A tiny area result from deleted hardware is invalid.
- **Clock gating:** In our 2 ns retime-off experiment, area fell slightly but qualifying power increased dramatically (36.64 to 108.89 mW). Rejected. Other team experiments had different clock-gating results; the important point is that neither justified adoption for FoM.
- **Multiplier reuse:** Tried replacing seven independent native multipliers (1 x 32-bit, 2 x 16-bit, 4 x 8-bit) with four reused native multipliers. The standalone PE at 2 ns had 11,667 um² and 2.30 mW versus 11,592 um² and 2.67 mW for baseline, but missed timing by 0.0636 ns. At 1.4 ns both missed timing; reuse was worse. The measured timing penalty outweighed the power reduction. Mode selection before multiplication and weaker arithmetic mapping were suspected causes. Keep the native multipliers in the final design.
- **Other team experiments:** The teammate reported about 20% higher area and worse timing for a masked Dadda multiplier. Four shared half-width multipliers saved about 7% area but degraded timing substantially, and input-register pipelining increased area by roughly 50%. Two-step rounding saved about 14% area in its experiment. These measurements came from separate variants and are not additive. Bottom-up cluster synthesis showed runtime benefits on the teammate branch, but our final flow synthesizes the design top-down in one run.

### Shared rare operations and carry-save accumulation

RND (round-to-nearest, ties to even), OUT (signed saturation/output) and precision changes are comparatively infrequent versus MAC. Each `pe_cluster` has one `rare_unit` instance (`u_unit`). The clusters process their slots in parallel, one PE slot per cycle per cluster. At 86 PEs there are ten eight-PE clusters and one six-PE cluster. The sequencer still walks eight slots, but slots 6 and 7 cannot write back to a nonexistent PE in the tail cluster. This trades a small number of cycles for a substantial area reduction. The teammate's shared-unit experiment reported roughly 11% less area and 3.5% less power at 16 PEs with about 1.65% more cycles.

The conventional MAC feedback path includes a carry-propagating addition. We evaluated two carry-save representations to remove that long carry chain from the common MAC loop:

| Variant | Logical representation | Tradeoff |
|---|---|---|
| PCS (partial carry-save) | 64 sum bits + 15 inter-block carry bits (4-bit blocks) | Fewer registers, but local carry propagation and more complex timing |
| NWB (no rounding write-back adder) | 64-bit sum vector + 64-bit carry vector | More state, but avoids a carry-propagating add in the MAC feedback loop |

MAC shifts the compressor carry left by one, so it cannot set carry bit 0. RND can set that bit: `rare_unit` writes the shifted quotient into the sum vector and the rounding increment into the least significant bit of each active carry lane. This eliminates the final rounding-increment adder; the shared unit still resolves sum plus carry before rounding or saturation. MAC suppresses carries into bits 16, 32 and 48 for INT8 and into bit 32 for INT16. When a MAC would change the precision of dirty state, `ser_sequencer` first resolves it with the stored mode using a zero-shift RND sequence.

PCS was smaller in both comparisons. NWB met setup at 1.1 ns and NWB_ABC met setup at 0.9 ns; the corresponding PCS runs had small negative slack. The ability to meet setup at the target clock outweighed the area difference.

### A / B / C / E: the final NWB changes

| Optimization | What changed | Why |
|---|---|---|
| A — running addresses | `ser_sequencer` loads `ma` and `mb` from the base offsets, then increments them in `Q_NEXT` when another serialized iteration remains. Addresses hold through stalls and the execute/write phases. | Move the base-plus-stride calculation off the issue path. |
| B — cluster-local registered control | In ABC the cluster bank also carries regular mode and operation; in ABCE `local_control.u_control` (`cs_local_control`) carries regular valid and shared rare-operation controls. The buffer command stream is delayed at the same boundary, and completion waits for pending work. | Reduce global control fanout while keeping operands and instructions aligned. |
| C — rare-unit pipeline | `cl[c].u_cluster.select_stage` registers the selected sum, carry, slot, validity and mode/instruction metadata before `u_unit` resolves the accumulator. The next register captures the resolved value and rounding metadata. | Separate accumulator selection from carry resolution. The existing sequencer schedule absorbs these stages in the tested workloads. |
| E — per-PE registered predecode | One `cs_e_decode` (`u_decode`) per cluster computes regular-operation controls before B’s existing boundary. Each `cs_e_control_bank` (`pe[j].u_decoded_control`) registers 11 bits for its `pe_nwb_e` (`pe[j].u_pe`). | Localize regular PE control and replace nested selection with parallel gating. |

In ABC at 0.9 ns, the reported critical path ran from the cluster’s INT32 control bit to a PE sum register. ABCE registers one-hot MAC/PASS precision selects, MAC/CLR strobes, separate sum/carry holds and the outer carry-boundary enable; the middle boundary uses the INT32 MAC select. The seven native signed multipliers are unchanged. The PE gates their products with the registered one-hot MAC selects and ORs the results. It also uses parallel selection for accumulator updates. Rare accumulator write-back still takes priority over OUT, and OUT suppresses regular updates. E added zero workload cycles relative to ABC in local tests.

The 16-PE mapping reported two 24-bit cluster banks and sixteen 11-bit PE banks for ABCE, versus two 30-bit cluster banks for ABC. The arithmetic difference, `16*11 - 2*6 = 164` bits, matches the reported sequential-cell increase from 3,474 to 3,638. At 86 PEs the RTL has ten 24-bit cluster banks and one 22-bit tail bank; relative to ABC the register-bit increase is `86*11 - 11*6 = 880`, not a mapped result. The Tcl disables ungrouping and boundary optimization for the cluster bank, E decoder and per-PE bank instances. It checks the mapped counts without freezing the arithmetic hierarchy.

## 3. Measured results

Full-design runs unless explicitly noted. Area and power rounded for display. FoM uses the cycle totals associated with each architecture. These are reported historical experiment results, not a new synthesis of the integrated checkout. The raw Caddy reports and official VCS logs are not checked into this branch. `MET` refers to setup timing, not an assertion that every electrical rule or equivalence check passed.

| Configuration | PEs | Period (ns) | Area (um²) | Power (mW) | Cycles | Setup | FoM |
|---|---:|---:|---:|---:|---:|---|---:|
| Original, retime ON | 16 | 2.0 | 198,973 | 40.3898 | 29,032 | MET | 727.87 |
| Original, retime OFF | 16 | 2.0 | 169,686 | 36.6382 | 29,032 | MET | 563.07 |
| Original, clock gating | 16 | 2.0 | 168,258 | 108.8903 | 29,032 | MET | 1659.40 |
| PCS | 16 | 1.1 | 126,027 | 70.9086 | 29,538 | FAIL (~-0.0005 ns) | 212.93* |
| NWB | 16 | 1.1 | 129,516 | 70.6614 | 29,538 | MET | 218.07 |
| PCS_ABC | 16 | 0.9 | 128,684 | 86.4357 | 29,541 | FAIL (~-0.0004 ns) | 167.09* |
| NWB_ABC | 16 | 0.9 | 132,118 | 84.8698 | 29,541 | MET | 168.44 |
| NWB_ABCE | 16 | 0.8 | 134,866 | 93.1708 | 29,541 | MET (+0.0000855 ns) | 143.97 |

`*` Arithmetic FoM only; timing failed, so not a valid submission result. The 16-PE ABCE run had zero setup/hold violations but residual electrical design-rule violations. Its batch status also did not itself check equivalence; functional validation was done separately.

The main lesson: reducing period outweighed the increased power and modest area/register overhead of E. NWB_ABCE's 16-PE FoM is about 14.5% below NWB_ABC and 74.4% below the original retime-off run. This does not guarantee 86-PE timing.

### Scaling to 86 PEs (projections only)

Using linear scaling of the 16-PE mapped area and qualifying power, and the 86-PE workload cycle count of 5582:

| Candidate | Period | Estimated area | Estimated power | Estimated FoM |
|---|---:|---:|---:|---:|
| NWB_ABC | 0.9 ns | 710,135 | 456.18 | 105.40 |
| NWB_ABCE | 0.8 ns | 724,905 | 500.79 | 90.09 |

Actual area, power, clock feasibility and buffering overhead need measurement. A 128-PE ABCE extrapolation gives ~1.079M um², above the limit. The team's reported best measured timing-met result before these full-size runs was teammate v6, 86 PEs at 1.1 ns, FoM 145.6 (bottom-up). Keep this as a comparison/fallback, not as a result of this branch.

## 4. What the timing reports taught us

| Design | Observed limiting path |
|---|---|
| PCS 1.1 ns | Sequencer index -> controller address/offset register |
| NWB 1.1 ns | Serialized selector -> shared-unit selected accumulator register |
| NWB_ABC 0.9 ns | Cluster precision-control register -> PE accumulator sum register |
| NWB_ABCE 0.8 ns | Shared rounding shift register -> rounded-value register |

For ABCE at 16 PEs, the exact worst setup slack was +0.0000855327 ns; worst hold slack was +0.0654547 ns. The worst path was `cl[1].u_cluster/u_unit/round_shift_reg[0]` to `.../r_val_reg[20]`. Top-20 setup paths also included sequencer/address logic and PE MAC paths, so further period reduction would likely require multiple changes rather than only optimizing rounding.

Residual electrical constraints: 16-PE ABCE reported 27 violations (one high-fanout protected reset and 26 capacitance violations). These are separate from setup/hold; inspect the final reports and clarify submission expectations rather than suppressing constraints. Do not infer timing closure from rounded `0.00` or an intermediate compile progress table.

## 5. Repository layout and current run status

| Path | Purpose |
|---|---|
| `unoptimized_verilog/logical/top.sv` | Integrated `top`, `ser_sequencer`, `pe_cluster`, `rare_unit` and ABCE PE/control logic |
| `unoptimized_verilog/logical/controller.sv` | Staff-compatible instruction/buffer interface with registered one-hot mode and opcode outputs |
| `unoptimized_verilog/logical/array.sv` and `unoptimized_verilog/synth/macros/array.sv` | Behavioral array for simulation and supplied placeholder for synthesis, respectively |
| `unoptimized_verilog/synth/` | Makefile, consolidated DC Tcl, supplied libraries/macros, generated reports and netlists |
| `unoptimized_verilog/variants_cs/` | Experimental PCS/NWB variants and A/B/C/E infrastructure; not needed for normal integrated synthesis |
| `unoptimized_verilog/synth_pe/` | Standalone PE experiments |
| `unoptimized_verilog/validation/` | Standalone RTL testbenches |
| `unoptimized_verilog/variants_cs/validation/` | Variant comparisons, batch regression test and local workload cycle tables |
| `equivalence_testing/` | Staff hardware/software comparison workflow |
| `simulator/` | Reference simulator, compiler, assembler and generators |

These run locations and statuses are from the November 30 handoff. They are not live job checks.

| Host / checkout | Configuration | Last recorded status |
|---|---|---|
| Caddy11 / `~/EE271-CS-ABCE` | 16 PE NWB_ABCE, 0.8 ns | Synthesis complete, setup/hold met |
| Caddy08 / `~/EE271-CS-ABCE` | 86 PE NWB_ABC, 0.9 ns | Started, final results pending |
| Caddy03 / `~/EE271-FINAL` | 86 PE integrated NWB_ABCE, 0.8 ns | Official equivalence passed; DC-Expert license queue at last check |

For historical experiments, `batch_cs.sh` creates separate snapshots from its archived Tcl and controller inputs; it is not the main build. To prepare an 86-PE ABC snapshot without invoking DC:

```tcsh
env PREPARE_ONLY=1 VARIANTS=nwb:ABC PE_COUNT=86 CLK_PERIOD=0.9 TARGET_AREA=1000000 bash unoptimized_verilog/variants_cs/batch_cs.sh
```

The experimental driver now creates a work-library directory in each snapshot before invoking DC. A missing work-library directory caused an earlier NWB batch failure; that run did not establish an RTL or timing failure.

The Caddy08 ABC run is a fallback, but it must be reproduced from its own exact source and independently validated if selected. Do not combine its reports with ABCE RTL. Iron05's configuration was not confirmed in the discussion, so its intermediate compile output is not attributed to either candidate.

## 6. Final verification and submission checklist

After synthesis, capture the exact Git commit and `unoptimized_verilog/synth/run_config.txt`. Inspect the native slack and QoR violation counts together; a successful compile or completion marker does not establish timing closure. From the repository root:

```tcsh
set synth = unoptimized_verilog/synth
make results
cat "$synth/reports/precise_slack" "$synth/reports/qor_report"
cat "$synth/reports/control_registers" "$synth/reports/constraint_violators"
grep -E 'Net Switching Power|Cell Leakage Power' "$synth/reports/power_report"
cat "$synth/reports/area_report" "$synth/reports/area_report_hier"
ls -lh "$synth/netlist"/top.mapped.*
```

`timing_report_maxsm` and `timing_report_minsm` contain the worst setup and hold paths; `timing_top20` and `timing_hold` contain the multi-path reports. The flow also requests detailed timing, per-rule electrical reports, and mapped `top.mapped.v`, `top.mapped.ddc` and `top.mapped.sdc`. For area/power comparisons and FoM, use reports and workload cycles that match the candidate configuration.

- [ ] Save the three official workload logs with successful comparisons and actual cycle counts.
- [ ] Final 86-PE compile completes; mapped area is within the area limit and full functionality is retained.
- [ ] Precise setup and hold slack are nonnegative; zero setup/hold violations; inspect electrical rules separately.
- [ ] Verify 86 mapped PEs, 86 decoded banks with 11 sequential cells each, 11 cluster banks, 11 shared units and the protected output array. Inspect the mapped netlist/hierarchy if mapped names obscure any of those report checks.
- [ ] Extract high-effort switching + leakage, not total power; recompute FoM using actual cycles, period, area and power.
- [ ] Select the best verified candidate and package its exact sources and evidence. The root `make generate_submission` target creates `assignment2.zip` from `unoptimized_verilog/logical/` and `unoptimized_verilog/synth/compile.log` only. Save the synthesis settings, reports, mapped outputs and equivalence evidence separately as needed. Label any extrapolated FoM as a projection.

### Handoff notes

The integrated RTL initially hit a duplicate `cs_e_control_t` typedef error in the staff VCS `-y` flow. Commit `d948b1f` guards only the compilation-unit typedef, leaving module declarations and the datapath unchanged. The handoff records a successful VCS build and all three comparisons after the fix. Earlier variant batches could also misclassify a successful compile: the sourced Tcl reused the outer job-name variable while reporting control banks, corrupting the batch end marker. The experimental `batch_driver.tcl` now scopes the job ID separately. The main flow uses its own completion marker and checks for required artifacts; timing and electrical status still come from the reports.

The historical results and last recorded job statuses are from the November 30 handoff. The commands and RTL identifiers above describe the integrated `nr-dev-v2` checkout; use the saved artifacts from the chosen run to establish the final submission result.
