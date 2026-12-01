# Partner branch (nr-dev-v2): the partner's versions of shared files

The branch `nr-dev-v2` (13 commits, Nov 29 to 30) changed files that other parts of this repository depend on. When it was merged, those files were kept as they were in `main` (our results, runs and scripts refer to them) and the partner's versions were saved here, with the same relative paths, so that nothing is lost.

| Saved here | What it is | Used by |
|---|---|---|
| `unoptimized_verilog/logical/top.sv`, `controller.sv`, `processing_element.sv` | the partner's design as it stood in `logical/` ("0.8ns 86PE into main dir": a carry-save design with options A, C on and B in the cluster; bubble-free controller) | pairs with `../top_cs_v3_*.sv`, `../render_cs.py` |
| `unoptimized_verilog/synth/Makefile`, `dc_synth.tcl` | the staff synthesis flow modified by the partner (plain `compile_ultra`, no retiming, `dont_touch` on the output memory, structure-preserving constraints on the control banks, stricter checks, no `results.txt`) | the partner's `Makefile` (root) `synthesize` target |
| `Makefile` (root) | targets `synthesize`, `equivalence`, `results`, `generate_submission`; defaults 86 PEs, 0.8 ns | the partner's flow |
| `unoptimized_verilog/synth_pe/Makefile`, `dc_synth_pe.tcl`, `batch_pe.sh`, `.gitignore` | a separate single-PE flow (baseline against a hardware-reuse variant) | the partner's PE experiments |

To use the partner's flow, copy these files over the originals in a scratch checkout (the synthesis flow errors out unless the matching top is installed). Differences in the merge:
- `equivalence_testing/Makefile` is the partner's version (a superset of ours: `intN_test` and `PE_COUNT` are kept; `hw`, `intN_run`, `sweep`, `synth_defines` are added; the tests, matrix sizes and outputs are the same). Their `run_equiv_cs.sh` needs the `hw` and `*_run` targets.
- Everything under `variants_cs/` is the partner's: variants (PCS = block carry-save with 4-bit carry blocks, NWB = rounding increments written into the carry vector so the shared unit needs no write-back adder), options A (registered serialized addresses), B (per-cluster control registers), C (registered selected sum/carry before the resolve), E (per-PE predecoded controls), a validation bench (`validation/`), batch synthesis scripts and `CADDY_RUNBOOK.txt`.
- No synthesis results from the partner's variants are in the branch (cycle counts only, simulated with Verilator: `validation/standard_cycles.tsv`, `e_cycles.tsv`).

The partner's own README of the branch is `README_NWB_ABCE.md` at the top of the repository (not here) (how to run their flow, optimization history, their measured results, handoff checklist). The partner's reports of the 86-PE `NWB_ABC` run at 0.9 ns are in `results/FoM-106/` at the top of the repository (setup slack -1.67e-5 ns, not strictly met).
