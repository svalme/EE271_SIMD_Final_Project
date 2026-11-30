#!/bin/bash
# Overnight batch (Mon Nov 30): carry-save designs, bottom-up. Run from synth_full/ with SNPSLMD_QUEUE set (tcsh: setenv SNPSLMD_QUEUE true).
# Every run snapshots its own sources (TOP_FILE / CTRL_FILE from variants_shared/archive), so it does not matter when a queued run gets its license.
# Order = priority. Results: runs/<name>/results.txt, runs/<name>/reports/sub_*; manifests in runs/<name>/manifest.txt.
cd "$(dirname "$0")"
A=../variants_shared/archive
V2="TOP_FILE=$A/top_cs_v2.sv CTRL_FILE=$A/controller_v2.sv"
V3="TOP_FILE=$A/top_cs_v3.sv CTRL_FILE=$A/controller_v3.sv"
COMMON="RETIME=0 PROTECT_MEM=1 BOTTOM_UP=1"

launch() {
    name=$1
    shift
    if [ -d "runs/$name" ]; then
        echo "skipping $name (runs/$name exists)"
        return
    fi
    make launch RUN_NAME=$name "$@" | tail -n 1
    sleep 20
}

# does v3 close 1.0 ns at 16 PEs? (decides whether the 86-PE v3 runs below matter)
launch full_cs4_bu_1p0       $V3 $COMMON CLK_PERIOD=1.0 PE_COUNT=16
# the safe 16-PE point for each design (a valid, timing-met FoM for the report)
launch full_cs3_bu_16_1p1    $V2 $COMMON CLK_PERIOD=1.1 PE_COUNT=16
# PE count: 64 against 86 at 1.1 ns (v2)
launch full_cs3_bu_64_1p1    $V2 $COMMON CLK_PERIOD=1.1 PE_COUNT=64
# 86 PEs with v3 at 1.0 and 1.1 ns (only useful if v3 closes)
launch full_cs4_bu_86_1p0    $V3 $COMMON CLK_PERIOD=1.0 PE_COUNT=86
launch full_cs4_bu_86_1p1    $V3 $COMMON CLK_PERIOD=1.1 PE_COUNT=86
