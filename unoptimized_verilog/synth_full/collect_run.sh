#!/bin/bash
# Collects everything needed to judge a finished synthesis run into one block of text, and computes the FoM.
# Usage (from synth_full/):  bash collect_run.sh <run name> [cycle sum]
# Cycle sums used when none is given: 86 PEs -> 5588, 16 PEs -> 29586 (carry-save v3/v4/v5 equivalence tests; v2: 5584 and 29582).
RUN=$1
CYC=$2
R=runs/$RUN
if [ -z "$RUN" ] || [ ! -d "$R" ]; then echo "usage: bash collect_run.sh <run name> [cycle sum]   (run folder not found: $R)"; exit 1; fi
if [ ! -f "$R/results.txt" ]; then echo "== $RUN: results.txt does not exist yet (run not finished)"; tail -n 2 "$R/compile.log"; exit 0; fi

echo "=================== $RUN ==================="
echo "--- results.txt"
cat "$R/results.txt"
echo "--- sub-design (cluster) slack and area (NP6 first, then NP8; one line only for 16 PEs)"
grep -h -i slack "$R"/reports/sub_*_timing
grep -h "Total cell area" "$R"/reports/sub_*_area
echo "--- design identification (counts in compile.log)"
for w in pe_op_oh ser_sel_nxt pe_mode_oh_nxt pe_inst_valid_nxt pe_mode_oh mac_core SEC-50; do echo "$w: $(grep -c "$w" "$R/compile.log")"; done
if   [ "$(grep -c pe_inst_valid_nxt "$R/compile.log")" -gt 0 ]; then D="v6"
elif [ "$(grep -c ser_sel_nxt "$R/compile.log")" -gt 0 ];     then D="v5"
elif [ "$(grep -c pe_mode_oh_nxt "$R/compile.log")" -gt 0 ];  then D="v4"
elif [ "$(grep -c pe_op_oh "$R/compile.log")" -gt 0 ];        then D="v3"
elif [ "$(grep -c pe_mode_oh "$R/compile.log")" -gt 0 ];      then D="v2"
else D="older / other"; fi
echo "design by log: $D"
if [ -d "$R/src" ]; then echo "snapshot hashes (src):"; sha256sum "$R"/src/top.sv "$R"/src/controller.sv; else echo "(no src snapshot: the run read logical/ when it started; see manifest.txt)"; fi
echo "--- elapsed"
grep "Elapsed time for this session" "$R/compile.log" | tail -n 1
echo "--- FoM"
PE=$(grep -o "pe_count=[0-9]*" "$R/results.txt" | head -n 1 | cut -d= -f2)
PER=$(grep -o "period=[0-9.]*" "$R/results.txt" | head -n 1 | cut -d= -f2)
if [ -z "$CYC" ]; then
  if [ "$PE" = "86" ]; then CYC=5588; elif [ "$PE" = "16" ]; then CYC=29586; fi
fi
if [ -n "$CYC" ]; then
awk -v cyc="$CYC" -v per="$PER" -v pe="$PE" '
  /^Total / && /uW/ && !/Dynamic/ { sw = $4 / 1000.0; lk = $6 / 1.0e6 }
  /Total cell area/ { area = $4 }
  /slack/ { slack = $NF; state = ($2 ~ /MET/) ? "MET" : "VIOLATED" }
  END {
    p = sw + lk; t = cyc * per;
    fom = exp(2.3 * log(t)) * area * p * 1e-15;
    printf "PEs %s, period %s ns, cycles %s, area %.1f um2, switching %.2f + leakage %.3f = %.2f mW, slack %s (%s)\n", pe, per, cyc, area, sw, lk, p, slack, state;
    printf "FoM = %.1f   %s\n", fom, (state == "MET") ? "(timing met: valid)" : "(timing NOT met: not valid)";
  }' "$R/results.txt"
else
  echo "no cycle sum known for $PE PEs: give it as the second argument"
fi
echo "--- top-level critical path (first 60 lines of timing_report_maxsm)"
sed -n 1,60p "$R/reports/timing_report_maxsm"
