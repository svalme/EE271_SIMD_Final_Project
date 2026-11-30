v2 = designs of runs full_cs3_bu_1p0 and full_cs3_bu_86_1p1 (cs_design_v2_files.tar.gz, sha256 846cd839...): top_cs_v2.sv + controller_v2.sv.
v3 = registered one-hot mode and operation decode: top_cs_v3.sv + controller_v3.sv (cs_design_v3_files.tar.gz, sha256 3acb883f...).
Use make launch TOP_FILE=<top> CTRL_FILE=<controller> (synth_full): the run snapshots its sources, so queued runs are not affected by later changes to logical/.
