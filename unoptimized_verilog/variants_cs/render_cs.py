#!/usr/bin/env python3
"""Render standalone synthesis/simulation source from the original arithmetic and shared system RTL."""
import argparse
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent


def options(value):
    flags = value.upper()
    if flags in ("", "NONE"):
        return ""
    if any(c not in "ABC" for c in flags) or len(set(flags)) != len(flags):
        raise argparse.ArgumentTypeError("use none or a combination of A, B, C")
    return "".join(sorted(flags))


def render(variant, flags):
    original = (HERE / f"top_cs_v3_{variant}.sv").read_text()
    if not flags:
        return original

    pe, rare = original.split("module rare_unit", 1)
    rare, _ = rare.split("module pe_cluster", 1)
    # Carry the rounding metadata through the existing resolve stage when C
    # is enabled. The arithmetic and writeback expressions are unchanged.
    rare = rare.replace("parameter SW = 3", "parameter SW = 3, parameter bit REGISTER_METADATA = 0", 1)
    at = rare.index("    wire is8 ")
    prefix, rounding = rare[:at], rare[at:]
    for name in ("mode", "shift", "is_rnd"):
        rounding = re.sub(rf"\b{name}\b", f"round_{name}", rounding)
    rare = prefix + """    logic [`PE_MODE_BITWIDTH-1:0] round_mode;
    logic [`PE_VALUE_BITWIDTH-1:0] round_shift;
    logic round_is_rnd;
    if (REGISTER_METADATA) begin : resolve_metadata
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) {round_mode, round_shift, round_is_rnd} <= '0;
            else        {round_mode, round_shift, round_is_rnd} <= {mode, shift, is_rnd};
        end
    end else begin : direct_metadata
        assign {round_mode, round_shift, round_is_rnd} = {mode, shift, is_rnd};
    end

""" + rounding

    system = (HERE / "system_cs.sv.in").read_text()
    for flag in "ABC":
        system = system.replace(f"@OPT_{flag}@", str(int(flag in flags)))
    system = system.replace("@NWB@", str(int(variant == "nwb")))
    if variant == "pcs":
        system = system.replace(", res_acc_c;", ";")
        system = system.replace(",\n        .res_acc_c(res_acc_c)", "")
        system = system.replace(",\n            .ser_res_acc_c(res_acc_c)", "")
    return pe + "module rare_unit" + rare + system


def reference(variant):
    src = render(variant, "")
    # Rename only the modules defined inside the original top source so both
    # designs can share the same controller, buffer and instruction memory.
    return re.sub(
        r"\b(top|pe_lite_cs|rare_unit|pe_cluster|ser_sequencer)\b",
        r"reference_\1", src,
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("variant", choices=("pcs", "nwb"))
    parser.add_argument("--opts", type=options, default="")
    parser.add_argument("--reference", action="store_true", help="emit original RTL with renamed modules")
    args = parser.parse_args()
    print(reference(args.variant) if args.reference else render(args.variant, args.opts), end="")
