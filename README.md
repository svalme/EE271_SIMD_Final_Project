# EE271 SIMD accelerator (Part 2 design, Part 3 optimization)

SystemVerilog SIMD accelerator (controller, buffer, processing elements) from Part 2, and the Part 3 work to minimize
`FoM = (T_int8 + T_int16 + T_int32)^2.3 x Area x Power x 1e-15` (T = cycles x clock period; power = switching + leakage; area < 1,000,000 um2; timing met at the reported period).
Status as of Nov 29 2026: the optimized design is verified correct; the final PE count and period are still being measured (see "Open items").

## Repository layout

| Path | Contents |
|---|---|
| `simulator/` | staff Python simulator and tools (`ivd-sim`, `ivd-as`, `ivd-cc`, `ivd-mg`, `ivd-gv`) |
| `unoptimized_verilog/logical/` | Part 2 design: `controller.sv`, `buffer.sv`, `instruction_memory.sv`, `processing_element.sv`, `top.sv`, `array.sv` |
| `unoptimized_verilog/variants_shared/` | **Part 3 design**: `top.sv` (contains `pe_lite`, `rare_unit`, `pe_cluster`, `ser_sequencer`, `top`); `gen_mac.py` + `mac_core.sv` + `top_smac.sv` (shared-multiplier experiment, rejected) |
| `unoptimized_verilog/synth_pe/` | single-PE synthesis flow (`Makefile`, `dc_synth_pe.tcl`) and `variants/` (PE experiments, see below) |
| `unoptimized_verilog/synth_full/` | full-design synthesis flow (`Makefile`, `dc_synth_full.tcl`, `check_untimed.tcl`, `launch_wave*.sh`) |
| `unoptimized_verilog/synth/` | staff's original synthesis flow and library |
| `unoptimized_verilog/validation/` | unit testbenches: controller, buffer, PE (`tb_pe_unit*.sv`), shared MAC (`tb_mac_core.sv`) |
| `equivalence_testing/` | staff equivalence tests (`make int8_test`, ...; `PE_COUNT=N` added) and our system tests (`systest.sh`, `sys_tests/*.asm`) |

### Using the Part 3 design
The optimized design is `variants_shared/top.sv`. It does not use `logical/processing_element.sv`; to test or synthesize it, copy it over `logical/top.sv`
(`cp unoptimized_verilog/variants_shared/top.sv unoptimized_verilog/logical/top.sv`). Controller, buffer, instruction memory and all existing ports are unchanged.
Design idea: one shared unit per cluster of 8 PEs performs OUT (clamp) and RND, one PE per cycle; a sequencer in `top.sv` sits between the instruction memory and the controller and serializes those instructions
(about +10 cycles per row group), so PASS/CLR/MAC stay in each PE (`pe_lite`) and the rare-operation logic exists once per 8 PEs.

