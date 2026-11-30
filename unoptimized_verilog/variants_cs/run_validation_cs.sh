#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
if [[ $# != 3 || ! $1 =~ ^(pcs|nwb)$ || ! $2 =~ ^(A|B|C|AB|AC|BC|ABC)$ || ! $3 =~ ^[1-9][0-9]*$ ]]; then
  echo "Usage: $0 {pcs|nwb} {A|B|C|AB|AC|BC|ABC} PE_COUNT" >&2
  exit 2
fi
variant=$1
opts=$2
count=$3
run=$(mktemp -d "${CS_RUN_ROOT:-${TMPDIR:-/tmp}}/cs_validation_XXXXXX")
run=$(cd "$run" && pwd -P)
echo "Validation run: $run"
py=${PYTHON:-python3}
"$py" "$here/snapshot_cs.py" "$run/src" "$variant" --opts "$opts"
"$py" "$here/render_cs.py" "$variant" --reference > "$run/reference_top.sv"
"${VG:-ivd-gv}" --out "$run/defines.sv" --pe_count "$count"
rtl="$run/src/unoptimized_verilog/logical"
nwb=()
if [[ $variant == nwb ]]; then nwb=(+define+TEST_NWB); fi
cd "$run"
"${VERILATOR:-verilator}" --binary --timing -Wno-fatal -j "${JOBS:-4}" \
  --top-module tb_system_cs -I"$run" ${nwb[@]+"${nwb[@]}"} \
  "$run/defines.sv" "$here/validation/array.sv" "$rtl"/{top,buffer,controller,instruction_memory}.sv \
  "$run/reference_top.sv" "$here/validation/tb_system_cs.sv" > build.log 2>&1
./obj_dir/Vtb_system_cs +SEED=1729 | tee result.log
./obj_dir/Vtb_system_cs +SEED=49321 +FINAL_MAC | tee -a result.log
