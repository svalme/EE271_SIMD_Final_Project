#!/usr/bin/env python3
"""Builds variants_shared/top_cs.sv: the shared rare-operation design with carry-save accumulators.

Pieces: pe_lite_cs (synth_pe/variants/pe_lite_cs.sv), rare_unit from top.sv patched with a resolve stage in front,
a new pe_cluster, a new ser_sequencer (tracks the mode of the carry-save state and inserts a resolve when a MAC arrives
in a different mode than a dirty state), and a top wired to them. controller, buffer, instruction_memory and all ports of
the top-level `top` are unchanged. See simd-part3-docs/carry-save-design.md.
"""
import os, re

here = os.path.dirname(os.path.abspath(__file__))
top = open(os.path.join(here, 'top.sv')).read()
pe_cs = open(os.path.join(here, '..', 'synth_pe', 'variants', 'pe_lite_cs.sv')).read()


def module_text(src, name):
    s = src.index('module ' + name)
    e = src.index('endmodule', s) + len('endmodule')
    return src[s:e]


# ---- pe_lite_cs (strip the include line)
pe_text = module_text(pe_cs, 'pe_lite_cs')
pe_comment = pe_cs[pe_cs.index('// Carry-save accumulator'):pe_cs.index('module pe_lite_cs')]

# ---- rare_unit with a resolve stage in front
ru = module_text(top, 'rare_unit')


def sub(text, old, new, count=1):
    assert text.count(old) >= 1, 'pattern not found: ' + old
    return text.replace(old, new, count)


ru = sub(ru, '    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_in,\n',
         '    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_s_in,\n'
         '    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_c_in,\n'
         '    input logic [`PE_MODE_BITWIDTH-1:0] cs_mode,\n')
stage0 = '''
    // stage 0: resolve S + C with the lane structure of the mode of the carry-save state (lane-masked add)
    logic [63:0] hmask_r;
    always_comb begin
        if (cs_mode == `MODE_INT8)       hmask_r = 64'h8000_8000_8000_8000;
        else if (cs_mode == `MODE_INT16) hmask_r = 64'h8000_0000_8000_0000;
        else                             hmask_r = 64'h8000_0000_0000_0000;
    end
    wire [63:0] res_acc0 = ((acc_s_in & ~hmask_r) + (acc_c_in & ~hmask_r)) ^ ((acc_s_in ^ acc_c_in) & hmask_r);

    logic [63:0]   s0_acc;
    logic          s0_valid;
    logic [SW-1:0] s0_slot;
    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            s0_acc   <= '0;
            s0_valid <= 1'b0;
            s0_slot  <= '0;
        end else begin
            s0_acc   <= res_acc0;
            s0_valid <= in_valid;
            s0_slot  <= in_slot;
        end
    end
'''
ru = sub(ru, '    wire is8  = (mode == `MODE_INT8);', stage0 + '\n    wire is8  = (mode == `MODE_INT8);')
ru = sub(ru, 'acc_u   = acc_in;', 'acc_u   = s0_acc;')
ru = sub(ru, 'r_valid <= in_valid;', 'r_valid <= s0_valid;')
ru = sub(ru, 'r_slot  <= in_slot;', 'r_slot  <= s0_slot;')

# ---- cluster
cluster = '''module pe_cluster #(parameter NP = 8, parameter SW = 3) (
    input wire clk,
    input wire rst_n,
    input pe_inst_t     pe_inst,
    input logic         pe_inst_valid,
    input pe_inst_t     ser_inst,
    input logic         ser_valid,
    input logic [SW-1:0] ser_slot,
    input logic [`PE_MODE_BITWIDTH-1:0] cs_mode,
    input logic [NP-1:0] ser_sel,
    input logic [2:0]   pe_mode_oh,
    input logic [2:0]   pe_op_oh,
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [NP*`PE_INPUT_BITWIDTH-1:0] matrix_input,
    output logic [NP*`PE_OUTPUT_BITWIDTH-1:0] vector_output
);

    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_s_out [0:NP-1];
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_c_out [0:NP-1];
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_sel_s, acc_sel_c;
    logic load_out, load_acc;
    logic [SW-1:0] out_slot;
    logic [`PE_OUTPUT_BITWIDTH-1:0] res_out;
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] res_acc;

    always_comb begin
        acc_sel_s = '0;
        acc_sel_c = '0;
        for (int j = 0; j < NP; j = j + 1) begin
            if (ser_sel[j]) begin
                acc_sel_s = acc_sel_s | acc_s_out[j];
                acc_sel_c = acc_sel_c | acc_c_out[j];
            end
        end
    end

    rare_unit #(.SW(SW)) u_unit (
        .clk(clk),
        .rst_n(rst_n),
        .acc_s_in(acc_sel_s),
        .acc_c_in(acc_sel_c),
        .cs_mode(cs_mode),
        .in_valid(ser_valid),
        .in_slot(ser_slot),
        .is_rnd(ser_inst.opcode == `PE_RND_OPCODE),
        .mode(ser_inst.mode),
        .shift(ser_inst.value),
        .load_out(load_out),
        .load_acc(load_acc),
        .out_slot(out_slot),
        .res_out(res_out),
        .res_acc(res_acc)
    );

    for (genvar j = 0; j < NP; j++) begin : pe
        pe_lite_cs u_pe (
            .clk(clk),
            .rst_n(rst_n),
            .pe_inst(pe_inst),
            .pe_inst_valid(pe_inst_valid),
            .pe_inst_is8(pe_mode_oh[0]),
            .pe_inst_is16(pe_mode_oh[1]),
            .pe_inst_is32(pe_mode_oh[2]),
            .pe_inst_mac(pe_op_oh[0]),
            .pe_inst_clr(pe_op_oh[1]),
            .pe_inst_pass(pe_op_oh[2]),
            .vector_input(vector_input),
            .matrix_input(matrix_input[j*`PE_INPUT_BITWIDTH +: `PE_INPUT_BITWIDTH]),
            .vector_output(vector_output[j*`PE_OUTPUT_BITWIDTH +: `PE_OUTPUT_BITWIDTH]),
            .acc_s_out(acc_s_out[j]),
            .acc_c_out(acc_c_out[j]),
            .ser_load_out(load_out & (out_slot == j)),
            .ser_res_out(res_out),
            .ser_load_acc(load_acc & (out_slot == j)),
            .ser_res_acc(res_acc)
        );
    end

endmodule'''