## How to run
- Equivalence tests (from `equivalence_testing/`): `make int8_test`, `make int16_test`, `make int32_test`, add `PE_COUNT=86` (default 16).
- System tests (RND, PASS, OUT, mixed programs against the staff simulator): `bash systest.sh <PE count>`.
- Unit test of the shared-multiplier core: `vcs -sverilog -full64 -timescale=1ns/1ps ../../variants_shared/mac_core.sv tb_mac_core.sv -top tb_mac_core` from `validation/testbenches/`.
- Synthesis (Design Compiler, on the course machines): from `synth_full/`, `make launch RUN_NAME=<unique name> RETIME=0 PROTECT_MEM=1 CLK_PERIOD=1.4 PE_COUNT=16`
  (log in `runs/<name>/compile.log`, summary in `runs/<name>/results.txt`; check that the log has no `SEC-50` license error).
  Options: `EFFORT=area` (`optimize_netlist -area`), `INCR=1` (extra incremental compile), `GATE_CLOCK=1`, `BOTTOM_UP=1` (compile the cluster alone, freeze it with `set_dont_touch`, then compile the top),
  `PROTECT_MEM=1|2` (`dont_touch` on the empty memory placeholders so synthesis does not delete the PEs; 2 = the staff's exact line). Single PE: same options from `synth_pe/` with `PE_FILE=` and `DESIGN_TARGET=`.
- `synth_full/check_untimed.tcl`: reads a finished netlist and reports which paths into the accumulators are timed (written, not yet run).

## What we tried and what happened
Numbers are from Design Compiler runs with the supplied library at 16 PEs unless stated. Baseline (stock flow, retiming on, 2.0 ns): 198,973 um2, 98.5 mW, 5,313 flops.

| Idea | Result | Files |
|---|---|---|
| Retiming off, memory placeholders protected | -15% area, -19% power vs stock at 2.0 ns; without protection synthesis deletes the PEs (invalid runs) | `synth_full/dc_synth_full.tcl` (`PROTECT_MEM`) |
| Shorter clock (2.0 -> 1.4 ns) | adopted; 1.3 and 1.2 ns runs did not finish | `synth_full/` |
| Two-step RND (arithmetic shift, then lane-masked increment) instead of the one-step comparator form | -14% area in the full design, meets 1.4 ns; needs a stall cycle | `synth_pe/variants/pe_rnd2.sv`, `controller_rnd2.sv` |
| Shared rare-operation unit per cluster of 8 PEs (OUT, RND) | -11% area, -3.5% power, +3.4% flops, +1.65% cycles at 16 PEs (133,286 um2, 62.2 mW vs 149,691 um2, 64.5 mW); verified at 16/86/128 PEs | `variants_shared/top.sv`, `equivalence_testing/sys_tests/` |
| 128 PEs with the shared design | 1,217,310 um2: over the area limit; area and power per PE grow with the PE count (about 8.1k to 9.5k um2) | run `full_shared_nr_128_1p4` |
| Shared masked 32x32 multiplier array for INT8/16/32 (generated Dadda tree, lane carry kill) | correct (900,000-vector unit test) but +20% area and misses 1.4 ns by 0.6 ns in a single PE: the tool's own Booth multipliers are better. Rejected | `variants_shared/gen_mac.py`, `mac_core.sv`, `top_smac.sv`, `synth_pe/variants/pe_lite_*.sv`, `tb_mac_core.sv` |
| Naive multiplier reuse (4 shared 17x17) | -7% area, clock 1.6 -> about 2.4 ns. Rejected | `synth_pe/variants/pe_reuse.sv` |
| Input-register pipelining / retiming at tight clocks | area +50% (pipelining), 358,000 um2 and timing not met (retiming). Rejected | `synth_pe/variants/pe_pipe3_nornd.sv` |
| Clock gating (`-gate_clock`) | power +2.6%, area -1.7%: no FoM gain under switching + leakage power | `GATE_CLOCK=1` |
| `optimize_netlist -area` after the compile | -1.2% area, same slack (`-area_high_effort_script` is ignored by this tool version) | `EFFORT=area` |
| Area breakdown | MAC is 75% of a PE; PASS + RND + OUT clamp about 23% | `synth_pe/variants/pe_min_outtrunc.sv`, `pe_rnd2_no*.sv` |
| Bottom-up synthesis | flow added (compile cluster, freeze, compile top); results pending | `BOTTOM_UP=1` |
| Analyzed, not built | carry-save accumulator (pays only below about 1.0 ns), central instruction decode (under 1% of a PE), skewed OUT overlap (about 4% at most) | |

Cycles with the shared design (sum of the three tests): 16 PEs 29,512; 86 PEs 5,553 (3,131 / 1,595 / 827); 128 PEs 3,710. Cycles scale with the number of row groups, ceil(256 / PE count).

## Open items
- Flat and bottom-up synthesis at 86 PEs (the largest PE count that fits the area limit, 3 row groups); choose the final PE count and clock period (reported run must meet timing: our 1.4 ns runs end with a slack miss under 0.001 ns).
- Final FoM and the per-optimization FoM changes for the report; keep every reported run's `compile.log` and reports.
