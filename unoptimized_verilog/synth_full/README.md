# Full-design synthesis flow: how to make a run, check it, and read it

Design Compiler flow for the whole accelerator (`top`: controller, buffer, clusters of PEs). Everything below is run on the course machines (caddy, tcsh), from this folder (`unoptimized_verilog/synth_full/`).
The result of a run is a folder `runs/<name>/`; `RUNS.md` lists the runs kept in this repository with their results.

## 1. Setup (once per terminal, tcsh)
```
cd ~/Documents/EE271/simd-part2-main
tcsh
source load_modules.sh
conda activate ./ee271-conda-env
setenv SNPSLMD_QUEUE true          # wait for a Design Compiler license instead of failing (SEC-50)
cd unoptimized_verilog/synth_full
```
Licenses are shared by the whole class: a run may print `Still waiting for feature 'DC-Expert'` (or `DC-Ultra-Opt`) in its log; that is a queue, not an error, and it can happen in the middle of a run.

## 2. Launch a run
```
make launch RUN_NAME=<unique name> RETIME=0 PROTECT_MEM=1 BOTTOM_UP=1 CLK_PERIOD=1.1 PE_COUNT=86 \
     TOP_FILE=../variants_shared/archive/top_cs_v6.sv CTRL_FILE=../variants_shared/archive/controller_v6.sv
```
`make launch` refuses a name that already exists, copies the sources into `runs/<name>/src/` (the run reads that copy, so later edits to `../logical` cannot change a queued run), writes `runs/<name>/manifest.txt`, and starts the synthesis with `nohup` in the background (`runs/<name>/compile.log`, `runs/<name>/results.txt`).

| Option | Meaning |
|---|---|
| `RUN_NAME` | required, unique |
| `CLK_PERIOD` | clock period in ns |
| `PE_COUNT` | number of PEs (the testbench and compiler use the same number) |
| `RETIME` | 1 = `compile_ultra -retime`; all our best runs use 0 |
| `PROTECT_MEM` | 1 = `set_dont_touch` on every empty memory placeholder, 2 = the staff's exact line on `u_buffer/u_output_mem`; without it synthesis deletes the PEs (a run with area near 1,000 um2 is invalid) |
| `BOTTOM_UP` | 1 = compile each `pe_cluster*` design alone first, freeze it (`set_dont_touch`), then compile the top |
| `TOP_FILE`, `CTRL_FILE` | replace `top.sv` / `controller.sv` in the snapshot (the archived designs are in `../variants_shared/archive/`) |
| `EFFORT=area` | run `optimize_netlist -area` after the compile (about -1% area) |
| `INCR=1` | extra `compile_ultra -incremental` pass |
| `GATE_CLOCK=1` | `compile_ultra -gate_clock` (no gain under switching + leakage power) |
| `TIME_OPERANDS`, `PE_FILE`, `DESIGN_TARGET` | single-PE flow only (`../synth_pe`) |

`overnight.sh` launches a batch of runs; `launch_wave*.sh` are the early sweeps.

### Which design is which (`../variants_shared/archive/`, hashes in `SHA256SUMS`)
| Version | What it is |
|---|---|
| (rare-op) `../variants_shared/top.sv` | shared OUT/RND unit per cluster of 8 PEs, normal accumulators |
| v2 | + carry-save accumulators, one-hot mode and slot select registered in the controller/sequencer |
| v3 | + registered one-hot operation decode (PE does no decoding) |
| v4 | v3 + per-cluster copy of the decode registers |
| v5 | v4 + cluster-local copies of the slot select, the unit's instruction fields and `cs_mode` |
| v6 | v5 + cluster-local registered `pe_inst_valid` (best valid result so far) |
| v8 | v6 + partial carry-save PE (carries only at bits 16/32/48); not yet measured |

## 3. Check a run
```
tail -n 2 runs/<name>/compile.log                  # queued ("Still waiting"), working (tables, Information lines) or finished ("Thank you...")
ls runs/<name>/results.txt                          # exists only when the run has finished
ps -u $USER -o pid,pcpu,etime,args | grep common_shell_exec | grep -v grep | cut -c1-110
readlink /proc/<pid>/cwd                            # which run a process belongs to
grep -c "Still waiting" runs/<name>/compile.log     # times 1.5 min = license wait
foreach n (run_a run_b)                             # tcsh loop; enter as four lines
echo "== $n"
tail -n 2 runs/$n/compile.log
end
```