# ---- sequencer
seq = '''module ser_sequencer #(parameter K = 8, parameter SW = 3) (
    input wire clk,
    input wire rst_n,
    input instruction_t inst,
    input logic         inst_valid,
    input logic         ctrl_begins,
    output instruction_t inst_c,
    output logic         inst_valid_c,
    output logic         advance_imem,
    output logic         ser_valid,
    output logic [SW-1:0] ser_slot,
    output logic [K-1:0]  ser_sel,
    output logic         busy,
    output pe_inst_t     ser_pe_inst,
    output logic [`PE_MODE_BITWIDTH-1:0] cs_mode_o
);

    // OUT and RND run as a K-slot sequence through the shared unit of every cluster (one PE per cycle, 3-stage pipeline: resolve,
    // OUT/RND logic, write-back). A MAC that arrives in a different mode than a dirty carry-save state is preceded by a resolve
    // sequence (the same hardware as an RND with shift 0) so that the accumulator keeps the lane structure of the old mode.
    typedef enum logic [2:0] {Q_PASS, Q_ISSUE_E, Q_RUN, Q_ISSUE_W, Q_NEXT} q_t;
    q_t st;
    logic [`CONTROLLER_COUNT_BITWIDTH-1:0] j;
    logic [$clog2(K+3)-1:0] ph;
    logic dirty;                                  // carry vectors may be non-zero
    logic [`PE_MODE_BITWIDTH-1:0] cs_mode;        // mode of the carry-save state
    logic resolving;                              // current sequence is a resolve inserted before a MAC

    assign cs_mode_o = cs_mode;

    wire is_ser = inst_valid && ((inst.pe_instruction.opcode == `PE_RND_OPCODE) ||
                                 ((inst.pe_instruction.opcode == `PE_OUT_OPCODE) && (inst.pe_instruction.value == `PE_OUT_VALUE)));
    wire is_mac  = inst_valid && (inst.pe_instruction.opcode == `PE_MAC_OPCODE) && (inst.pe_instruction.value == `PE_MAC_VALUE);
    wire is_clr  = inst_valid && (inst.pe_instruction.opcode == `PE_CLR_OPCODE) && (inst.pe_instruction.value == `PE_CLR_VALUE);
    wire is_pass = inst_valid && (inst.pe_instruction.opcode == `PE_PASS_OPCODE) && (inst.pe_instruction.value == `PE_PASS_VALUE);
    wire is_rnd  = inst_valid && (inst.pe_instruction.opcode == `PE_RND_OPCODE);
    wire need_res = is_mac && dirty && (inst.pe_instruction.mode != cs_mode);
    wire is_wr  = (inst.buf_instruction.opcode == `BUF_WRITE);
    wire last   = resolving || (j == inst.count);

    logic [`BUF_MEMA_OFFSET_BITWIDTH-1:0] ma;
    logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0] mb;

    always_comb begin
        ma = inst.buf_instruction.mema_offset + (inst.mema_inc * j);
        mb = inst.buf_instruction.memb_offset + (inst.memb_inc * j);

        inst_c       = inst;
        inst_valid_c = inst_valid & ~is_ser & ~need_res & (st == Q_PASS);
        advance_imem = (st == Q_PASS) ? (ctrl_begins & ~is_ser & ~need_res) : ((st == Q_NEXT) & last & ~resolving);

        ser_pe_inst = inst.pe_instruction;
        if (resolving) begin
            ser_pe_inst.opcode = `PE_RND_OPCODE;
            ser_pe_inst.value  = '0;
        end

        if (st == Q_ISSUE_E || st == Q_ISSUE_W) begin
            inst_c.buf_instruction.mema_offset = ma;
            inst_c.buf_instruction.memb_offset = mb;
            inst_c.pe_instruction.opcode       = `PE_NOP_OPCODE;
            inst_c.pe_instruction.value        = `PE_NOP_VALUE;
            inst_c.count                       = '0;
            inst_c.mema_inc                    = '0;
            inst_c.memb_inc                    = '0;
            inst_valid_c                       = 1'b1;
            if (st == Q_ISSUE_E && (is_wr || resolving)) inst_c.buf_instruction.opcode = `BUF_NOP;
        end
    end

    assign ser_valid = (st == Q_RUN) && (ph < K);
    assign ser_slot  = ph[SW-1:0];   // ser_sel is the same slot as a registered one-hot vector (no decode in the cluster mux)
    assign busy      = (st != Q_PASS);

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            st        <= Q_PASS;
            j         <= '0;
            ph        <= '0;
            dirty     <= 1'b0;
            cs_mode   <= '0;
            resolving <= 1'b0;
            ser_sel   <= '0;
        end else begin
            case (st)
                Q_PASS: begin
                    if (is_ser) begin
                        st <= Q_ISSUE_E;
                        j  <= '0;
                    end else if (need_res) begin
                        st        <= Q_ISSUE_E;
                        j         <= '0;
                        resolving <= 1'b1;
                    end else if (ctrl_begins) begin
                        // the instruction is handed to the controller now
                        if (is_mac) begin
                            dirty   <= 1'b1;
                            cs_mode <= inst.pe_instruction.mode;
                        end else if (is_clr || is_pass) begin
                            dirty   <= 1'b0;
                        end
                    end
                end
                Q_ISSUE_E: begin
                    if (ctrl_begins) begin
                        st <= Q_RUN;
                        ph <= '0;
                        ser_sel <= {{(K-1){1'b0}}, 1'b1};
                    end
                end
                Q_RUN: begin
                    if (ph == K + 2) begin
                        st <= (is_wr && !resolving) ? Q_ISSUE_W : Q_NEXT;
                        ph <= '0;
                    end else begin
                        ph <= ph + 1'b1;
                        ser_sel <= ser_sel << 1;
                    end
                end
                Q_ISSUE_W: begin
                    if (ctrl_begins) st <= Q_NEXT;
                end
                Q_NEXT: begin
                    if (resolving || is_rnd) dirty <= 1'b0;   // the write-back cleared every carry vector
                    if (last) begin
                        st        <= Q_PASS;
                        j         <= '0;
                        resolving <= 1'b0;
                    end else begin
                        j  <= j + 1'b1;
                        st <= Q_ISSUE_E;
                    end
                end
                default: st <= Q_PASS;
            endcase
        end
    end

endmodule'''

