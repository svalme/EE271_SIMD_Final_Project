#!/usr/bin/env bash
# Install in unoptimized_verilog/variants_cs. Run from any directory.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd -P)
uv=$(cd "$here/.." && pwd -P)
period=${CLK_PERIOD:-1.1}
cores=${CORES:-8}
count=${PE_COUNT:-16}
area=${TARGET_AREA:-150000}
vg=${VG:-ivd-gv}
dc=${DC:-dc_shell-t}
export SNPSLMD_QUEUE=${SNPSLMD_QUEUE:-true}
export SNPS_MAX_WAITTIME=${SNPS_MAX_WAITTIME:-21600}
export SNPS_MAX_QUEUETIME=${SNPS_MAX_QUEUETIME:-21600}
py=${PYTHON:-python3}
prepare=${PREPARE_ONLY:-0}
[[ $prepare == 0 || $prepare == 1 ]]
command -v "$vg" >/dev/null
if [[ $prepare == 0 ]]; then command -v "$dc" >/dev/null; fi
command -v "$py" >/dev/null
[[ $period =~ ^[0-9]+([.][0-9]+)?$ && $cores =~ ^[1-9][0-9]*$ && $count =~ ^[1-9][0-9]*$ && $area =~ ^[0-9]+([.][0-9]+)?$ ]]
test -s "$uv/synth/lib/NangateOpenCellLibrary.db"
test -s "$uv/synth/macros/array.sv"
mkdir -p "${CS_SYNTH_ROOT:-$uv/synth/runs}"
batch=$(mktemp -d "${CS_SYNTH_ROOT:-$uv/synth/runs}/cs_batch_$(date +%Y%m%d_%H%M%S)_XXXXXX")
batch=$(cd "$batch" && pwd -P)
export CS_BATCH_DIR="$batch"
"$py" - "$here" "$batch" "$cores" <<'PYTHON'
import pathlib, re, sys
here, batch = map(pathlib.Path, sys.argv[1:3])
cores = sys.argv[3]
uv = here.parent
s = (uv/'synth/dc_synth.tcl').read_text()
# Keep staff timing constraints. Add only variant preservation and reporting.
def once(pattern, replacement, txt):
    out, n = re.subn(pattern, replacement, txt, flags=re.M)
    if n != 1: raise SystemExit(f'Unexpected staff Tcl layout: {pattern!r} ({n} matches)')
    return out
s = once(r'^[ \t]*compile_ultra(?:[ \t]+[^\n]*)?$', 'compile_ultra', s)
s = once(r'^[ \t]*set_host_options[ \t]+-max_cores[ \t]+[^\n]+$', f'set_host_options -max_cores {cores}', s)
s = once(r'^[ \t]*exit[ \t]*;?[ \t]*$', '', s)
s = once(r'^[ \t]*set_dont_touch[ \t]+\[get_cells[ \t]+u_buffer/u_output_mem\][ \t]*;?[ \t]*$', '''set protected_mem [get_cells -quiet u_buffer/u_output_mem]
if {[sizeof_collection $protected_mem] != 1} {error "Expected exactly one protected output memory"}
set_dont_touch $protected_mem''', s)
if 'FreePDK_45nm' not in s or 'report_power -analysis_effort hi' not in s or 'netlist/top.mapped.v' not in s:
    sys.exit('Staff flow missing expected library/report/netlist commands')
