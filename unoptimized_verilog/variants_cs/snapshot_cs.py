#!/usr/bin/env python3
"""Create a self-contained RTL and staff-equivalence source snapshot."""
import argparse
import shutil
import subprocess
from pathlib import Path

from install_cs import adapt_controller
from render_cs import HERE, options, render

ROOT = HERE.parent.parent
UV = HERE.parent


def snapshot(destination, variant, flags):
    destination.mkdir(parents=True, exist_ok=False)
    uv = destination / "unoptimized_verilog"
    shutil.copytree(UV / "logical", uv / "logical")
    original = subprocess.check_output(
        ["git", "show", "HEAD:unoptimized_verilog/logical/controller.sv"], cwd=ROOT, text=True,
    )
    (uv / "logical/controller.sv").write_text(adapt_controller(original))
    (uv / "logical/top.sv").write_text(render(variant, flags))
    staff = destination / "equivalence_testing"
    staff.mkdir()
    for file in ("Makefile", "check_results.sh"):
        shutil.copy2(ROOT / "equivalence_testing" / file, staff / file)
    (staff / "check_results.sh").chmod(0o755)
    for file in ("tb_top.sv", "tb_top.f"):
        (staff / "testbench").mkdir(exist_ok=True)
        shutil.copy2(ROOT / "equivalence_testing/testbench" / file, staff / "testbench" / file)

    sources = destination / "variant_sources"
    sources.mkdir()
    for file in ("render_cs.py", "system_cs.sv.in", "pe_nwb_e.sv.in", "install_cs.py", f"top_cs_v3_{variant}.sv"):
        shutil.copy2(HERE / file, sources / file)
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    (destination / "manifest.txt").write_text(
        f"VARIANT={variant}\nOPTS={flags or 'none'}\nGIT_HEAD={commit}\n"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("variant", choices=("pcs", "nwb"))
    parser.add_argument("--opts", type=options, default="")
    args = parser.parse_args()
    snapshot(args.destination, args.variant, args.opts)
