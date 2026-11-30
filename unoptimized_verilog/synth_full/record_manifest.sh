#!/bin/bash
# Writes <run dir>/manifest.txt: which source and flow files a synthesis run used (git commit, uncommitted changes, sha256 of every file).
# Called automatically by `make launch`; can also be run by hand: bash record_manifest.sh runs/<name> "free text"
RUN_DIR=$1
shift
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
mkdir -p "$RUN_DIR"
OUT="$RUN_DIR/manifest.txt"
{
  echo "manifest written: $(date)"
  echo "host: $(hostname)"
  echo "args: $*"
  echo "--- git"
  if git -C "$REPO" rev-parse HEAD > /dev/null 2>&1; then
    echo "HEAD: $(git -C "$REPO" rev-parse HEAD)"
    echo "branch: $(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
    echo "uncommitted changes (git status --short):"
    git -C "$REPO" status --short | head -60
  else
    echo "not a git repository: $REPO"
  fi
  echo "--- sha256 of the design and flow files (compare with the committed files to reproduce this run)"
  cd "$REPO/unoptimized_verilog"
  if [ -d "synth_full/$RUN_DIR/src" ] || [ -d "$RUN_DIR/src" ]; then
    SRCD=$( [ -d "synth_full/$RUN_DIR/src" ] && echo "synth_full/$RUN_DIR/src" || echo "$RUN_DIR/src" )
    echo "(sources are the run's own snapshot: $RUN_DIR/src)"
    sha256sum $SRCD/*.sv synth_full/Makefile synth_full/dc_synth_full.tcl synth/macros/array.sv
  else
    sha256sum logical/*.sv synth_full/Makefile synth_full/dc_synth_full.tcl synth/macros/array.sv
  fi
} > "$OUT" 2>&1
echo "wrote $OUT"
