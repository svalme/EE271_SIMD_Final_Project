# Decisions of the carry-save line (and the integration with the partner's branch)

Why the design looks the way it does, in order. Numbers in parentheses such as `(21)` refer to evidence notes kept with the report materials (one note per measured result); the measured values themselves are in `RESULTS.md` and `unoptimized_verilog/synth_full/RUNS.md`.

## Summary
Decisions that led here: the model said PE area and clock period were the levers that mattered (FoM goes about as period^1.3 x area x flops), the MAC is 75% of a PE and the rare operations 23%, so sharing the rare operations (clusters of 8) came first; a generated shared multiplier lost to the tool's Booth multipliers (+20% area), clock gating gave nothing, 128 PEs exceeds the area limit; the accumulate adder limited the clock at 1.4 ns, so the accumulator became carry-save (single PE: -7% area, meets 1.0 ns); the first full-design runs showed the limit moved to the instruction decode and fanout (mode, then opcode), hence v2 (one-hot mode, one-hot slot select) and v3 (also registered one-hot operation). Details and evidence: `simd-part3-docs/decision-log.md` and `simd-part3-docs/evidence/` (kept outside this repo).

The table rows below record each design decision with why it was made and its status; the sections after it are dated updates (newest last).
Current direction: shared rare-operation unit + carry-save accumulators with registered, cluster-local control signals (v6), bottom-up synthesis, 86 PEs, period about 1.1 ns (best valid FoM 145.6); next change: the partial carry-save accumulator (v8).

## Design decisions
| # | Decision | Why (evidence) | Status |
|---|---|---|---|
| 1 | Share OUT and RND across clusters of K = 8 PEs (one unit per cluster, one PE per cycle); PASS, CLR, MAC stay in the PE | rare operations are 23% of a PE (18); sharing cut area 11% at 16 PEs (21) | built, verified at 16/86/128 PEs (20, 11) |
| 2 | Do it without changing any existing module's ports: a sequencer inside `top.sv` sits between the instruction memory and the controller | team request; PDFs have no restriction; staff later confirmed changes are allowed (31) | built; `variants_shared/top.sv` |
| 3 | Accept the extra cycles (about +10 per OUT group) | +1.65% cycles; staff: allowed if tests pass (31) | accepted |
| 4 | Reject 128 PEs for the current PE: 1,217,310 um2 (over the limit); area and power per PE grow with N (measured at 86 PEs: 716,141 um2, 340.6 mW, FoM 216.7, slack -0.0003) | (23, 36); the staff hint also says not to fill the area (28, 31) | rejected; target 64 to 86 PEs |
| 5 | Reject the shared masked 32x32 multiplier array | single PE: +20% area, misses 1.4 ns by 0.6 ns; the tool's Booth multipliers are better (25) | rejected; `gen_mac.py` kept as a record |
| 6 | `-area_high_effort_script` does nothing in this tool version; use `optimize_netlist -area` instead | OPT-1341 warning (22); -1.2% area at no timing cost (24) | optional flag `EFFORT=area`; apply to the final run if it holds |
| 7 | Tiny negative slack at 1.4 ns: options are `INCR=1` (extra incremental compile), a slightly looser period, or a guard band (not confirmed as allowed); reported runs must meet timing | (21, 23, 26) | `INCR` added, untested |
| 8 | Adopt bottom-up synthesis as a flow option (compile the cluster alone, `set_dont_touch`, compile the top; one script from RTL, no saved DDC) | staff: allowed, submit scripts and logs (27, 31); first run invalid (wrong top, 29); valid 16-PE run: slack met, +1.9% area, half the run time (30) | built (`BOTTOM_UP=1`); needs 86-PE results |
| 9 | Build the carry-save accumulator (sum and carry registers, no carry-propagate add in the PE loop) | single PE: area -6.6%, meets 1.0 and 0.8 ns, operand paths not limiting (32) | built (`top_cs.sv`), verified in VCS at 16/86 PEs (33) |
| 10 | Mode changes between accumulations: the sequencer tracks the mode of the carry-save state and a dirty flag; a MAC in another mode after a dirty state is preceded by a resolve (an RND with shift 0); OUT/RND resolve with the old mode first | correctness for any program (the original reinterprets register bits) | checked on 400,000 random instructions (`cs_protocol_check.py`) and by system tests t5, t6 (33) |
| 11 | Carry-save at 1.0 ns, 16 PEs: slack -0.11, area +2%, power +25%, gain about 30 to 40% in FoM (model); estimate about 127 to 144 at 86 PEs | (34) | measured at 16 PEs |
| 12 | Fix the two critical paths of the carry-save design: controller registers a one-hot mode (`pe_mode_oh`, new output of `controller.sv`); sequencer registers a one-hot slot select (`ser_sel`) | paths: mode decode to product mux (top), slot decode + mux + resolve adder (cluster) (35) | written (v2); verified in VCS at 16 PEs (6/6 system tests, 3/3 equivalence; the first v2 test ran v1, see 35); not yet synthesized |
| 12b | v3: the controller registers the one-hot mode and operation decode from the next-state value of `pe_inst` (no output mux; PE inputs `pe_inst_mac/clr/pass`) | v2 top path: output mux 0.14 ns + fanout + select logic (37) | written, not tested |
| 13 | Central instruction decode is not an area lever (under 1% of a PE) but the registered one-hot mode is a timing fix | (35) | part of 12 |