s = once(r'^compile_ultra$', """if {$KEEP_LOCAL_CONTROL} {
    set banks [get_cells -hierarchical "*" -filter {ref_name =~ cs_local_control*}]
    if {[sizeof_collection $banks] != $EXPECTED_BANKS} {error "Unexpected cluster control bank count"}
    set_ungroup $banks false
    set_boundary_optimization $banks false
}
compile_ultra
redirect reports/control_registers {
    set flops [get_cells -hierarchical "*" -filter {is_hierarchical == false && is_sequential == true}]
    puts "Sequential cells: [sizeof_collection $flops]"
    if {$KEEP_LOCAL_CONTROL} {
        set mapped_banks [get_cells -hierarchical "*" -filter {ref_name =~ cs_local_control*}]
        puts "Mapped control banks: [sizeof_collection $mapped_banks] / $EXPECTED_BANKS"
        set populated_banks 0
        foreach_in_collection bank $mapped_banks {
            set name [get_object_name $bank]
            set local_count 0
            foreach_in_collection flop $flops {
                if {[string first "$name/" [get_object_name $flop]] == 0} {incr local_count}
            }
            puts "$name : $local_count sequential cells"
            if {$local_count > 0} {incr populated_banks}
        }
        if {[sizeof_collection $mapped_banks] == $EXPECTED_BANKS && $populated_banks == $EXPECTED_BANKS} {
            puts "Cluster-local register banks survived: YES"
        } else {
            puts "Cluster-local register banks survived: NO"
        }
    }
}
redirect reports/timing_top20 {report_timing -max_paths 20 -significant_digits 4}
redirect reports/timing_hold {report_timing -delay_type min -max_paths 20 -significant_digits 4}
redirect reports/constraint_violators {report_constraint -all_violators}""", s)
(batch/'staff_adapted.tcl').write_text(s)
PYTHON
# VARIANTS is a space-separated list such as "nwb:none nwb:A nwb:B nwb:C nwb:ABC".
read -ra variants <<< "${VARIANTS:-pcs:none nwb:none}"
for spec in "${variants[@]}"; do
  [[ $spec =~ ^(pcs|nwb):(none|A|B|C|AB|AC|BC|ABC)$ ]]
  variant=${BASH_REMATCH[1]}
  opts=${BASH_REMATCH[2]}
  name="${variant}_${opts}_${period}ns_${count}pe"
  dir="$batch/$name"
  "$py" "$here/snapshot_cs.py" "$dir" "$variant" --opts "$opts"
  snap="$dir/unoptimized_verilog"
  mkdir -p "$snap/synth"
  cp -a "$uv/synth/macros" "$snap/synth/macros"
  ln -s "$uv/synth/lib" "$snap/synth/lib"
  for extra in rtl params; do
    if [[ -d "$uv/$extra" ]]; then cp -a "$uv/$extra" "$snap/$extra"; fi
  done
  lib="CS_${variant}_${opts}"
  mkdir "$snap/synth/$lib"
  sed "s/FreePDK_45nm/$lib/g" "$batch/staff_adapted.tcl" > "$snap/synth/dc_synth.tcl"
  (cd "$snap/synth"; "$vg" --out defines.sv --pe_count "$count")
  printf '%s\n' "CLK_PERIOD=$period" "PE_COUNT=$count" "CORES=$cores" "TARGET_AREA=$area" 'RETIME=0' 'GATE_CLOCK=0' >> "$dir/manifest.txt"
  keep=0
  if [[ $opts == *B* ]]; then keep=1; fi
  printf '%s %s %s %s %s\n' "$name" "$period" "$area" "$keep" "$(( (count + 7) / 8 ))" >> "$batch/jobs.txt"
done
cat > "$batch/batch.tcl" <<'TCL'
set batch_root $::env(CS_BATCH_DIR)
set f [open [file join $batch_root jobs.txt] r]
set batch_jobs [split [string trim [read $f]] "\n"]
close $f
foreach job $batch_jobs {
    lassign $job name period area KEEP_LOCAL_CONTROL EXPECTED_BANKS
    cd [file join $batch_root $name unoptimized_verilog synth]
    set DESIGN_TARGET top
    set CLK_PERIOD $period
    set TARGET_AREA $area
    puts "=== BATCH BEGIN $name ==="
    if {[catch {source -echo -verbose dc_synth.tcl} msg]} {
        puts "BATCH ERROR $name: $msg"
    }
    puts "=== BATCH END $name ==="
}
cd $batch_root
exit
TCL
printf 'Batch directory: %s\n' "$batch"
if [[ $prepare == 1 ]]; then exit 0; fi
status=0
(cd "$batch"; "$dc" -64bit -x 'source -echo -verbose batch.tcl' 2>&1 | tee batch.log) || status=$?
while read -r name period area keep banks; do
  dir="$batch/$name/unoptimized_verilog/synth"
  awk -v name="$name" '$0 == "=== BATCH BEGIN " name " ===" {on=1} on {print} $0 == "=== BATCH END " name " ===" {on=0}' "$batch/batch.log" > "$dir/compile.log"
  if ! grep -Fxq "=== BATCH END $name ===" "$dir/compile.log" ||
     grep -Eq '^[[:space:]]*Error:|\(SEC-50\)|BATCH ERROR|contains unmapped components' "$dir/compile.log" ||
     ! test -s "$dir/netlist/top.mapped.v" ||
     grep -Eq 'GTECH_|SEQGEN' "$dir/netlist/top.mapped.v" ||
     ! awk '/Total cell area:/ {if ($NF+0>0) ok=1} END {exit !ok}' "$dir/reports/area_report" ||
     ! grep -q 'Net Switching Power' "$dir/reports/power_report" ||
     ! grep -q 'Cell Leakage Power' "$dir/reports/power_report" ||
     ! grep -q 'slack' "$dir/reports/timing_report_maxsm" ||
     ! grep -q 'Sequential cells:' "$dir/reports/control_registers"; then
    echo "INVALID OR INCOMPLETE: $name; inspect $dir/compile.log" | tee "$dir/summary.txt"
    status=1
    continue
  fi
  { printf '\n===== %s =====\nClock period: %s ns\n' "$name" "$period"; grep 'Total cell area' "$dir/reports/area_report"; cat "$dir/reports/control_registers"; grep -E 'Net Switching Power|Cell Leakage Power' "$dir/reports/power_report"; grep -E 'Startpoint:|Endpoint:|Path Group:|slack' "$dir/reports/timing_report_maxsm"; } | tee "$dir/summary.txt"
done < "$batch/jobs.txt"
printf 'All batch outputs: %s\n' "$batch"
exit "$status"
