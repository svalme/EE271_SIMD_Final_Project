#!/usr/bin/env python3
"""Calculate FoM using a matched, successful equivalence run and synthesis reports."""
import argparse
import csv
from pathlib import Path
from classify_cs import NUMBER, find, matching_rtl, power_mw, timing_status

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("synthesis_job", type=Path)
    parser.add_argument("equivalence_run", type=Path)
    args = parser.parse_args()
    job, eq = args.synthesis_job, args.equivalence_run
    synth, sim = matching_rtl(job, eq)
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
    precise = reports / "precise_slack"
    timing_result, _, _ = timing_status(
        precise.read_text() if precise.is_file() else "", (reports / "qor_report").read_text(),
    )
    eligible = timing_result == "MET" and area < 1e6
    hold_status = "VIOLATED" if hold_violated else ("MET" if hold else "no reported paths")
    print(f"{synth['VARIANT']}/{synth['OPTS']} {synth['PE_COUNT']} PEs at {period:g} ns")
    print(f"Slack {slack[2]} ns ({slack[1]}), area {area:g} µm², power {switch:g} + {leak:g} mW")
    print(f"Critical setup path: {start} -> {end}. Hold: {hold_status}.")
    print(f"Cycles {cycles}, total {sum(cycles.values())}, RTL simulator {sim['RTL_SIM']}")
    print(f"FoM {fom:.4f}" + ("" if eligible else " (provisional: timing or area eligibility unconfirmed)"))
    print((reports / "control_registers").read_text().strip())


if __name__ == "__main__":
    main()
