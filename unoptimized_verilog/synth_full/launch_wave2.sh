#!/bin/bash
cd "$(dirname "$0")"

launch() {
    name=$1
    shift
    if [ -d "runs/$name" ]; then
        echo "skipping $name (runs/$name exists)"
        return
    fi
    nohup nice -n 10 make synthesize RUN_NAME=$name RETIME=1 "$@" > /dev/null 2>&1 &
    echo "started $name: $*"
    sleep 20
}

launch full_rt_2p0        CLK_PERIOD=2.0
launch full_rt_1p6        CLK_PERIOD=1.6
launch full_rt_rnd2_1p6   CLK_PERIOD=1.6 PE_FILE=../synth_pe/variants/pe_rnd2.sv
launch full_rt_rnd2_1p4   CLK_PERIOD=1.4 PE_FILE=../synth_pe/variants/pe_rnd2.sv
launch full_rt_n32_2p0    CLK_PERIOD=2.0 PE_COUNT=32