# ---- top: same as top.sv with the new sequencer ports and cluster ports
top_mod = module_text(top, 'top')
top_mod = sub(top_mod, '    wire          ser_busy;\n',
              '    wire          ser_busy;\n    pe_inst_t     ser_pe_inst;\n    wire [`PE_MODE_BITWIDTH-1:0] cs_mode;\n    wire [K-1:0]  ser_sel;\n    wire [2:0]    pe_mode_oh;\n    wire [2:0]    pe_op_oh;\n')
top_mod = sub(top_mod, '        .busy(ser_busy)\n', '        .ser_sel(ser_sel),\n        .busy(ser_busy),\n        .ser_pe_inst(ser_pe_inst),\n        .cs_mode_o(cs_mode)\n')
top_mod = sub(top_mod, '            .ser_inst(inst.pe_instruction),\n', '            .ser_inst(ser_pe_inst),\n')
top_mod = sub(top_mod, '            .ser_slot(ser_slot),\n            .vector_input(vector_data),',
              '            .ser_slot(ser_slot),\n            .cs_mode(cs_mode),\n            .ser_sel(ser_sel[NP-1:0]),\n            .pe_mode_oh(pe_mode_oh),\n            .pe_op_oh(pe_op_oh),\n            .vector_input(vector_data),')
top_mod = sub(top_mod, '        .pe_inst(pe_inst),\n        .pe_inst_valid(pe_inst_valid_c),\n', '        .pe_inst(pe_inst),\n        .pe_inst_valid(pe_inst_valid_c),\n        .pe_mode_oh(pe_mode_oh),\n        .pe_op_oh(pe_op_oh),\n')

out = ('`include "defines.sv"\n\n' + pe_comment + pe_text + '\n\n' + ru + '\n\n' + cluster + '\n\n' + seq + '\n\n' + top_mod + '\n')
open(os.path.join(here, 'top_cs.sv'), 'w').write(out)
print('wrote top_cs.sv:', out.count('\nmodule '), 'modules,', len(out.splitlines()), 'lines')
modules = re.findall(r'^module (\w+)', out, re.M)
print('modules:', modules)
print('begin/end:', len(re.findall(r'\bbegin\b', out)), len(re.findall(r'\bend\b', out)))
