#!/usr/bin/env bash
# Place next to synth_pe/Makefile and dc_synth_pe.tcl. Run from any directory.
set -euo pipefail
cd "$(dirname "$0")"
root=$(pwd -P)
case "${1:-all}" in
  all) jobs=(reuse:2.0 baseline:2.0 reuse:1.4 baseline:1.4) ;;
  remaining) jobs=(baseline:2.0 reuse:1.4 baseline:1.4) ;;
  *) echo 'Usage: bash batch_pe.sh [all|remaining]'; exit 2 ;;
esac
export PE_LIB_DIR=$(cd ../synth/lib && pwd -P)
export PE_CORES=${CORES:-8}
export PE_INPUT_DELAY=${INPUT_DELAY:-0.2}
export PE_OUTPUT_DELAY=${OUTPUT_DELAY:-0.2}
export SNPSLMD_QUEUE=${SNPSLMD_QUEUE:-true}
export SNPS_MAX_WAITTIME=${SNPS_MAX_WAITTIME:-21600}
export SNPS_MAX_QUEUETIME=${SNPS_MAX_QUEUETIME:-21600}
base_ref=${BASELINE_REF:-e21c347}
pe_count=${PE_COUNT:-16}
reuse_file=${PE_FILE:-../logical/processing_element.sv}
vg=${VG:-ivd-gv}
dc=${DC:-dc_shell-t}
command -v "$vg" >/dev/null
command -v "$dc" >/dev/null
test -f "$PE_LIB_DIR/NangateOpenCellLibrary.db"
test -f dc_synth_pe.tcl
# Only remove the original terminal exit. Refuse an unexpected script layout.
test "$(grep -Ec '^[[:space:]]*exit[[:space:]]*$' dc_synth_pe.tcl)" -eq 1
mkdir -p runs
batch=$(mktemp -d "$root/runs/batch_$(date +%Y%m%d_%H%M%S)_XXXXXX")
export PE_BATCH_DIR="$batch"
: > "$batch/jobs.txt"
idx=0
for job in "${jobs[@]}"; do
  variant=${job%:*}; period=${job#*:}
  name=${variant}_${period}ns
  dir="$batch/$name"
  mkdir "$dir"
  if [[ $variant == baseline ]]; then
    git show "$base_ref:unoptimized_verilog/logical/processing_element.sv" > "$dir/processing_element.sv"
  else
    cp "$reuse_file" "$dir/processing_element.sv"
  fi
  idx=$((idx+1))
  # Unique HDL work library per run; no exit until all four are complete.
  sed -e '/^[[:space:]]*exit[[:space:]]*$/d' -e "s/FreePDK_45nm/PE_BATCH_${idx}/g" dc_synth_pe.tcl > "$dir/dc_synth_pe.tcl"
  { printf '%s\n' "VARIANT=$variant" "BASELINE_REF=$base_ref" "CLK_PERIOD=$period" "CORES=$PE_CORES" "INPUT_DELAY=$PE_INPUT_DELAY" "OUTPUT_DELAY=$PE_OUTPUT_DELAY" "PE_COUNT=$pe_count" "LIB_DIR=$PE_LIB_DIR"; git rev-parse HEAD; } > "$dir/manifest.txt"
  (cd "$dir"; "$vg" --out defines.sv --pe_count "$pe_count")
  printf '%s %s\n' "$name" "$period" >> "$batch/jobs.txt"
done
cat > "$batch/batch.tcl" <<'TCL'
set batch_root $::env(PE_BATCH_DIR)
set f [open [file join $batch_root jobs.txt] r]
set batch_jobs [split [string trim [read $f]] "\n"]
close $f
foreach batch_job $batch_jobs {
    lassign $batch_job batch_name batch_period
    cd [file join $batch_root $batch_name]
    set ::env(PE_CLK_PERIOD) $batch_period
    puts "=== BATCH BEGIN $batch_name ==="
    if {[catch {source -echo -verbose dc_synth_pe.tcl} batch_err]} {
        puts "BATCH ERROR $batch_name: $batch_err"
    }
    puts "=== BATCH END $batch_name ==="
}
cd $batch_root
exit
TCL
printf 'Batch directory: %s\n' "$batch"
status=0
(cd "$batch"; "$dc" -64bit -x 'source -echo -verbose batch.tcl' 2>&1 | tee batch.log) || status=$?
# Separate and validate each run's log, netlist and metrics. Negative slack is
# a measurement, not a mapping failure, and is left visible in results.txt.
while read -r name period; do
  dir="$batch/$name"
  awk -v name="$name" '$0 == "=== BATCH BEGIN " name " ===" {on=1} on {print} $0 == "=== BATCH END " name " ===" {on=0}' "$batch/batch.log" > "$dir/compile.log"
  if ! grep -Fxq "=== BATCH END $name ===" "$dir/compile.log" ||
     grep -Eq '^[[:space:]]*Error:|\(SEC-50\)|BATCH ERROR|contains unmapped components' "$dir/compile.log" ||
     ! test -s "$dir/netlist/pe.mapped.v" ||
     grep -Eq 'GTECH_|SEQGEN' "$dir/netlist/pe.mapped.v" ||
     ! awk '/Total cell area:/ {if ($NF+0>0) ok=1} END {exit !ok}' "$dir/reports/area_report" ||
     ! grep -q 'Net Switching Power' "$dir/reports/power_report" ||
     ! grep -q 'Cell Leakage Power' "$dir/reports/power_report" ||
     ! grep -q 'slack' "$dir/reports/timing_report_maxsm"; then
    echo "INVALID OR INCOMPLETE: $name; inspect $dir/compile.log" | tee "$dir/results.txt"
    status=1
    continue
  fi
  { printf 'Clock period: %s ns\n' "$period"; grep 'Total cell area' "$dir/reports/area_report"; grep -E 'Net Switching Power|Cell Leakage Power' "$dir/reports/power_report"; grep 'slack' "$dir/reports/timing_report_maxsm"; } | tee "$dir/results.txt"
done < "$batch/jobs.txt"
printf 'All batch outputs: %s\n' "$batch"
exit "$status"
