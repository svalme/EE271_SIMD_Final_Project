#!/bin/bash
# Partial carry-save PE, single-PE flow. Run from synth_pe/ with SNPSLMD_QUEUE set. Reference (carry-save PE, same flow): 7,529.66 um2, 159 flops, 4.75 mW (switching + leakage) at 1.0 ns, slack met, operand timing makes no difference.
cd "$(dirname "$0")"
launch() {
    name=$1
    shift
    if [ -d "runs/$name" ]; then echo "skipping $name (runs/$name exists)"; return; fi
    nohup nice -n 10 make synthesize RUN_NAME=$name "$@" > /dev/null 2>&1 &
    echo "started $name: $*"
    sleep 20
}
launch pelite_pcs_t_1p0 DESIGN_TARGET=pe_lite_pcs RETIME=0 CLK_PERIOD=1.0 TIME_OPERANDS=1 PE_FILE=variants/pe_lite_pcs.sv
launch pelite_pcs_t_0p9 DESIGN_TARGET=pe_lite_pcs RETIME=0 CLK_PERIOD=0.9 TIME_OPERANDS=1 PE_FILE=variants/pe_lite_pcs.sv
