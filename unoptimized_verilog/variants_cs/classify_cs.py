#!/usr/bin/env python3
"""Classify synthesis, timing, electrical rules and equivalence independently."""
import argparse
from math import isfinite
from pathlib import Path
import re

REQUIRED = (
    "area_report", "area_report_hier", "power_report", "timing_report_maxsm",
    "timing_top20", "timing_hold", "qor_report", "constraint_violators",
    "control_registers", "error_checking_report", "precise_slack",
)
RULES = ("max_capacitance", "max_transition", "max_fanout")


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


def matching_rtl(job, eq):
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
    return synth, sim


def read(path):
    return path.read_text(errors="replace") if path.is_file() else ""


def compile_status(log, job_id, netlist):
    errors = r"(?m)^\s*(?:Error:|BATCH ERROR)|\(SEC-50\)|contains unmapped components"
    if re.search(errors, log) or re.search(r"\b(?:GTECH_\w+|SEQGEN)\b", netlist):
        return "FAILED"
    if not all(f"=== BATCH {word} {job_id} ===" in log.splitlines() for word in ("BEGIN", "END")) or not netlist.strip():
        return "INCOMPLETE"
    return "SUCCESS"


def violation_count(qor, kind):
    total = re.search(
        rf"^\s*Design\s+\({kind}\)[^\r\n]*?Number of Violating Paths:\s*(\d+)\b",
        qor, flags=re.I | re.M,
    )
    if total:
        return int(total[1])
    label = "Violating Paths" if kind == "Setup" else "Hold Violations"
    counts = re.findall(rf"^\s*No\. of {label}:\s*(\d+)\b", qor, flags=re.I | re.M)
    return sum(map(int, counts)) if counts else None


def timing_status(precise, qor):
    slacks = dict(re.findall(r"^(max|min)=([^\r\n]+)$", precise, re.M))
    counts = {kind: violation_count(qor, kind) for kind in ("Setup", "Hold")}
    values = {}
    for kind, delay in (("Setup", "max"), ("Hold", "min")):
        try:
            value = float(slacks.get(delay, ""))
            if isfinite(value):
                values[kind] = value
        except ValueError:
            pass
    if any(counts[k] for k in counts) or any(value < 0 for value in values.values()):
        return "VIOLATED", slacks, counts
    if "UNAVAILABLE" in precise or not all(count == 0 for count in counts.values()):
        return "UNKNOWN", slacks, counts
    if "Setup" in values and ("Hold" in values or slacks.get("min") == "NO_PATHS"):
        return "MET", slacks, counts
    return "UNKNOWN", slacks, counts


def electrical_status(reports):
    drc = {}
    for rule in RULES:
        report = read(reports / f"violators_{rule}")
        if "(VIOLATED)" in report:
            drc[rule] = "VIOLATED"
        elif report.strip() and "UNAVAILABLE" not in report and re.search(r"(?i)report\s*:|no violations", report):
            drc[rule] = "CLEAR"
        else:
            drc[rule] = "UNKNOWN"
    return drc


def equivalence_status(job, eq):
    if eq is None:
        return "NOT_CHECKED"
    try:
        matching_rtl(job, eq)
        sim = manifest(eq / "src/manifest.txt")["RTL_SIM"]
    except (OSError, KeyError, ValueError):
        return "MISMATCHED"
    logs = [read(eq / f"int{n}.log") for n in (8, 16, 32)]
    if any(re.search(r"Test FAILED|ERROR: Timeout", log) for log in logs):
        return "FAILED"
    if all("Test PASSED" in log for log in logs):
        return f"PASS_{sim.upper()}"
    return "INCOMPLETE"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("job", type=Path)
    parser.add_argument("--equivalence", type=Path)
    args = parser.parse_args()
    synth = args.job / "unoptimized_verilog/synth"
    reports = synth / "reports"
    status = compile_status(read(synth / "compile.log"), args.job.name, read(synth / "netlist/top.mapped.v"))
    missing = [file for file in REQUIRED if not read(reports / file).strip()]
    timing, slacks, counts = timing_status(read(reports / "precise_slack"), read(reports / "qor_report"))
    eq = equivalence_status(args.job, args.equivalence)
    error_check = read(reports / "error_checking_report")
    if re.search(r"(?m)^\s*(?:check_error_return=)?[1-9]\d*\s*$", error_check):
        status = "FAILED"
        print("Design Compiler check_error reported errors")
    print(f"Synthesis: {status}")
    print(f"Reports: {'MISSING ' + ', '.join(missing) if missing else 'PRESENT'}")
    print(f"Timing: {timing if status == 'SUCCESS' else 'UNKNOWN'}; precise ns {slacks}; violation counts {counts}")
    print(f"Electrical rules: {electrical_status(reports)}")
    print(f"Equivalence: {eq}")
    area = re.search(rf"Total cell area:\s*({NUMBER})", read(reports / "area_report"))
    if area:
        print(f"Total cell area: {area[1]} µm²")
    try:
        p = reports / "power_report"
        print(f"High-effort switching + leakage: {power_mw(p, 'Net Switching Power'):g} + "
              f"{power_mw(p, 'Cell Leakage Power'):g} mW")
    except (OSError, ValueError):
        pass
    for line in read(reports / "timing_report_maxsm").splitlines():
        if re.match(r"\s*(Startpoint:|Endpoint:)", line):
            print(line.strip())
    print(read(reports / "control_registers").strip())
    # Timing/DRC failures are completed synthesis experiments. Keep the process
    # exit code for tool/report failure or a failed/incomplete requested check.
    return int(status != "SUCCESS" or bool(missing) or eq in {"FAILED", "INCOMPLETE", "MISMATCHED"})


if __name__ == "__main__":
    raise SystemExit(main())
