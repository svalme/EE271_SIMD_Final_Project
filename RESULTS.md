# Results: what we tried and what happened

Numbers are from Design Compiler runs with the supplied library at 16 PEs unless stated. Baseline (stock flow, retiming on, 2.0 ns): 198,973 um2, 98.5 mW, 5,313 flops.

| Idea | Result | Files |
|---|---|---|
| Retiming off, memory placeholders protected | -15% area, -9% power (switching + leakage; -19% with the original total power) vs stock at 2.0 ns, FoM 728 -> 563; without protection synthesis deletes the PEs (invalid runs) | `synth_full/dc_synth_full.tcl` (`PROTECT_MEM`) |
| Shorter clock (2.0 -> 1.4 ns) | adopted; 1.3 and 1.2 ns runs did not finish | `synth_full/` |
| Two-step RND (arithmetic shift, then lane-masked increment) instead of the one-step comparator form | -14% area in the full design, meets 1.4 ns; needs a stall cycle | `synth_pe/variants/pe_rnd2.sv`, `controller_rnd2.sv` |
| Shared rare-operation unit per cluster of 8 PEs (OUT, RND) | -11% area, -3.5% power, +3.4% flops, +1.65% cycles at 16 PEs (133,286 um2, 62.2 mW vs 149,691 um2, 64.5 mW); verified at 16/86/128 PEs | `variants_shared/top.sv`, `equivalence_testing/sys_tests/` |
| 86 PEs with the shared design (flat compile, 1.4 ns) | 716,141 um2, 340.6 mW, slack -0.0003, cycle sum 5,553: **FoM 216.7** (first measured full-design FoM at 86 PEs; about 219 at 1.41 ns); per-PE area 8.3k, power 3.95 mW | run `full_shared_nr_86_1p4` |
| 128 PEs with the shared design | 1,217,310 um2: over the area limit; area and power per PE grow with the PE count (about 8.1k to 9.5k um2) | run `full_shared_nr_128_1p4` |
| Shared masked 32x32 multiplier array for INT8/16/32 (generated Dadda tree, lane carry kill) | correct (900,000-vector unit test) but +20% area and misses 1.4 ns by 0.6 ns in a single PE: the tool's own Booth multipliers are better. Rejected | `variants_shared/gen_mac.py`, `mac_core.sv`, `top_smac.sv`, `synth_pe/variants/pe_lite_*.sv`, `tb_mac_core.sv` |
| Naive multiplier reuse (4 shared 17x17) | -7% area, clock 1.6 -> about 2.4 ns. Rejected | `synth_pe/variants/pe_reuse.sv` |
| Input-register pipelining / retiming at tight clocks | area +50% (pipelining), 358,000 um2 and timing not met (retiming). Rejected | `synth_pe/variants/pe_pipe3_nornd.sv` |
| Clock gating (`-gate_clock`) | power +2.6%, area -1.7%: no FoM gain under switching + leakage power | `GATE_CLOCK=1` |
| `optimize_netlist -area` after the compile | -1.2% area, same slack (`-area_high_effort_script` is ignored by this tool version) | `EFFORT=area` |
| Area breakdown | MAC is 75% of a PE; PASS + RND + OUT clamp about 23% | `synth_pe/variants/pe_min_outtrunc.sv`, `pe_rnd2_no*.sv` |
| Bottom-up synthesis (compile the 8-PE cluster alone, freeze it, compile the top) | at 16 PEs, 1.4 ns: slack met, area 135,874 um2 (+1.9% vs flat), same power (62.3 mW), half the run time (0.5 h vs 1.0 h); cluster 67,026 um2 (8,378 per PE). Needs 86 and 128 PE runs to see whether area per PE stays flat | `BOTTOM_UP=1` |
| Carry-save accumulator PE (sum and carry registers, no carry-propagate add in the loop), single PE | meets 1.0 ns (slack 0.025) and 0.8 ns (slack 0.0025) with 7,530 / 7,619 um2 vs 8,066 um2 for the current PE at 1.4 ns; flops 96 -> 159; timing the operand paths changes nothing. Model estimate for the full design at 86 PEs: FoM about 108 at 1.0 ns, 81 at 0.8 ns (not measured; the resolve adder, mode-change logic and unit/controller timing at 1.0 ns are not included) | `synth_pe/variants/pe_lite_cs.sv`, `synth_pe/launch_cs.sh`, `variants_shared/top_cs.sv`, `build_cs.py`, `cs_protocol_check.py`, `sys_tests/t5*`, `t6*` |
| **Partner's NWB design with options A, B, C, E (adopted)**: NWB (rounding increments written into the carry vector: no write-back adder in the shared unit), A (registered serialized addresses), B (per-cluster control registers), C (registered selected sum/carry before the resolve), E (per-PE predecoded controls); bubble-free controller | **Not yet measured at 86 PEs** (at 16 PEs, 0.8 ns: timing met, +0.0000855 ns, FoM 143.97, per the partner's README). The partner's best 86-PE measurement is the `NWB_ABC` variant at 0.9 ns: area 699,199 um2, 457.5 mW, cycle sum 5,582, FoM about 104 (their label: 106), setup slack -1.7e-5 ns (not strictly met), 22 design-rule violations; reports on branch `nr-dev-v2` (`results/FoM-106`). Cycle sums from simulation (ABCE): 16 PEs 29,541, 86 PEs 5,582 (3,132 / 1,609 / 841), 128 PEs 3,739 | `unoptimized_verilog/logical/`, `variants_cs/` (variants, validation, runbook), `synth/` (their flow) |
| Partial carry-save accumulator (v8): carry registers only at bits 16/32/48 (3 instead of 64 per PE) | single PE: 99 flops (-38%), timing met at 1.0 and 0.9 ns, but area +2.2% and power +14.2% against the carry-save PE (7,697 um2, 5.42 mW against 7,530 um2, 4.75 mW): the four 16-bit adders cost more than the removed carry flops. Dropped | `synth_pe/variants/pe_lite_pcs.sv`, `synth_pe/launch_pcs.sh`, `variants_shared/pcs_protocol_check.py`, `archive/top_cs_v8.sv` |
| Analyzed, not built | central instruction decode (under 1% of a PE), skewed OUT overlap (about 4% at most) | |
| Carry-save, full design, 16 PEs, bottom-up, 1.0 ns | v1: slack -0.110, v2: slack -0.084 (cluster alone -0.007); area 137,672 um2 (v2), 78.5 mW, flops 3,039; FoM 207.6 (not valid: timing not met) | `full_cs_bu_1p0`, `full_cs3_bu_1p0` |
| Carry-save v2, 86 PEs, bottom-up, 1.1 ns | area 727,692 um2, 384.2 mW, flops 15,458, cycle sum 5,584 (3,134 / 1,609 / 841): **FoM 144.5**, slack -0.0923 (not valid). Critical path: the opcode/value decode inside the PE (arrives 0.29 ns, decode to 1.16 ns) -> v3 | `full_cs3_bu_86_1p1` |
| v3: the controller registers one-hot mode and operation decode (PE does no decode) | passes all tests at 16 PEs (+2 cycles in three runs, unexplained); **16 PEs, 1.0 ns, bottom-up: timing MET (0.0001), area 136,993 um2, 78.7 mW, cycle sum 29,586: FoM 207.1** (v2 missed by 0.084 ns) | `archive/top_cs_v3.sv`, `controller_v3.sv` |

