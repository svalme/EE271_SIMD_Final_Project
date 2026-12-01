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
    if any(c not in "ABCE" for c in flags) or len(set(flags)) != len(flags):
        raise argparse.ArgumentTypeError("use none or a combination of A, B, C, E (E requires NWB and B)")
    return "".join(sorted(flags))


def add_e(pe, system):
    # Lift the exact seven signed products from NWB. Only the selector changes.
    start = pe.index("    logic [`PE_ACCUMULATION_BITWIDTH-1:0] p32")
    end = pe.index("        prod = is32 ?", start)
    products = pe[start:end] + """        prod = ({64{ctrl.mac_mode[2]}} & p32) |
               ({64{ctrl.mac_mode[1]}} & p16) |
               ({64{ctrl.mac_mode[0]}} & p8);
    end"""
    e = (HERE / "pe_nwb_e.sv.in").read_text().replace("@PRODUCTS@", products)
    # E uses B's operand/control boundary. Prevent a parameter override
    # from disabling the corresponding buffer delay in an E render.
    system = system.replace("    parameter bit OPT_B = 1,\n", "")
    system = system.replace("    localparam K  = 8;", "    localparam bit OPT_B = 1;\n    localparam K  = 8;")
    system = system.replace("parameter bit OPT_B = 0, parameter bit OPT_C", "parameter bit OPT_B = 1, parameter bit OPT_C")
    system = system.replace("    logic [2:0] mode_l, op_l;\n", "")
    system = system.replace("8 + NP + SW", "2 + NP + SW")
    system = system.replace("pe_inst_valid, pe_mode_oh, pe_op_oh, ser_valid", "pe_inst_valid, ser_valid")
    system = system.replace("pe_valid_l, mode_l, op_l, ser_valid_l", "pe_valid_l, ser_valid_l")
    pos = system.index("    for (genvar j = 0; j < NP; j++)")
    system = system[:pos] + """    cs_e_control_t decoded;
    cs_e_decode u_decode (
        .valid(pe_inst_valid), .mode_oh(pe_mode_oh), .op_oh(pe_op_oh), .decoded(decoded)
    );

""" + system[pos:]
    pos = system.index("        pe_lite_cs u_pe")
    end = system.index("            .vector_input", pos)
    system = system[:pos] + """        cs_e_control_t pe_control;
        cs_e_control_bank u_decoded_control (
            .clk(clk), .rst_n(rst_n), .d(decoded), .q(pe_control)
        );
        pe_nwb_e u_pe (
            .clk(clk), .rst_n(rst_n), .ctrl(pe_control),
""" + system[end:]
    return e + "\n" + system


def render(variant, flags):
    if "E" in flags and (variant != "nwb" or "B" not in flags):
        raise ValueError("E is supported for NWB with B enabled")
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
    if "E" in flags:
        system = add_e(pe, system)
    return pe + "module rare_unit" + rare + system


def reference(variant, flags=""):
    src = render(variant, flags)
    # Rename only the modules defined inside the original top source so both
    # designs can share the same controller, buffer and instruction memory.
    return re.sub(
        r"\b(top|pe_lite_cs|rare_unit|pe_cluster|ser_sequencer|cs_local_control|cs_e_decode|cs_e_control_bank|pe_nwb_e|cs_e_control_t)\b",
        r"reference_\1", src,
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("variant", choices=("pcs", "nwb"))
    parser.add_argument("--opts", type=options, default="")
    parser.add_argument("--reference", action="store_true", help="rename modules so this configuration can be a simulation reference")
    args = parser.parse_args()
    print(reference(args.variant, args.opts) if args.reference else render(args.variant, args.opts), end="")