## Decisions about work and process
| # | Decision | Why | Status |
|---|---|---|---|
| 14 | Drop: 128-PE runs, the single-PE 1.5/1.6 ns sweep, `check_untimed.tcl` (kept, optional), (the flat 86-PE run finished: FoM 216.7, evidence 36) | the final design is carry-save; operand paths were not limiting (32) | the team's call on the flat run |
| 15 | Check the installed design before every launch and in the log after: `ser_sequencer` above 0 and `mac_core` equal to 0 in `logical/top.sv`; `pe_lite_cs` above 0 only for the carry-save design | a run synthesized the wrong design (29) | rule in `run-rules.md` |
| 16 | On caddy (tcsh) use `foreach ... end`, not bash loops | `for` failed in tcsh | noted |
| 17 | Keep our own RND/PASS/mode-change system tests in the submission | staff: "all functionality implemented and covered"; equivalence programs only run OUT (31) | in `sys_tests/` |
| 18 | The submission needs all scripts, source and `.log` files and must be reproducible | staff (27) | checklist in `staff-updates.md` item 7 |
| 19 | README rewritten for GitHub (layout, how to run, what we tried, results); `.gitignore` excludes the conda environment and caches | team will push | done; update the README after v2 results |
| 20 | Questions sent to Ed; answers recorded (area limit assumed unchanged at 1,000,000 um2) | (31) | done |

## Pending decisions
- Whether v2 closes 1.0 ns (else: split the cluster stage, or settle at about 1.1 ns).
- Final PE count (64 to 86) and period; run bottom-up at that configuration; `EFFORT=area` yes or no.
- Whether to put the final design files into `logical/` for the submission.
- Whether the flat 86-PE run is stopped.

## Source commit (Mon Nov 30)
Commit `7e08c47c4475daaebc4b7959e056c82fe729136d` on `main` (pushed): carry-save v2 and v3 sources, v2 archive (`variants_shared/archive/`), run manifests, bottom-up flow, README.
Run `full_cs3_bu_86_1p1` used the v2 files; their sha256 equal the archived files (manifest in `run-manifests/`). The v3 files in this commit are untested.

## Overnight batch (Mon Nov 30)
Runs launched by `synth_full/overnight.sh`, all bottom-up, retime off, protected memories, with their own source snapshots: v3 at 16 PEs 1.0 ns (does v3 close 1.0?), v2 at 16 PEs 1.1 ns (a timing-met 16-PE point), v2 at 64 PEs 1.1 ns (64 against 86), v3 at 86 PEs 1.0 and 1.1 ns (only useful if v3 closes).
The v2 86-PE run at 1.1 ns (`full_cs3_bu_86_1p1`) was already running. Final design choice waits on these results.

## Update (Mon Nov 30, later)
v3 closes 1.0 ns at 16 PEs: `full_cs4_bu_1p0` top slack MET 0.0001, area 136,993 um2, 78.71 mW, FoM 207.1 (first valid carry-save full-design result, evidence 41). The 86-PE v3 runs (1.1 ns queued; 1.0 ns to launch) decide the final design; fallback is v2 at 1.25 ns.

