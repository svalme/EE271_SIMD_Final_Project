#!/usr/bin/env bash
# Install in unoptimized_verilog/variants_cs. Run from any directory.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd -P)
uv=$(cd "$here/.." && pwd -P)
repo=$(cd "$uv/.." && pwd -P)
period=${CLK_PERIOD:-1.1}
cores=${CORES:-8}
count=${PE_COUNT:-16}
area=${TARGET_AREA:-150000}
vg=${VG:-ivd-gv}
dc=${DC:-dc_shell-t}
export SNPSLMD_QUEUE=${SNPSLMD_QUEUE:-true}
export SNPS_MAX_WAITTIME=${SNPS_MAX_WAITTIME:-21600}
export SNPS_MAX_QUEUETIME=${SNPS_MAX_QUEUETIME:-21600}
command -v "$vg" >/dev/null
command -v "$dc" >/dev/null
command -v python >/dev/null
[[ $period =~ ^[0-9]+([.][0-9]+)?$ && $cores =~ ^[1-9][0-9]*$ && $count =~ ^[1-9][0-9]*$ && $area =~ ^[0-9]+([.][0-9]+)?$ ]]
test -s "$uv/synth/lib/NangateOpenCellLibrary.db"
test -s "$uv/synth/macros/array.sv"
mkdir -p "$uv/synth/runs"
batch=$(mktemp -d "$uv/synth/runs/cs_batch_$(date +%Y%m%d_%H%M%S)_XXXXXX")
export CS_BATCH_DIR="$batch"
# Use the exact current controller installer and the tracked original controller.
# Refuse to synthesize an unverified controller adaptation.
python - "$here" "$repo" "$batch" "$cores" <<'PY'
import pathlib, re, runpy, subprocess, sys
here, repo, batch = map(pathlib.Path, sys.argv[1:4])
cores = sys.argv[4]
uv = here.parent
path = 'unoptimized_verilog/logical/controller.sv'
original = subprocess.check_output(['git','show','HEAD:'+path], cwd=repo, text=True)
ctrl = runpy.run_path(str(here/'install_cs.py'))['adapt_controller'](original)
if (repo/path).read_text() != ctrl:
    sys.exit('Installed controller differs from expected adaptation. Install and test PCS/NWB first.')
(batch/'controller.sv').write_text(ctrl)
s = (uv/'synth/dc_synth.tcl').read_text()
# Modify only the synthesis policy, host cores, terminal exit and memory guard.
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
for variant in ('pcs','nwb'):
    (batch/f'{variant}.tcl').write_text(s.replace('FreePDK_45nm', 'CS_'+variant.upper()))
PY
for variant in pcs nwb; do
  name="${variant}_${period}ns_${count}pe"
  dir="$batch/$name"
  mkdir -p "$dir/synth"
  cp -a "$uv/logical" "$dir/logical"
  cp "$batch/controller.sv" "$dir/logical/controller.sv"
  cp "$here/top_cs_v3_${variant}.sv" "$dir/logical/top.sv"
  cp -a "$uv/synth/macros" "$dir/synth/macros"
  ln -s "$uv/synth/lib" "$dir/synth/lib"
  for extra in rtl params; do
    if [[ -d "$uv/$extra" ]]; then cp -a "$uv/$extra" "$dir/$extra"; fi
  done
  cp "$batch/$variant.tcl" "$dir/synth/dc_synth.tcl"
  (cd "$dir/synth"; "$vg" --out defines.sv --pe_count "$count")
  { printf '%s\n' "VARIANT=$variant" "CLK_PERIOD=$period" "PE_COUNT=$count" "CORES=$cores" "TARGET_AREA=$area" 'RETIME=0' 'GATE_CLOCK=0'; git -C "$repo" rev-parse HEAD; } > "$dir/manifest.txt"
  printf '%s %s %s\n' "$name" "$period" "$area" >> "$batch/jobs.txt"
done
cat > "$batch/batch.tcl" <<'TCL'
set batch_root $::env(CS_BATCH_DIR)
set f [open [file join $batch_root jobs.txt] r]
set batch_jobs [split [string trim [read $f]] "\n"]
close $f
foreach job $batch_jobs {
    lassign $job name period area
    cd [file join $batch_root $name synth]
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
status=0
(cd "$batch"; "$dc" -64bit -x 'source -echo -verbose batch.tcl' 2>&1 | tee batch.log) || status=$?
while read -r name period area; do
  dir="$batch/$name/synth"
  awk -v name="$name" '$0 == "=== BATCH BEGIN " name " ===" {on=1} on {print} $0 == "=== BATCH END " name " ===" {on=0}' "$batch/batch.log" > "$dir/compile.log"
  if ! grep -Fxq "=== BATCH END $name ===" "$dir/compile.log" ||
     grep -Eq '^[[:space:]]*Error:|\(SEC-50\)|BATCH ERROR|contains unmapped components' "$dir/compile.log" ||
     ! test -s "$dir/netlist/top.mapped.v" ||
     grep -Eq 'GTECH_|SEQGEN' "$dir/netlist/top.mapped.v" ||
     ! awk '/Total cell area:/ {if ($NF+0>0) ok=1} END {exit !ok}' "$dir/reports/area_report" ||
     ! grep -q 'Net Switching Power' "$dir/reports/power_report" ||
     ! grep -q 'Cell Leakage Power' "$dir/reports/power_report" ||
     ! grep -q 'slack' "$dir/reports/timing_report_maxsm"; then
    echo "INVALID OR INCOMPLETE: $name; inspect $dir/compile.log" | tee "$dir/summary.txt"
    status=1
    continue
  fi
  { printf '\n===== %s =====\nClock period: %s ns\n' "$name" "$period"; grep 'Total cell area' "$dir/reports/area_report"; grep -E 'Net Switching Power|Cell Leakage Power' "$dir/reports/power_report"; grep -E 'Startpoint:|Endpoint:|Path Group:|slack' "$dir/reports/timing_report_maxsm"; } | tee "$dir/summary.txt"
done < "$batch/jobs.txt"
printf 'All batch outputs: %s\n' "$batch"
exit "$status"
