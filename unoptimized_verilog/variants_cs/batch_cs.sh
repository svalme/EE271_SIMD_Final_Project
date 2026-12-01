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
s = (here/'dc_synth_original.tcl').read_text()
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
s = once(r'^compile_ultra$', 'source cs_preserve.tcl\ncompile_ultra', s)
s = once(r'^redirect "reports/timing_report_maxsm".*$', '', s)
s = once(r'^redirect "reports/error_checking_report".*$',
         'redirect reports/error_checking_report {puts "check_error_return=[check_error]"}', s)
s = once(r'^(write -format verilog .*top\.mapped\.v")$', r'\1\nsource cs_reports.tcl', s)
(batch/'staff_adapted.tcl').write_text(s)
PYTHON
# VARIANTS is a space-separated list such as "nwb:none nwb:A nwb:B nwb:C nwb:ABC".
read -ra variants <<< "${VARIANTS:-pcs:none nwb:none}"
for spec in "${variants[@]}"; do
  [[ $spec =~ ^(pcs|nwb):(none|A|B|C|AB|AC|BC|ABC|BE|ABE|BCE|ABCE)$ ]]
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
  cp "$here/dc_synth_original.tcl" "$dir/variant_sources/"
  cp "$here"/cs_{preserve,reports,report_helpers,timing_reports}.tcl "$snap/synth/"
  keep=0
  clusters=0
  pe_banks=0
  if [[ $opts == *B* ]]; then keep=1; clusters=$(( (count + 7) / 8 )); fi
  if [[ $opts == *E* ]]; then pe_banks=$count; fi
  printf '%s %s %s %s %s %s\n' "$name" "$period" "$area" "$keep" "$clusters" "$pe_banks" >> "$batch/jobs.txt"
done
cp "$here/batch_driver.tcl" "$batch/batch.tcl"
printf 'Batch directory: %s\n' "$batch"
if [[ $prepare == 1 ]]; then exit 0; fi
status=0
(cd "$batch"; "$dc" -64bit -x 'source -echo -verbose batch.tcl' 2>&1 | tee batch.log) || status=$?
while read -r job_id period area keep banks pe_banks; do
  job_dir="$batch/$job_id"
  dir="$job_dir/unoptimized_verilog/synth"
  awk -v id="$job_id" '$0 == "=== BATCH BEGIN " id " ===" {on=1} on {print} $0 == "=== BATCH END " id " ===" {exit}' "$batch/batch.log" > "$dir/compile.log"
  eq_args=()
  if [[ -n ${CS_EQ_RUN:-} ]]; then eq_args=(--equivalence "$CS_EQ_RUN"); fi
  "$py" "$here/classify_cs.py" "$job_dir" ${eq_args[@]+"${eq_args[@]}"} | tee "$dir/summary.txt" || status=1
done < "$batch/jobs.txt"
printf 'All batch outputs: %s\n' "$batch"
exit "$status"