## v4 prepared, not tested (Mon Nov 30)
`variants_shared/archive/top_cs_v4.sv` + `controller_v4.sv`: the controller exports the next-state one-hot decode and each cluster registers its own copy (6 flops per cluster), so the controller's registers no longer drive all clusters through a buffer tree. Written while the 86-PE v3 runs wait for licenses; to be used only if their top-level critical path is the controller-to-cluster fanout. Needs the usual tests first (systest 16/86, equivalence 16/86).

## v5 prepared, not tested (Mon Nov 30)
`archive/top_cs_v5.sv` + `controller_v5.sv`: v4 plus cluster-local registered copies of the slot select, the unit's instruction fields and cs_mode, aimed at the two critical paths of the 16-PE v3 run (evidence 42). Tests needed before any use: systest 16/86 and equivalence 16/86. v3 equivalence at 86 PEs passed.

## v3 at 86 PEs (Mon Nov 30)
`full_cs4_bu_86_1p1`: slack -0.0425, FoM 145.4; `full_cs4_bu_86_1p0`: slack -0.0794, FoM 128.2; neither valid (evidence 43). Both fail on the slot-select fanout into the cluster's resolve stage, the path v5 changes. Next: test v5 in VCS, then synthesize v5 at 86 PEs (1.1 and 1.0 ns); insurance: v3 at 86 PEs at 1.2 ns (estimated FoM about 163).

## v5 verified and launched (Mon Nov 30)
v5 passes the system tests and the equivalence tests at 16 and 86 PEs (evidence 44). `full_cs5_bu_86_1p1` launched with source snapshots (the snapshot Makefile is now installed on caddy). Also running: `full_cs4_bu_86_1p2` (v3, 1.2 ns, the valid fallback).

## v3 at 1.2 ns (Mon Nov 30, morning)
`full_cs4_bu_86_1p2`: slack -0.0196, FoM 163.6, not valid (evidence 45): the fallback I planned does not close. The remaining path is the unit's stage A fed by `ser_inst`/`resolving` (the other half of what v5 changes). Valid fallbacks: v3 at about 1.3 ns (estimated FoM about 181) or v5. `synth_full/collect_run.sh <run>` now collects a finished run's results, checks, FoM and critical path in one block.

## v5 result and v6 (Mon Nov 30)
`full_cs5_bu_86_1p1`: slack -0.0115 (not met), area 719,561 um2, 386.2 mW, FoM 143.8 (evidence 46). The two paths v5 targeted are gone; the next critical path is the combinational `pe_inst_valid` (controller decode of the buffer opcode, fanned out to every PE). v6 (`archive/top_cs_v6.sv`, `controller_v6.sv`) registers it per cluster; prepared, not tested. Runs without a license wait take about 40 minutes at 86 PEs, so valid fallbacks: v5 at 1.15 and 1.2 ns.

v6 passes the system and equivalence tests at 16 and 86 PEs (evidence 47); to be launched at 86 PEs, 1.1 ns (`full_cs6_bu_86_1p1`), alongside v5 at 1.15 ns (`full_cs5_bu_86_1p15`) as the valid candidate.

## Plan after the first valid results (Mon Nov 30)
Plan: (1) secure a valid result (v5 at 1.15 ns, v6 at 1.1 ns); (2) with the extra days, try to lower the period further (estimated FoM at 86 PEs: about 128 at 1.0 ns, 114 at 0.9 ns, 105 at 0.85 ns, 98 at 0.8 ns, from the 1.0 ns runs, power scaled 1/period; a model, not a measurement): the carry-save PE met 0.8 ns alone, so the shared unit's two stages and the remaining control paths would need re-pipelining (+flops per cluster, +2 cycles per OUT).

