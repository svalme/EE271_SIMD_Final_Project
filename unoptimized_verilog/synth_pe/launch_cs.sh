#!/bin/bash
# Carry-save accumulator experiment, single-PE flow. Run from synth_pe/ on a course machine (with SNPSLMD_QUEUE set).
# Each run: nohup, own run name, results in runs/<name>/results.txt. Five runs, 20 s apart.
cd "$(dirname "$0")"

launch() {
    name=$1
    shift
    if [ -d "runs/$name" ]; then
        echo "skipping $name (runs/$name exists)"
        return
    fi
    nohup nice -n 10 make synthesize RUN_NAME=$name "$@" > /dev/null 2>&1 &
    echo "started $name: $*"
    sleep 20
}

# reference: the current PE with the operand paths timed (does the multiplier path meet 1.4 ns when it is timed?)
launch pelite_base_t_1p4 DESIGN_TARGET=pe_lite    RETIME=0 CLK_PERIOD=1.4 TIME_OPERANDS=1 PE_FILE=variants/pe_lite_base.sv
# carry-save PE, accumulate loop only (operands false-pathed, as in all earlier single-PE runs)
launch pelite_cs_1p0     DESIGN_TARGET=pe_lite_cs RETIME=0 CLK_PERIOD=1.0 TIME_OPERANDS=0 PE_FILE=variants/pe_lite_cs.sv
launch pelite_cs_0p8     DESIGN_TARGET=pe_lite_cs RETIME=0 CLK_PERIOD=0.8 TIME_OPERANDS=0 PE_FILE=variants/pe_lite_cs.sv
# carry-save PE with the operand (multiplier) paths timed
launch pelite_cs_t_1p2   DESIGN_TARGET=pe_lite_cs RETIME=0 CLK_PERIOD=1.2 TIME_OPERANDS=1 PE_FILE=variants/pe_lite_cs.sv
launch pelite_cs_t_1p0   DESIGN_TARGET=pe_lite_cs RETIME=0 CLK_PERIOD=1.0 TIME_OPERANDS=1 PE_FILE=variants/pe_lite_cs.sv
