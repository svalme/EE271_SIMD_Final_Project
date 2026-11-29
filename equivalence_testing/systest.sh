#!/bin/bash
N=${1:-16}
shift
cd "$(dirname "$0")"
VERILOG_DIR=unoptimized_verilog
ivd-gv --pe_count $N --out ./testbench/defines.sv
sed "s/VERILOG_DIR/$VERILOG_DIR/g" ./testbench/tb_top.f > ./testbench/tb_top_tmp.f
vcs -sverilog -full64 -timescale=1ns/1ps -debug -f ./testbench/tb_top_tmp.f -top tb_top > vcs_systest_N$N.log 2>&1 || { echo "VCS compile failed, see vcs_systest_N$N.log"; rm -f ./testbench/tb_top_tmp.f; exit 1; }
rm -f ./testbench/tb_top_tmp.f
tests="$@"
[ -z "$tests" ] && tests=$(ls sys_tests/*.asm | xargs -n1 basename | sed 's/\.asm$//')
for t in $tests; do
  W=systest_work/${t}_N$N
  mkdir -p $W
  read LO HI < sys_tests/$t.range
  ( cd $W
    ivd-mg $((4*N)) 8 $LO $HI --out matrix.npy --seed 11
    ivd-mg 8 1 $LO $HI --out vector.npy --seed 22
    ivd-cc matrix.npy vector.npy INT8 --out_mem0 mem0.bits --out_mem1 mem1.bits --out_asm cc.asm --pe_count $N
    ivd-as ../../sys_tests/$t.asm --out inst.bits --pe_count $N
    ivd-sim --instruction_bits inst.bits --mem0_bits mem0.bits --mem1_bits mem1.bits --pe_count $N --out out.bits ) > $W/prep.log 2>&1 || { echo "SYSTEST $t N=$N: PREP FAILED (see $W/prep.log)"; continue; }
  n=$(( $(grep -c . sys_tests/$t.asm) + 1 ))
  ./simv +INST_COUNT=$n +INST_FILE=./$W/inst.bits +MEM0_FILE=./$W/mem0.bits +MEM1_FILE=./$W/mem1.bits +TIMEOUT=10000000 +OUTPUT_FILE=$W/result.bits +NODUMP > $W/sim.log 2>&1
  if diff -q $W/result.bits $W/out.bits > /dev/null 2>&1; then
    echo "SYSTEST $t N=$N: PASSED ($(grep -o 'took [0-9]* clock' $W/sim.log))"
  else
    echo "SYSTEST $t N=$N: FAILED ($(diff $W/result.bits $W/out.bits 2>/dev/null | grep -c '^<') rows differ; see $W/)"
  fi
done
