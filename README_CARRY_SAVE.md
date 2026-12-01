# Carry-save line of work (designs v2 to v6) and its flow

This is our part of the Part 3 work: the shared rare-operation unit, the carry-save accumulator, registered cluster-local control signals, and the bottom-up synthesis flow, with every design version archived and every run kept.
The partner's line (NWB and options A, B, C, E) is described in `README_NWB_ABCE.md`; the project overview is in `README.md`. This line's results are in `RESULTS_CARRY_SAVE.md` and its decisions in `DECISIONS_CARRY_SAVE.md`.

**Best valid (timing-met) result of this line: FoM 145.6**, carry-save v6, 86 PEs, 1.1 ns, bottom-up (`full_cs6_bu_86_1p1`; area 727,363 um2, 386.9 mW, cycle sum 5,588). Branch `fallback-v6` (tag `fallback-v6-valid-145.6`, commit `04d7833`) has v6 installed in `unoptimized_verilog/logical/`; on `main`, `logical/` holds the partner's design.

## Designs (all in `unoptimized_verilog/variants_shared/`)
| Where | What |
|---|---|
| `top.sv` | shared rare-operation unit: one unit per cluster of 8 PEs performs OUT (clamp) and RND, one PE per cycle; a sequencer in `top.sv` between the instruction memory and the controller serializes those instructions (about +10 cycles per row group); PASS, CLR and MAC stay in each PE (`pe_lite`) |
| `archive/top_cs_v2.sv`, `controller_v2.sv` | + carry-save accumulators: each PE keeps a sum and a carry vector (a MAC is one 3:2 compression, no carry-propagate add in the loop); the shared unit resolves sum + carry with the lane structure of the mode the state was built in; the sequencer tracks that mode and inserts a resolve before a MAC in a different mode; one-hot mode and slot select registered |
| `archive/*_v3.sv` | + registered one-hot operation decode (the PE does no decoding) |
| `archive/*_v4.sv`, `*_v5.sv`, `*_v6.sv` | + per-cluster registered copies of the decode, then of the slot select, the unit's instruction fields and `cs_mode`, then of `pe_inst_valid` (v6 = best valid result) |
| `archive/*_v8.sv`, `pcs_protocol_check.py` | partial carry-save accumulator (carries only at bits 16/32/48): dropped, +14% power in the single-PE test |
| `gen_mac.py`, `mac_core.sv`, `top_smac.sv` | shared masked multiplier array: correct but +20% area and slower: rejected |
| `build_cs.py`, `cs_protocol_check.py` | generator of the carry-save RTL from `top.sv`, and an instruction-level model that checks the carry-save protocol (400,000 random instructions, no Verilog tools needed) |

Versions and hashes: `variants_shared/archive/README.txt` and `SHA256SUMS`. v2 to v6 are verified in VCS at 16 and 86 PEs (system tests and equivalence tests, same expected cycle counts for v3 to v6).

## Our flow and tools
| Path | Contents |
|---|---|
| `unoptimized_verilog/synth_full/` | full-design Design Compiler flow: `make launch` (source snapshots, manifests, bottom-up option), `collect_run.sh`, `fom.py`, `overnight.sh`; `README.md` explains every option and how to read a run; `RUNS.md` lists every run of ours |
| `unoptimized_verilog/synth_pe/` | single-PE flow (`make launch`, `TIME_OPERANDS`), `variants/` of PE experiments, `launch_cs.sh`, `launch_pcs.sh` |
| `unoptimized_verilog/validation/` | unit testbenches: controller, buffer, PE (`tb_pe_unit*.sv`), shared MAC (`tb_mac_core.sv`) |
| `equivalence_testing/` | `run_all_tests.sh` (system + equivalence tests for each PE count, one summary), `systest.sh` and `sys_tests/*.asm` (RND, PASS, OUT, mixed and mode-change programs against the staff simulator) |

## Using a design of this line
```
cp unoptimized_verilog/variants_shared/archive/top_cs_v6.sv        unoptimized_verilog/logical/top.sv
cp unoptimized_verilog/variants_shared/archive/controller_v6.sv    unoptimized_verilog/logical/controller.sv
cd equivalence_testing && bash run_all_tests.sh 16 86       # expected cycles 16,680 / 8,501 / 4,405 and 3,134 / 1,611 / 843
cd ../unoptimized_verilog/synth_full
make launch RUN_NAME=<name> RETIME=0 PROTECT_MEM=1 BOTTOM_UP=1 CLK_PERIOD=1.1 PE_COUNT=86 \
     TOP_FILE=../variants_shared/archive/top_cs_v6.sv CTRL_FILE=../variants_shared/archive/controller_v6.sv
python3 fom.py runs/<name>            # or: bash collect_run.sh <name>;  python3 fom.py --all
```
(`make launch` reads its own snapshot of the sources, so the copy into `logical/` is only needed for the simulation tests.) Details: `unoptimized_verilog/synth_full/README.md`.
