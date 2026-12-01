#!/bin/bash
# Runs the system tests and the three equivalence tests for one or more PE counts and prints one summary block.
# Usage (from equivalence_testing/):  bash run_all_tests.sh 16 86          (default: 16 86)
# Identifies the installed design by the sha256 of ../unoptimized_verilog/logical/top.sv, compares the cycle counts with the expected ones, and saves the full output in test_results_<design>_<time>.log.
HERE=$(cd "$(dirname "$0")" && pwd)
cd "$HERE"
LOGICAL=../unoptimized_verilog/logical
ARCH=../unoptimized_verilog/variants_shared/archive
PES="$@"
[ -z "$PES" ] && PES="16 86"

TOPSHA=$(sha256sum $LOGICAL/top.sv | cut -d' ' -f1)
CTLSHA=$(sha256sum $LOGICAL/controller.sv | cut -d' ' -f1)
DESIGN=$(grep "$TOPSHA" $ARCH/SHA256SUMS 2>/dev/null | head -n 1 | awk '{print $2}' | sed 's/top_cs_//; s/\.sv//')
[ -z "$DESIGN" ] && DESIGN="unknown"
# the design adopted on Nov 30 (partner's NWB with options A, B, C, E) is recognized by its modules
grep -q cs_e_control_bank $LOGICAL/top.sv 2>/dev/null && DESIGN="nwb_abce"
case "$DESIGN" in
  v2) E16="16680 8499 4403"; E86="3134 1609 841" ;;
  v3|v4|v5|v6) E16="16680 8501 4405"; E86="3134 1611 843" ;;
  nwb_abce) E16="16665 8486 4390"; E86="3132 1609 841" ;;
  *) E16=""; E86="" ;;
esac
STAMP=$(date +%m%d_%H%M)
LOG="test_results_${DESIGN}_${STAMP}.log"

parse_equiv() {   # stdin: the output of `make intN_test`; prints "<cycles> <PASSED|FAILED|NO RESULT>"
  awk '/Computation took/ { for (i = 1; i <= NF; i++) if ($i == "took") c = $(i+1) }
       /Test PASSED/ { r = "PASSED" } /FAILED/ { r = "FAILED" }
       END { printf "%s %s\n", (c == "" ? "-" : c), (r == "" ? "NO RESULT" : r) }'
}

{
echo "installed design (by sha256 of logical/top.sv): $DESIGN"
echo "  logical/top.sv        $TOPSHA"
echo "  logical/controller.sv $CTLSHA"
for N in $PES; do
  echo
  echo "################ $N PEs ################"
  echo "--- system tests"
  bash systest.sh $N 2>&1 | grep -E "SYSTEST|VCS compile failed"
  echo "--- equivalence tests"
  EXP=""; [ "$N" = "16" ] && EXP="$E16"; [ "$N" = "86" ] && EXP="$E86"
  set -- $EXP
  k=1
  for T in int8 int16 int32; do
    OUT=$(make ${T}_test PE_COUNT=$N 2>&1 | parse_equiv)
    CYC=$(echo $OUT | cut -d' ' -f1)
    ST=$(echo $OUT | cut -d' ' -f2-)
    WANT=$(eval echo \${$k}); k=$((k+1))
    NOTE=""
    if [ -n "$WANT" ]; then if [ "$CYC" = "$WANT" ]; then NOTE="(as expected)"; else NOTE="(expected $WANT)"; fi; fi
    echo "N=$N $T: $CYC cycles  $ST  $NOTE"
  done
done
} 2>&1 | tee "$LOG"
echo
echo "saved: $LOG"
