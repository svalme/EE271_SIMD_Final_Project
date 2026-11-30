#!/usr/bin/env python3
"""Calculate FoM using a matched, successful equivalence run and synthesis reports."""
import argparse
import csv
from pathlib import Path
import re

NUMBER = r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?"


def manifest(path):
    return dict(line.split("=", 1) for line in path.read_text().splitlines())


def find(pattern, report):
    match = re.search(pattern, report.read_text(), re.MULTILINE)
    if not match:
        raise ValueError(f"Missing {pattern!r} in {report}")
    return match


def power_mw(report, label):
    match = find(rf"{label}\s*=\s*({NUMBER})\s*(W|mW|uW|nW|pW|fW)\b", report)
    return float(match[1]) * {"W": 1e3, "mW": 1, "uW": 1e-3, "nW": 1e-6, "pW": 1e-9, "fW": 1e-12}[match[2]]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("synthesis_job", type=Path)
    parser.add_argument("equivalence_run", type=Path)
    args = parser.parse_args()
    job, eq = args.synthesis_job, args.equivalence_run
    synth = manifest(job / "manifest.txt")
    sim = manifest(eq / "src/manifest.txt")
    fields = ("VARIANT", "OPTS", "PE_COUNT", "GIT_HEAD")
    if any(synth[key] != sim[key] for key in fields):
        raise ValueError("Synthesis and simulation manifests differ")
    path = Path("unoptimized_verilog/logical/top.sv")
    for file in ("top.sv", "controller.sv", "buffer.sv", "instruction_memory.sv"):
        rtl = path.with_name(file)
        if (job / rtl).read_bytes() != (eq / "src" / rtl).read_bytes():
            raise ValueError(f"Source snapshots differ for {rtl}")
    with (eq / "cycles.tsv").open() as stream:
        cycles = {row["precision"]: int(row["cycles"]) for row in csv.DictReader(stream, delimiter="\t")}
    if set(cycles) != {"int8", "int16", "int32"} or min(cycles.values()) <= 0:
        raise ValueError("All three cycle counts are required")
    reports = job / "unoptimized_verilog/synth/reports"
    area = float(find(rf"Total cell area:\s*({NUMBER})", reports / "area_report")[1])
    timing = reports / "timing_report_maxsm"
    slack_pattern = rf"^[ \t]*slack[ \t]*\((MET|VIOLATED)\)[ \t]*({NUMBER})"
    slack = find(slack_pattern, timing)
    start = find(r"^[ \t]*Startpoint:[ \t]*(.+)$", timing)[1]
    end = find(r"^[ \t]*Endpoint:[ \t]*(.+)$", timing)[1]
    hold = re.findall(slack_pattern, (reports / "timing_hold").read_text(), re.MULTILINE)
    hold_violated = any(status == "VIOLATED" or float(value) < 0 for status, value in hold)
    switch = power_mw(reports / "power_report", "Net Switching Power")
    leak = power_mw(reports / "power_report", "Cell Leakage Power")
    period = float(synth["CLK_PERIOD"])
    fom = (sum(cycles.values()) * period) ** 2.3 * area * (switch + leak) * 1e-15
    eligible = slack[1] == "MET" and float(slack[2]) >= 0 and not hold_violated and area < 1e6
    hold_status = "VIOLATED" if hold_violated else ("MET" if hold else "no reported paths")
    print(f"{synth['VARIANT']}/{synth['OPTS']} {synth['PE_COUNT']} PEs at {period:g} ns")
    print(f"Slack {slack[2]} ns ({slack[1]}), area {area:g} µm², power {switch:g} + {leak:g} mW")
    print(f"Critical setup path: {start} -> {end}. Hold: {hold_status}.")
    print(f"Cycles {cycles}, total {sum(cycles.values())}, RTL simulator {sim['RTL_SIM']}")
    print(f"FoM {fom:.4f}" + ("" if eligible else " (provisional: timing or area limit failed)"))
    print((reports / "control_registers").read_text().strip())


if __name__ == "__main__":
    main()
