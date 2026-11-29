#!/bin/bash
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

launch full_nr_1p6   CLK_PERIOD=1.6
launch full_nr_1p8   CLK_PERIOD=1.8
launch full_nr_2p0   CLK_PERIOD=2.0
launch full_n32_1p8  CLK_PERIOD=1.8 PE_COUNT=32
launch full_reuse_1p8 CLK_PERIOD=1.8 PE_FILE=../synth_pe/variants/pe_reuse.sv
