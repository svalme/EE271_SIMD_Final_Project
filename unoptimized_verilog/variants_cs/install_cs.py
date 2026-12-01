#!/usr/bin/env python3
"""Install a CS variant on a disposable checkout of nr-dev-v2.
Adapts the pristine controller from the checkout.
Fails closed if its expected pipeline structure is missing.
"""
import argparse
import re
import subprocess
from pathlib import Path

from render_cs import options, render

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
LOGICAL = HERE.parent / 'logical'

def adapt_controller(s):
    if re.search(r'\bpe_mode_oh\b|\bpe_op_oh\b', s):
        raise ValueError('Controller already contains one-hot signals; inspect interface manually.')
    def insert_after(pattern, addition, count=1):
        nonlocal s
        s, n = re.subn(pattern, lambda m: m.group(0) + addition, s)
        if (count is not None and n != count) or n == 0:
            raise ValueError(f'Unexpected controller structure: {pattern!r}, matches={n}')
    insert_after(r'output\s+logic\s+pe_inst_valid\s*,', '\n    output logic [2:0]   pe_mode_oh,\n    output logic [2:0]   pe_op_oh,')
    insert_after(r'pe_inst_t\s+pe_q\s*;', '''
    logic [2:0] lat_mode_oh, lat_op_oh, q_mode_oh, q_op_oh;
    function automatic logic [2:0] decode_mode(input pe_inst_t p);
        decode_mode = {(p.mode == `MODE_INT32), (p.mode == `MODE_INT16), (p.mode == `MODE_INT8)};
    endfunction
    function automatic logic [2:0] decode_op(input pe_inst_t p);
        decode_op = {(p.opcode == `PE_PASS_OPCODE && p.value == `PE_PASS_VALUE),
                     (p.opcode == `PE_CLR_OPCODE && p.value == `PE_CLR_VALUE),
                     (p.opcode == `PE_MAC_OPCODE && p.value == `PE_MAC_VALUE)};
    endfunction
''')
    insert_after(r'assign\s+pe_inst\s*=\s*pe_q_valid\s*\?\s*pe_q\s*:\s*lat_pe\s*;', '''
    assign pe_mode_oh = pe_q_valid ? q_mode_oh : lat_mode_oh;
    assign pe_op_oh   = pe_q_valid ? q_op_oh   : lat_op_oh;''')
    insert_after(r'lat_pe\s*<=\s*\x270\s*;', "\n            lat_mode_oh <= '0;\n            lat_op_oh <= '0;")
    insert_after(r'pe_q\s*<=\s*\x270\s*;', "\n            q_mode_oh <= '0;\n            q_op_oh <= '0;")
    insert_after(r'pe_q\s*<=\s*lat_pe\s*;', '\n            q_mode_oh <= lat_mode_oh;\n            q_op_oh <= lat_op_oh;')
    insert_after(r'lat_pe\s*<=\s*inst\.pe_instruction\s*;', '\n                        lat_mode_oh <= decode_mode(inst.pe_instruction);\n                        lat_op_oh <= decode_op(inst.pe_instruction);', count=None)
    # Refuse other updates to these pipeline registers: every assignment must
    # be mirrored by the corresponding predecode state above.
    for reg, rhs in [('lat_pe', {"'0", 'inst.pe_instruction'}), ('pe_q', {"'0", 'lat_pe'})]:
        updates = re.findall(r'\b' + reg + r'\s*(?:<=|=)\s*([^;]+);', s)
        if not updates or any(x.strip() not in rhs for x in updates):
            raise ValueError(f'Unsupported {reg} assignment: {updates}')
    return s

def main():
    p = argparse.ArgumentParser()
    p.add_argument('variant', choices=['pcs', 'nwb'])
    p.add_argument('--opts', type=options, default='', help='none or a combination of A, B, C, E (E requires NWB and B)')
    a = p.parse_args()
    status = subprocess.check_output(['git','status','--porcelain','--','unoptimized_verilog/logical/controller.sv','unoptimized_verilog/logical/top.sv'], cwd=ROOT, text=True)
    if status:
        raise SystemExit('top/controller have local changes; restore the previous test variant first (only in the disposable worktree).')
    orig = (LOGICAL/'controller.sv').read_text()
    try:
        ctrl = adapt_controller(orig)
    except ValueError as exc:
        raise SystemExit(str(exc))
    top = render(a.variant, a.opts)
    (LOGICAL/'controller.sv').write_text(ctrl)
    (LOGICAL/'top.sv').write_text(top)
    print(f'Installed {a.variant}/{a.opts or 'none'} + registered decode. Original processing_element.sv remains untouched.')

if __name__ == '__main__':
    main()