## Partial carry-save accumulator (v8), Mon Nov 30
Moving to new hardware instead of period sweeps (the team's call): carry registers only at bits 16/32/48 (3 instead of 64 per PE), -38% flops per PE; protocol check passes; single-PE test `synth_pe/launch_pcs.sh` first, then VCS and full runs. Design note: `partial-carry-save-design.md`.

## First valid carry-save results (Mon Nov 30, noon)
`full_cs6_bu_86_1p1` (v6, 1.1 ns): slack MET, area 727,363 um2, 386.9 mW, FoM **145.6**; `full_cs5_bu_86_1p15` (v5, 1.15 ns): MET, FoM 152.3 (evidence 48). Best valid result so far: 145.6. The next change is the partial carry-save accumulator (v8); its single-PE measurement comes first. The repository now has `synth_full/README.md` (how to run and read runs) and `synth_full/RUNS.md` (index of the kept runs); build artifacts of the runs are ignored by git.

## Source commit for the downloaded runs (Mon Nov 30)
Commit `500a15cefe7c414ddc3b2c7fada117ddeecba057` on `main`: the run folders (results, logs, reports, sources, manifests; build artifacts ignored), the run README and index, designs v4 to v8 in `variants_shared/archive/`, and the scripts (`collect_run.sh`, `run_all_tests.sh`).
Runs launched with the snapshot Makefile have their exact sources in `runs/<name>/src/`; the earlier runs are identified by the sha256 lines in their manifests.

## Partial carry-save: negative result; merge of the partner's branch (Mon Nov 30)
v8 (partial carry-save, 16-bit segments): the single PE meets 1.0 and 0.9 ns with 99 flops, but its area is +2.2% and its counted power +14.2% against the carry-save PE, so it was dropped.
The partner's branch `nr-dev-v2` was merged into `main` (commit `908c934`; our version before the merge is `81c416447f7392f7d7cef5007284c2b6e9f80ff6`, tag `pre-merge-nr-dev-v2`). The partner's variants and tooling (`variants_cs/`) and their `equivalence_testing/Makefile` (a superset of ours) came in; `logical/*`, `synth/*`, the root Makefile and the `synth_pe` flow stay as in `main`, with the partner's versions saved under `variants_cs/nr_main/`. The branch has no synthesis results, so its design is not adopted in `logical/` until it is measured.

## Adopting the partner's design (Mon Nov 30)
The partner reported a FoM of 105 for the `NWB_ABCE` design (against our best valid 145.6), so it was adopted: `logical/` now holds their top, controller and PE, and `synth/` and the root `Makefile` hold the flow that goes with it (the flow errors out unless the matching top is installed). The files are the same as saved under `variants_cs/nr_main/`. Recovery points: tag `pre-adopt-nr-design` (our state with the merge, commit `0ce3134`) and tag `pre-merge-nr-dev-v2` (our state before the merge, `81c4164`).
Still to do: record their run's period, area, power and slack (and keep its `compile.log` and reports for the submission); run the equivalence and system tests on the adopted design with VCS (`bash equivalence_testing/run_all_tests.sh 16 86 128`; expected cycles 16,665 / 8,486 / 4,390, 3,132 / 1,609 / 841 and 2,091 / 1,080 / 568); the report has to describe the adopted design and credit the partner's additions (NWB and options A, B, C, E) separately from ours.

## Correction to the adoption (Mon Nov 30, evening)
The adoption above was made on the statement that the partner's FoM was 105. The partner's reports (`results/FoM-106/`) are for the 86-PE `NWB_ABC` variant at 0.9 ns (run `nwb_ABC_0.9ns_86pe` in the partner's batch `cs_batch_20261130_182030_NrNHb2`): area 699,199 um2, power 443.19 + 14.32 = 457.5 mW, cycle sum 5,582, FoM about 104 by our calculation (their label 106); setup slack -1.67e-5 ns (not strictly met; their own checklist requires non-negative slack), 4 violating paths in the QoR report, 22 nets with design-rule violations. It is not the `NWB_ABCE` design installed in `logical/`, whose 86-PE run (0.8 ns) was pending, so the adopted design has no 86-PE measurement yet.
Decision: keep `NWB_ABCE` in `logical/` for now and keep the recovery points: tag `pre-adopt-nr-design` (`0ce3134`), tag `pre-merge-nr-dev-v2` (`81c4164`), and branch `fallback-v6` / tag `fallback-v6-valid-145.6` (`04d7833`: our carry-save v6 installed in `logical/`, the design of our best valid result, FoM 145.6). If the partner's design cannot show a timing-met result, revert to the fallback.