## 4. Read a finished run
```
bash collect_run.sh <name> [cycle sum]
```
prints in one block: `results.txt`, the cluster slacks and areas, which design the log used (v2 to v6), the snapshot hashes, the elapsed time, the FoM, and the first 60 lines of the critical path. Cycle sums used when none is given: 86 PEs 5,588 and 16 PEs 29,586 (v3 to v6; v2: 5,584 and 29,582).
FoM = (cycle sum x period)^2.3 x area (um2) x power (mW) x 1e-15, power = switching + leakage (`Total` line: columns internal, switching, leakage in nW, total; leakage nW / 1e6 = mW). A run is valid only if the `slack` line says `MET`.
`python3 fom.py runs/<name> [--cycles N]` computes the FoM of one run from `results.txt` (and recognizes the design from `compile.log`); `python3 fom.py --all` ranks every run (`--md` prints the table used in `RUNS.md`); `python3 fom.py --area A --power P --period T --cycles C` computes a FoM from explicit numbers.
Manual equivalent:
```
cat runs/<name>/results.txt
grep -h -i slack runs/<name>/reports/sub_*_timing
grep -h "Total cell area" runs/<name>/reports/sub_*_area
sed -n 1,60p runs/<name>/reports/timing_report_maxsm
grep -c pe_op_oh runs/<name>/compile.log; grep -c mac_core runs/<name>/compile.log; grep -c SEC-50 runs/<name>/compile.log
```
Sanity checks for every run: `SEC-50` must be 0 (license error), `mac_core` must be 0 (the rejected shared-multiplier design), the flop count and area must scale with the PE count, and the design named in the log must be the one you meant.

## 5. Tests before a synthesis (VCS; install the design in `../logical/` first)
```
cp ../variants_shared/archive/top_cs_v6.sv ../logical/top.sv
cp ../variants_shared/archive/controller_v6.sv ../logical/controller.sv
cd ../../equivalence_testing
bash run_all_tests.sh 16 86          # system tests + int8/int16/int32 equivalence for each PE count, summary and cycle counts
```
Expected cycle counts for v3 to v6: 16 PEs 16,680 / 8,501 / 4,405; 86 PEs 3,134 / 1,611 / 843 (v2: 8,499 / 4,403 and 1,609 / 841). `bash systest.sh <N> [test names]` runs only the system tests; `make int8_test PE_COUNT=86` one equivalence test.
Protocol checks that need no Verilog tools: `python3 ../variants_shared/cs_protocol_check.py` (carry-save) and `pcs_protocol_check.py` (partial carry-save).

## 6. A run folder
`results.txt` (summary), `compile.log` (full log), `manifest.txt` (git commit if any, sha256 of every source and flow file), `src/` (the sources the run read; runs launched before the snapshot existed have none),
`reports/` (`timing_report_maxsm`, `area_report`, `area_report_hier`, `power_report`, `qor_report`, `design_check`, `sub_*` for the bottom-up cluster compiles), `defines.sv`. The netlist and the tool's work libraries are not kept in git (see `.gitignore`).

## 7. Reproduce a run
Take the run's `manifest.txt` (options in `args`), install or select the files with the same sha256 (`src/` or the archive), then rerun the `make launch` line. Results can differ in the last digits of slack and area between machine loads; a timing-met run may end at slack 0.0000.

## 8. Single-PE flow (`../synth_pe`)
`make launch RUN_NAME=<name> DESIGN_TARGET=pe_lite_cs RETIME=0 CLK_PERIOD=1.0 TIME_OPERANDS=1 PE_FILE=variants/pe_lite_cs.sv` (`TIME_OPERANDS=1` times the operand paths, which are false-pathed by default); `launch_cs.sh` and `launch_pcs.sh` start the carry-save and partial carry-save PE experiments.
