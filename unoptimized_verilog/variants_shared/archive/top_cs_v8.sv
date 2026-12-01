`include "defines.sv"

// Carry-save accumulator experiment (single-PE flow). The accumulator is kept as two vectors, sum S and carry C, with
// acc value = S + C (lane-wise modulo the lane width, carries killed at the lane boundaries of the current mode).
// A MAC is one 3:2 compression of (S, C, product): no carry-propagate add in the loop. The resolve adder (S + C) is NOT inside the PE:
// the PE exports S and C (acc_s_out, acc_c_out); in a cluster the resolution is done once per cluster.
// NOTE: a mode change between accumulating instructions needs a resolve with the old mode first (not handled here; see carry-save-design.md).
module pe_lite_pcs (
    input wire clk,
    input wire rst_n,
    input pe_inst_t     pe_inst,
    input logic         pe_inst_valid,
    input logic         pe_inst_is8,      // one-hot mode, decoded and registered in the controller
    input logic         pe_inst_is16,
    input logic         pe_inst_is32,
    input logic         pe_inst_mac,      // one-hot operation, decoded and registered in the controller
    input logic         pe_inst_clr,
    input logic         pe_inst_pass,
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [`PE_INPUT_BITWIDTH-1:0] matrix_input,
    output logic [`PE_OUTPUT_BITWIDTH-1:0] vector_output,
    output logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_s_out,
    output logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_c_out,
    input logic         ser_load_out,
    input logic [`PE_OUTPUT_BITWIDTH-1:0] ser_res_out,
    input logic         ser_load_acc,
    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] ser_res_acc
);

    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_s, acc_c;
    assign acc_s_out = acc_s;
    assign acc_c_out = acc_c;

    // per-mode products (same expressions as the original MAC), assembled into one 64-bit addend
    wire is8  = pe_inst_is8;
    wire is16 = pe_inst_is16;
    wire is32 = pe_inst_is32;

    logic [`PE_ACCUMULATION_BITWIDTH-1:0] p32, p16, p8, prod;
    always_comb begin
        p32 = $signed(vector_input) * $signed(matrix_input);
        p16[63:32] = $signed(vector_input[31:16]) * $signed(matrix_input[31:16]);
        p16[31:0]  = $signed(vector_input[15:0])  * $signed(matrix_input[15:0]);
        p8[63:48]  = $signed(vector_input[31:24]) * $signed(matrix_input[31:24]);
        p8[47:32]  = $signed(vector_input[23:16]) * $signed(matrix_input[23:16]);
        p8[31:16]  = $signed(vector_input[15:8])  * $signed(matrix_input[15:8]);
        p8[15:0]   = $signed(vector_input[7:0])   * $signed(matrix_input[7:0]);
        prod = is32 ? p32 : (is16 ? p16 : p8);
    end

    // partial carry-save: the 64-bit add is cut into four 16-bit segments; the carry out of a segment is registered (acc_c bits 16, 32, 48;
    // every other acc_c bit is constant 0 and is removed by synthesis) and added into the next segment in the next cycle;
    // carries across lane boundaries of the mode are dropped (INT8: 16, 32, 48; INT16: 32)
    wire keep16 = ~is8;
    wire keep32 = is32;
    wire keep48 = ~is8;
    wire [16:0] a0 = {1'b0, acc_s[15:0]}  + {1'b0, prod[15:0]};
    wire [16:0] a1 = {1'b0, acc_s[31:16]} + {1'b0, prod[31:16]} + acc_c[16];
    wire [16:0] a2 = {1'b0, acc_s[47:32]} + {1'b0, prod[47:32]} + acc_c[32];
    wire [15:0] a3 = acc_s[63:48] + prod[63:48] + acc_c[48];
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] t_sum, car_sh;
    assign t_sum  = {a3, a2[15:0], a1[15:0], a0[15:0]};
    assign car_sh = {15'b0, a2[16] & keep48, 15'b0, a1[16] & keep32, 15'b0, a0[16] & keep16, 16'b0};

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            acc_s         <= '0;
            acc_c         <= '0;
            vector_output <= '0;
        end else if (ser_load_acc) begin
            acc_s         <= ser_res_acc;
            acc_c         <= '0;
        end else if (ser_load_out) begin
            vector_output <= ser_res_out;
        end else if (pe_inst_valid) begin
            // CLR
            if (pe_inst_clr) begin
                acc_s <= '0;
                acc_c <= '0;
                vector_output <= '0;
            end
            // PASS 
            else if (pe_inst_pass) begin
                acc_c <= '0;
                if (is32) begin
                    acc_s <= $signed(vector_input);
                end else if (is16) begin 
                    acc_s[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= $signed(vector_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH/2]);
                    acc_s[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= $signed(vector_input[`PE_INPUT_BITWIDTH/2-1:0]);
                end else if (is8) begin 
                    acc_s[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= $signed(vector_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH*3/4]);
                    acc_s[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= $signed(vector_input[`PE_INPUT_BITWIDTH*3/4-1:`PE_INPUT_BITWIDTH/2]);
                    acc_s[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= $signed(vector_input[`PE_INPUT_BITWIDTH/2-1:`PE_INPUT_BITWIDTH/4]);
                    acc_s[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= $signed(vector_input[`PE_INPUT_BITWIDTH/4-1:0]);
                end
            end
            // MAC (carry-save)
            else if (pe_inst_mac && (is8 | is16 | is32)) begin
                acc_s <= t_sum;
                acc_c <= car_sh;
            end
        end
    end

endmodule

module rare_unit #(parameter SW = 3) (
    input wire clk,
    input wire rst_n,
    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_s_in,
    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_c_in,
    input logic [`PE_MODE_BITWIDTH-1:0] cs_mode,
    input logic in_valid,
    input logic [SW-1:0] in_slot,
    input logic is_rnd,
    input logic [`PE_MODE_BITWIDTH-1:0] mode,
    input logic [`PE_VALUE_BITWIDTH-1:0] shift,
    output logic load_out,
    output logic load_acc,
    output logic [SW-1:0] out_slot,
    output logic [`PE_OUTPUT_BITWIDTH-1:0] res_out,
    output logic [`PE_ACCUMULATION_BITWIDTH-1:0] res_acc
);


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

    wire is8  = (mode == `MODE_INT8);
    wire is16 = (mode == `MODE_INT16);
    wire [4:0] rnd_k = shift - 5'd1;

    logic [63:0] acc_u, shifted, fill_v, sgn_v, low_v, q1, qv, stk_all, a_val;
    logic [3:0]  inc_v, a_inc;
    logic [31:0] clamp_v;
    integer      bi;

    always_comb begin
        acc_u   = s0_acc;
        shifted = acc_u >> rnd_k;
        for (bi = 0; bi < 64; bi = bi + 1) begin
            if (is8) begin
                fill_v[bi] = ((bi % 16) + rnd_k) >= 16;
                sgn_v[bi]  = acc_u[(bi / 16) * 16 + 15];
                low_v[bi]  = (bi % 16) < rnd_k;
            end else if (is16) begin
                fill_v[bi] = ((bi % 32) + rnd_k) >= 32;
                sgn_v[bi]  = acc_u[(bi / 32) * 32 + 31];
                low_v[bi]  = (bi % 32) < rnd_k;
            end else begin
                fill_v[bi] = (bi + rnd_k) >= 64;
                sgn_v[bi]  = acc_u[63];
                low_v[bi]  = bi < rnd_k;
            end
        end
        q1 = (shifted & ~fill_v) | (sgn_v & fill_v);
        qv = {q1[63], q1[63:1]};
        if (is8) begin
            qv[15] = q1[15];
            qv[31] = q1[31];
            qv[47] = q1[47];
        end else if (is16) begin
            qv[31] = q1[31];
        end
        stk_all = acc_u & low_v;
        inc_v   = 4'b0;
        if (is8) begin
            inc_v[0] = q1[0]  & ((|stk_all[15:0])  | (acc_u[15] & (rnd_k > 5'd16)) | q1[1]);
            inc_v[1] = q1[16] & ((|stk_all[31:16]) | (acc_u[31] & (rnd_k > 5'd16)) | q1[17]);
            inc_v[2] = q1[32] & ((|stk_all[47:32]) | (acc_u[47] & (rnd_k > 5'd16)) | q1[33]);
            inc_v[3] = q1[48] & ((|stk_all[63:48]) | (acc_u[63] & (rnd_k > 5'd16)) | q1[49]);
        end else if (is16) begin
            inc_v[0] = q1[0]  & ((|stk_all[31:0])  | q1[1]);
            inc_v[1] = q1[32] & ((|stk_all[63:32]) | q1[33]);
        end else begin
            inc_v[0] = q1[0]  & ((|stk_all[63:0])  | q1[1]);
        end

        clamp_v = '0;
        if (is8) begin
            for (int j = 0; j < 4; j = j + 1) begin
                if ($signed(acc_u[16*j +: 16]) > 16'sd127)       clamp_v[8*j +: 8] = 8'h7F;
                else if ($signed(acc_u[16*j +: 16]) < -16'sd128) clamp_v[8*j +: 8] = 8'h80;
                else                                             clamp_v[8*j +: 8] = acc_u[16*j +: 8];
            end
        end else if (is16) begin
            for (int j = 0; j < 2; j = j + 1) begin
                if ($signed(acc_u[32*j +: 32]) > 32'sd32767)       clamp_v[16*j +: 16] = 16'h7FFF;
                else if ($signed(acc_u[32*j +: 32]) < -32'sd32768) clamp_v[16*j +: 16] = 16'h8000;
                else                                               clamp_v[16*j +: 16] = acc_u[32*j +: 16];
            end
        end else begin
            if ($signed(acc_u) > 64'sd2147483647)       clamp_v = 32'h7FFFFFFF;
            else if ($signed(acc_u) < -64'sd2147483648) clamp_v = 32'h80000000;
            else                                        clamp_v = acc_u[31:0];
        end

        a_val = is_rnd ? ((shift == 5'd0) ? acc_u : qv) : {32'b0, clamp_v};
        a_inc = (is_rnd && (shift != 5'd0)) ? inc_v : 4'b0;
    end

    logic [63:0]       r_val;
    logic [3:0]        r_inc;
    logic              r_rnd;
    logic [`PE_MODE_BITWIDTH-1:0] r_mode;
    logic              r_valid;
    logic [SW-1:0]     r_slot;

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            r_val   <= '0;
            r_inc   <= '0;
            r_rnd   <= 1'b0;
            r_mode  <= '0;
            r_valid <= 1'b0;
            r_slot  <= '0;
        end else begin
            r_val   <= a_val;
            r_inc   <= a_inc;
            r_rnd   <= is_rnd;
            r_mode  <= mode;
            r_valid <= s0_valid;
            r_slot  <= s0_slot;
        end
    end

    logic [63:0] addend_b, hmask_b;

    always_comb begin
        addend_b    = 64'b0;
        addend_b[0] = r_inc[0];
        if (r_mode == `MODE_INT8) begin
            addend_b[16] = r_inc[1];
            addend_b[32] = r_inc[2];
            addend_b[48] = r_inc[3];
            hmask_b      = 64'h8000_8000_8000_8000;
        end else if (r_mode == `MODE_INT16) begin
            addend_b[32] = r_inc[1];
            hmask_b      = 64'h8000_0000_8000_0000;
        end else begin
            hmask_b      = 64'h8000_0000_0000_0000;
        end
    end

    assign res_acc  = ((r_val & ~hmask_b) + (addend_b & ~hmask_b)) ^ ((r_val ^ addend_b) & hmask_b);
    assign res_out  = r_val[31:0];
    assign load_out = r_valid & ~r_rnd;
    assign load_acc = r_valid & r_rnd;
    assign out_slot = r_slot;

endmodule

module pe_cluster #(parameter NP = 8, parameter SW = 3) (
    input wire clk,
    input wire rst_n,
    input pe_inst_t     pe_inst,
    input logic         pe_inst_valid_nxt,   // next-state value from the controller, registered here
    input pe_inst_t     ser_inst,
    input logic         ser_valid,
    input logic [SW-1:0] ser_slot,
    input logic [`PE_MODE_BITWIDTH-1:0] cs_mode,
    input logic [NP-1:0] ser_sel_nxt,    // next-state slot select, registered here
    input logic [2:0]   pe_mode_oh_nxt,   // next-state decode from the controller, registered here: one copy per cluster
    input logic [2:0]   pe_op_oh_nxt,
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [NP*`PE_INPUT_BITWIDTH-1:0] matrix_input,
    output logic [NP*`PE_OUTPUT_BITWIDTH-1:0] vector_output
);

    logic [NP-1:0] ser_sel;
    pe_inst_t ser_inst_q;
    logic [`PE_MODE_BITWIDTH-1:0] cs_mode_q;
    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            ser_sel   <= '0;
            ser_inst_q <= '0;
            cs_mode_q <= '0;
        end else begin
            ser_sel   <= ser_sel_nxt;
            ser_inst_q <= ser_inst;   // constant during a sequence: the local copy removes the top-level fanout from the unit's paths
            cs_mode_q <= cs_mode;     // changes only when a MAC is handed to the controller, long before the next sequence
        end
    end

    logic [2:0] pe_mode_oh, pe_op_oh;
    logic       pe_inst_valid;
    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            pe_mode_oh <= '0;
            pe_op_oh   <= '0;
            pe_inst_valid <= 1'b0;
        end else begin
            pe_mode_oh <= pe_mode_oh_nxt;
            pe_op_oh   <= pe_op_oh_nxt;
            pe_inst_valid <= pe_inst_valid_nxt;
        end
    end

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
        .cs_mode(cs_mode_q),
        .in_valid(ser_valid),
        .in_slot(ser_slot),
        .is_rnd(ser_inst_q.opcode == `PE_RND_OPCODE),
        .mode(ser_inst_q.mode),
        .shift(ser_inst_q.value),
        .load_out(load_out),
        .load_acc(load_acc),
        .out_slot(out_slot),
        .res_out(res_out),
        .res_acc(res_acc)
    );

    for (genvar j = 0; j < NP; j++) begin : pe
        pe_lite_pcs u_pe (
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

endmodule

module ser_sequencer #(parameter K = 8, parameter SW = 3) (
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
    output logic [K-1:0]  ser_sel_nxt,   // value of ser_sel in the next cycle: each cluster registers its own copy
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
    always_comb begin
        ser_sel_nxt = ser_sel;
        if (st == Q_ISSUE_E && ctrl_begins)             ser_sel_nxt = {{(K-1){1'b0}}, 1'b1};
        else if (st == Q_RUN && ph != K + 2)            ser_sel_nxt = ser_sel << 1;
    end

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
            ser_sel <= ser_sel_nxt;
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
                    end
                end
                Q_RUN: begin
                    if (ph == K + 2) begin
                        st <= (is_wr && !resolving) ? Q_ISSUE_W : Q_NEXT;
                        ph <= '0;
                    end else begin
                        ph <= ph + 1'b1;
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

endmodule

module top(

    // Clock and Reset Inputs
    input wire clk,
    input wire rst_n,

    // Controls How Many Instructions Will be Executed
    input logic [`IMEM_ADDR_WIDTH-1:0] instruction_count
);

    localparam K  = 8;
    localparam SW = $clog2(K);
    localparam NC = (`PE_COUNT + K - 1) / K;

    // Top Level Signals
    instruction_t inst;
    wire          inst_valid;
    wire          inst_exec_begins;
    instruction_t inst_c;
    wire          inst_valid_c;
    wire          advance_imem;
    wire          ser_valid;
    wire [SW-1:0] ser_slot;
    wire          ser_busy;
    pe_inst_t     ser_pe_inst;
    wire [`PE_MODE_BITWIDTH-1:0] cs_mode;
    wire [K-1:0]  ser_sel;
    wire [K-1:0]  ser_sel_nxt;
    wire [2:0]    pe_mode_oh_nxt;
    wire [2:0]    pe_op_oh_nxt;
    wire          pe_inst_valid_nxt;

    instruction_memory u_instruction_memory (
        .clk(clk),
        .rst_n(rst_n),
        .inst(inst),
        .inst_valid(inst_valid),
        .advance_pointer(advance_imem),
        .instruction_count(instruction_count)
    );

    // START IMPLEMENTATION
    ser_sequencer #(.K(K), .SW(SW)) u_sequencer (
        .clk(clk),
        .rst_n(rst_n),
        .inst(inst),
        .inst_valid(inst_valid),
        .ctrl_begins(inst_exec_begins),
        .inst_c(inst_c),
        .inst_valid_c(inst_valid_c),
        .advance_imem(advance_imem),
        .ser_valid(ser_valid),
        .ser_slot(ser_slot),
        .ser_sel(ser_sel),
        .ser_sel_nxt(ser_sel_nxt),
        .busy(ser_busy),
        .ser_pe_inst(ser_pe_inst),
        .cs_mode_o(cs_mode)
    );

    pe_inst_t pe_inst;
    wire pe_inst_valid_c;
    wire pe_inst_valid;
    buf_inst_t buf_inst;
    wire buf_inst_valid;

    controller u_controller (
        .clk(clk),
        .rst_n(rst_n),
        .inst(inst_c),
        .inst_valid(inst_valid_c),
        .inst_exec_begins(inst_exec_begins),
        .pe_inst(pe_inst),
        .pe_inst_valid(pe_inst_valid_c),
        .pe_mode_oh_nxt(pe_mode_oh_nxt),
        .pe_op_oh_nxt(pe_op_oh_nxt),
        .pe_inst_valid_nxt(pe_inst_valid_nxt),
        .buf_inst(buf_inst),
        .buf_inst_valid(buf_inst_valid)
    );

    assign pe_inst_valid = pe_inst_valid_c | ser_busy;

    wire [`MEM0_BITWIDTH-1:0] matrix_data;
    wire [`MEM1_BITWIDTH-1:0] vector_data;
    wire [`MEM2_BITWIDTH-1:0] output_data;

    buffer u_buffer (
        .clk(clk),
        .rst_n(rst_n),
        .buf_inst(buf_inst),
        .buf_inst_valid(buf_inst_valid),
        .matrix_data(matrix_data),
        .vector_data(vector_data),
        .output_data(output_data)
    );

    for (genvar c = 0; c < NC; c++) begin : cl
        localparam NP = ((c + 1) * K <= `PE_COUNT) ? K : (`PE_COUNT - c * K);
        pe_cluster #(.NP(NP), .SW(SW)) u_cluster (
            .clk(clk),
            .rst_n(rst_n),
            .pe_inst(pe_inst),
            .pe_inst_valid_nxt(pe_inst_valid_nxt),
            .ser_inst(ser_pe_inst),
            .ser_valid(ser_valid),
            .ser_slot(ser_slot),
            .cs_mode(cs_mode),
            .ser_sel_nxt(ser_sel_nxt[NP-1:0]),
            .pe_mode_oh_nxt(pe_mode_oh_nxt),
            .pe_op_oh_nxt(pe_op_oh_nxt),
            .vector_input(vector_data),
            .matrix_input(matrix_data[c*K*`PE_INPUT_BITWIDTH +: NP*`PE_INPUT_BITWIDTH]),
            .vector_output(output_data[c*K*`PE_OUTPUT_BITWIDTH +: NP*`PE_OUTPUT_BITWIDTH])
        );
    end
    // END IMPLEMENTATION

endmodule
