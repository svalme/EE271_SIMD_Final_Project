# Synthesis runs kept in this repository

Each folder `runs/<name>/` has `results.txt`, `compile.log`, `manifest.txt`, `reports/` (and `src/` for runs launched with the snapshot Makefile); netlists and tool work folders are not kept (`.gitignore`).
FoM = (cycle sum x period)^2.3 x area x power x 1e-15 with power = switching + leakage; cycle sums come from the equivalence tests of the design (16 PEs: 29,032 original, 29,512 shared unit, 29,582 v2, 29,586 v3 to v6; 86 PEs: 5,553 shared unit, 5,584 v2, 5,588 v3 to v6; 128 PEs: 3,710).
**Valid** = timing met (`slack (MET)`). Design versions: see `README.md` in this folder and `../variants_shared/archive/`.

| Run | Design | PEs | Period (ns) | Slack | Area (um2) | Power (mW) | FoM | Valid | Notes |
|---|---|---|---|---|---|---|---|---|---|
| `full_rt_2p0` | original PE, stock flow (retiming on) | 16 | 2.0 | MET | 198,973 | 40.4 | 727.9 | yes | baseline |
| `full_prot_nr_2p0` | original PE, retiming off, protected memories | 16 | 2.0 | MET | 169,375 | 36.7 | 563.5 | yes |  |
| `full_prot_nr_1p6` | original PE | 16 | 1.6 | MET | 178,796 | 60.5 | 586.9 | yes | faster clock is worse for this PE |
| `full_prot_nr_rnd2_1p6` | two-step RND PE | 16 | 1.6 | MET | 154,439 | 58.7 | 491.6 | yes |  |
| `full_prot_nr_rnd2_1p4` | two-step RND PE | 16 | 1.4 | MET | 149,691 | 64.5 | 385.3 | yes |  |
| `full_prot_nr_rnd2_1p4_gc` | two-step RND PE + clock gating | 16 | 1.4 | MET | 147,206 | 66.2 | 388.6 | yes | no gain (power +2.6%) |
| `full_prot_nr_n32_2p0` | original PE | 32 | 2.0 | MET | 335,257 | 72.2 | 445.1 | yes | cycle sum assumed (8 row groups), not simulated |
| `full_shared_nr_1p4` | shared rare-op unit (flat) | 16 | 1.4 | under 0.00005 ns short | 133,286 | 62.2 | 343.4 | no (miss under 0.00005 ns) |  |
| `full_shared_bu2_1p4` | shared rare-op unit, bottom-up | 16 | 1.4 | MET | 135,874 | 62.3 | 350.3 | yes | first valid bottom-up run |
| `full_shared_nr_86_1p4` | shared rare-op unit (flat) | 86 | 1.4 | -0.0003 | 716,141 | 340.6 | 216.7 | no |  |
| `full_shared_nr_128_1p4` | shared rare-op unit (flat) | 128 | 1.4 | -0.0002 | 1,217,310 | 571.9 | 244.6 | no | over the 1,000,000 um2 limit |
| `full_cs_bu_1p0` | carry-save v1 | 16 | 1.0 | -0.1104 | 138,585 | 78.1 | 207.9 | no |  |
| `full_cs3_bu_1p0` | carry-save v2 | 16 | 1.0 | -0.0844 | 137,672 | 78.5 | 207.6 | no |  |
| `full_cs4_bu_1p0` | carry-save v3 | 16 | 1.0 | MET | 136,993 | 78.7 | 207.1 | yes |  |
| `full_cs3_bu_86_1p1` | v2 | 86 | 1.1 | -0.0923 | 727,692 | 384.2 | 144.4 | no |  |
| `full_cs4_bu_86_1p0` | v3 | 86 | 1.0 | -0.0794 | 725,071 | 425.4 | 128.2 | no |  |
| `full_cs4_bu_86_1p1` | v3 | 86 | 1.1 | -0.0425 | 725,047 | 387.4 | 145.4 | no |  |
| `full_cs4_bu_86_1p2` | v3 | 86 | 1.2 | -0.0196 | 724,739 | 357.0 | 163.6 | no |  |
| `full_cs5_bu_86_1p1` | v5 | 86 | 1.1 | -0.0115 | 719,561 | 386.2 | 143.8 | no |  |
| `full_cs5_bu_86_1p15` | v5 | 86 | 1.15 | MET | 719,003 | 369.6 | 152.3 | yes | valid |
| `full_cs6_bu_86_1p1` | v6 | 86 | 1.1 | MET | 727,363 | 386.9 | 145.6 | yes | best valid result |

Runs with no `results.txt` (stopped or never finished, kept for the log only): `full_prot_nr_rnd2_1p2`, `full_prot_nr_rnd2_1p3` (period sweeps abandoned), `full_rt_1p6`, `full_rt_rnd2_1p4`, `full_rt_rnd2_1p6`, `full_rt_n32_2p0` (retimed tight-clock runs: area blow-up, timing not met).
Runs that are not comparable: `full_shared_bu_1p4` (synthesized the rejected shared-multiplier design by mistake: slack -0.7982, area 158,252 um2), `full_shared_nr_1p4_areaeff` (identical to `full_shared_nr_1p4`: the area-effort option is ignored by this tool version), `full_shared_nr_1p4_optarea` (area 131,688 um2 with `optimize_netlist -area`).

Best valid result: `full_cs6_bu_86_1p1` (v6, 86 PEs, 1.1 ns): FoM 145.6.
