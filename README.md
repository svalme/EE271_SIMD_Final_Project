# EE271 SIMD accelerator: Part 3 (two lines of work in one repository)

SystemVerilog SIMD accelerator (controller, buffer, processing elements) from Part 2, and the Part 3 work to minimize
`FoM = (T_int8 + T_int16 + T_int32)^2.3 x Area x Power x 1e-15` (T = cycles x clock period; power = switching + leakage; area < 1,000,000 um2; timing met at the reported period).

## Where things stand (Nov 30 2026, evening)
Two lines of work grew from the same starting point (the Part 2 design) and the same ideas (a shared rare-operation unit per cluster of PEs, carry-save accumulators, registered control signals):

| | Carry-save line (v2 to v6) | NWB_ABCE line |
|---|---|---|
| Written up in | `README_CARRY_SAVE.md`, `RESULTS_CARRY_SAVE.md`, `DECISIONS_CARRY_SAVE.md` | `README_NWB_ABCE.md` |
| What it adds | registered cluster-local control, bottom-up synthesis flow, per-version archive and run index | NWB (rounding increments written into the carry vector, no write-back adder in the shared unit), options A, B, C, E, a bubble-free controller, a validation bench |
| Best measured result | **FoM 145.6, timing met**: 86 PEs, 1.1 ns, area 727,363 um2, 386.9 mW (`full_cs6_bu_86_1p1`) | 86 PEs, `NWB_ABC`, 0.9 ns: area 699,199 um2, 457.5 mW, FoM about 104 (their label 106), setup slack -1.7e-5 ns (not strictly met); reports in `results/FoM-106/`. 16 PEs, `NWB_ABCE`, 0.8 ns: timing met, FoM 143.97 (their README) |
| Still open | partial carry-save was dropped; nothing pending | the 86-PE `NWB_ABCE` run (0.8 ns) |

`unoptimized_verilog/logical/` holds the **partner's `NWB_ABCE`** design (their intended final design, 86 PEs at 0.8 ns); its 86-PE synthesis result was pending at the last check. Our valid fallback (carry-save v6, FoM 145.6) is installed in `logical/` on branch `fallback-v6`.

## Documents
| File | Contents |
|---|---|
| `README.md` | this overview: where things stand, layout, recovery points, how to run the tests |
| `README_CARRY_SAVE.md` | carry-save line: designs v2 to v6, our flow and tools, how to use them |
| `RESULTS_CARRY_SAVE.md` | carry-save line: what we tried, measured results, the FoM progression, open items |
| `DECISIONS_CARRY_SAVE.md` | carry-save line: the decisions in order, plus the merge and adoption of the partner's branch |
| `README_NWB_ABCE.md` | the partner's README: the NWB_ABCE design, how to run its flow (root `Makefile`, `unoptimized_verilog/synth/`), their history, results and submission checklist |
| `unoptimized_verilog/variants_cs/CADDY_RUNBOOK.txt` | the partner's batch and validation runbook |
| `unoptimized_verilog/synth_full/README.md`, `RUNS.md` | how to launch and read our synthesis runs; every run of ours with its FoM |

## Repository layout
| Path | Contents |
|---|---|
| `simulator/` | staff Python simulator and tools (`ivd-sim`, `ivd-as`, `ivd-cc`, `ivd-mg`, `ivd-gv`) |
| `unoptimized_verilog/logical/` | the design under test: currently the partner's `NWB_ABCE` (`top.sv`, `controller.sv`, `processing_element.sv`, `buffer.sv`, `instruction_memory.sv`, `array.sv`) |
| `unoptimized_verilog/variants_shared/` | carry-save line: shared-unit top, `archive/` of versions v2 to v8 with hashes, generators and protocol checks |
| `unoptimized_verilog/variants_cs/` | NWB_ABCE line: PCS/NWB variants, options A/B/C/E, generator and install scripts, validation bench, batch scripts, runbook; `nr_main/` keeps the partner's versions of files that live elsewhere |
| `unoptimized_verilog/synth/` + root `Makefile` | the NWB_ABCE synthesis flow (`make synthesize`, `make equivalence`) |
| `unoptimized_verilog/synth_full/`, `synth_pe/` | carry-save line: full-design and single-PE synthesis flows, run folders (`runs/`), scripts |
| `unoptimized_verilog/validation/` | unit testbenches (controller, buffer, PE, shared MAC) |
| `equivalence_testing/` | staff equivalence tests (`make int8_test PE_COUNT=86`, ...), `run_all_tests.sh`, `systest.sh`, `sys_tests/*.asm` (RND, PASS, OUT, mixed, mode changes) |
| `results/FoM-106/` | the partner's synthesis reports for the 86-PE `NWB_ABC` run at 0.9 ns |

## Recovery points (local git tags and a branch; push them if you want them on GitHub)
| Name | Commit | State |
|---|---|---|
| `pre-merge-nr-dev-v2` | `81c4164` | before the partner's branch was merged |
| `pre-adopt-nr-design` | `0ce3134` | merged tooling, our `logical/` |
| `pre-merge-2-commits` | `e58585e` | before the partner's last two commits |
| `fallback-v6-valid-145.6` (branch `fallback-v6`) | `04d7833` | our carry-save v6 installed in `logical/` (valid FoM 145.6) |

## Run the tests (either design)
From `equivalence_testing/` after installing a design in `unoptimized_verilog/logical/`: `bash run_all_tests.sh 16 86` runs the system tests and the three equivalence tests for each PE count and prints one summary with the cycle counts (it recognizes the design). `make int8_test PE_COUNT=86` runs one equivalence test; `bash systest.sh <PE count>` only the system tests.
Expected cycle counts (int8 / int16 / int32): carry-save v3 to v6: 16 PEs 16,680 / 8,501 / 4,405, 86 PEs 3,134 / 1,611 / 843; NWB_ABCE: 16 PEs 16,665 / 8,486 / 4,390, 86 PEs 3,132 / 1,609 / 841.
Synthesis: see `README_CARRY_SAVE.md` (our flow) or `README_NWB_ABCE.md` (theirs).