## FoM progression (measured runs; 'valid' means timing met)
| Step | PEs | FoM | Change | Notes |
|---|---|---|---|---|
| Stock baseline (retiming on, 2.0 ns) | 16 | 728 | | valid |
| Retiming off + protected memories + two-step RND, 1.4 ns | 16 | 385 | -47% | valid |
| + shared rare-operation unit | 16 | 343 | -11% | slack miss under 0.00005 ns |
| + 86 PEs (3 row groups) | 86 | 217 | -37% | slack miss 0.0003 ns (about 219 at 1.41 ns) |
| + carry-save accumulator, 1.1 ns | 86 | 144.5 | -33% | slack miss 0.092 ns: not valid; an estimated 160 to 170 if it closes at 1.2 to 1.25 ns |
| + v3 decode fix, 16 PEs at 1.0 ns (timing met) | 16 | 207.1 | -40% vs the 16-PE shared-unit design (343) | valid |
| v5 at 86 PEs, 1.1 ns (bottom-up; cluster-local copies of the slot select, unit controls and cs_mode) | 86 | 143.8 | not valid | slack -0.0115 (v3: -0.0425); area 719,561 um2, 386.2 mW; the remaining path is the controller's combinational `pe_inst_valid` (v6 registers it per cluster) |
| v3 at 86 PEs, 1.2 ns (bottom-up) | 86 | 163.6 | not valid | slack -0.0196; the path is the shared unit's stage A fed by the instruction fields (the other half of what v5 changes) |
| v6 at 86 PEs, 1.1 ns (bottom-up; + cluster-local registered `pe_inst_valid`) | 86 | **145.6** | **valid** (slack MET) | the first timing-met carry-save result; v5 at 1.15 ns: 152.3 (valid) |
| v3 at 86 PEs, 1.1 ns / 1.0 ns (bottom-up) | 86 | 145.4 / 128.2 | not valid | slack -0.0425 / -0.0794; both fail on the slot-select fanout into the cluster's resolve stage (v5 targets it); a longer period that closes would give about 154 to 172 (estimate, 1.15 to 1.25 ns) |

Cycles with the shared design (sum of the three tests): 16 PEs 29,512; 86 PEs 5,553 (3,131 / 1,595 / 827); 128 PEs 3,710. Cycles scale with the number of row groups, ceil(256 / PE count).

Staff answers (Ed): extra cycles and changed modules/ports are allowed if the testing infrastructure is untouched, all equivalence tests pass and all functionality is implemented and covered; the bottom-up flow may be used (submit all scripts, source and `.log` files; results must be reproducible).

## Open items
- v3 synthesis at 86 PEs (1.1 and 1.0 ns) and v3 equivalence at 86 PEs; if v3 does not close, the fallback is v2 at 1.25 ns (estimated FoM about 170, 86 PEs). Overnight batch: `synth_full/overnight.sh`.
- A FoM below 100 looks out of reach with these designs (best case about 125 at 1.0 ns for 86 PEs); remaining small ideas: `EFFORT=area` (about -1%), clusters of 16 PEs (about -2 to -3%), replicated controller outputs (timing), skewed OUT overlap (up to -4%).
- Bottom-up and carry-save synthesis at 64 and 86 PEs (the flat shared-design run at 86 PEs is done, FoM 216.7); 128 PEs is over the area limit. Choose the final PE count and clock period (a reported run must meet timing; our flat 1.4 ns runs end with a slack miss under 0.001 ns, the bottom-up run met).
- Final FoM and the per-optimization FoM changes for the report; keep every reported run's `compile.log` and reports.
