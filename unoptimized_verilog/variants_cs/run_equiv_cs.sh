#!/usr/bin/env bash
# Run the unchanged staff equivalence checks in a unique source snapshot.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
if [[ $# != 3 ]]; then
  echo "Usage: $0 {pcs|nwb} OPTS PE_COUNT" >&2
  exit 2
fi
variant=$1
opts=$2
count=$3
[[ $count =~ ^[1-9][0-9]*$ ]]
run=$(mktemp -d "${CS_RUN_ROOT:-${TMPDIR:-/tmp}}/cs_equiv_XXXXXX")
run=$(cd "$run" && pwd -P)
echo "Equivalence run: $run"
"${PYTHON:-python3}" "$here/snapshot_cs.py" "$run/src" "$variant" --opts "$opts"
printf 'PE_COUNT=%s\nRTL_SIM=%s\n' "$count" "${RTL_SIM:-vcs}" >> "$run/src/manifest.txt"
inputs=${CS_EQ_INPUTS:-}
if [[ -n $inputs ]]; then
  inputs=$(cd "$inputs" && pwd -P)
  grep -Fxq "PE_COUNT=$count" "$inputs/src/manifest.txt"
  for mode in int8 int16 int32; do
    test -s "$inputs/$mode/out.bits"
    grep -q 'Test PASSED' "$inputs/$mode.log"
    ! grep -Eq 'Test FAILED|ERROR: Timeout' "$inputs/$mode.log" || exit 1
  done
fi
cd "$run/src/equivalence_testing"
case ${RTL_SIM:-vcs} in
  vcs) make hw PE_COUNT="$count" > "$run/build.log" 2>&1 ;;
  verilator)
    rtl=../unoptimized_verilog/logical
    ivd-gv --out testbench/defines.sv --pe_count "$count"
    # Black-box unsupported VCS waveform/assertion-control tasks. With NODUMP
    # the waveform calls are inactive. The testbench and output diff are unchanged.
    "${VERILATOR:-verilator}" --binary --timing --bbox-sys -Wno-fatal -j "${JOBS:-4}" \
      --top-module tb_top -Itestbench testbench/defines.sv "$here/validation/array.sv" \
      "$rtl"/{top,buffer,controller,instruction_memory}.sv testbench/tb_top.sv \
      > "$run/build.log" 2>&1
    ln -s obj_dir/Vtb_top simv
    ;;
  *) echo "RTL_SIM must be vcs or verilator" >&2; exit 2 ;;
esac
printf 'precision\tcycles\n' > "$run/cycles.tsv"
for mode in int8 int16 int32; do
  log="$run/$mode.log"
  data="$run/$mode"
  mkdir "$data"
  if [[ -z $inputs ]]; then
    make "${mode}_run" PE_COUNT="$count" DUMP=0 > "$log" 2>&1
    mv software out.bits result.bits "$data/"
  else
    ln -s "$inputs/$mode/software" "$data/software"
    cp "$inputs/$mode/out.bits" "$data/out.bits"
    num_insts=$(( $(wc -l < "$data/software/mat_mul.asm") + 1 ))
    ./simv +INST_COUNT="$num_insts" +INST_FILE="$data/software/inst.bits" \
      +MEM0_FILE="$data/software/mem0.bits" +MEM1_FILE="$data/software/mem1.bits" \
      +TIMEOUT=10000000 +OUTPUT_FILE="$data/result.bits" +NODUMP > "$log" 2>&1
    ./check_results.sh "$data/result.bits" "$data/out.bits" >> "$log" 2>&1
  fi
  # The staff diff script prints FAIL but does not return a failing exit code.
  grep -q 'Test PASSED' "$log"
  ! grep -Eq 'Test FAILED|ERROR: Timeout' "$log" || exit 1
  cycles=$(awk '/Computation took [0-9]+ clock cycles/ {n++; c=$(NF-2)} END {if(n==1) print c; else exit 1}' "$log")
  printf '%s\t%s\n' "$mode" "$cycles" >> "$run/cycles.tsv"
done
cat "$run/cycles.tsv"
