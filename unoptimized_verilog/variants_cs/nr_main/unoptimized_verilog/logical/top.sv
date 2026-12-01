`include "defines.sv"

// Carry-save accumulator experiment (single-PE flow). The accumulator is kept as two vectors, sum S and carry C, with
// acc value = S + C (lane-wise modulo the lane width, carries killed at the lane boundaries of the current mode).
// A MAC is one 3:2 compression of (S, C, product): no carry-propagate add in the loop. The resolve adder (S + C) is NOT inside the PE:
// the PE exports S and C (acc_s_out, acc_c_out); in a cluster the resolution is done once per cluster.
// NOTE: a mode change between accumulating instructions needs a resolve with the old mode first (not handled here; see carry-save-design.md).
module pe_lite_cs (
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
    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] ser_res_acc,
    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] ser_res_acc_c   // write-back is carry-save: acc = ser_res_acc + ser_res_acc_c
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

    // 3:2 compression; the carry into columns 16, 32, 48 is dropped where that column is a lane boundary of the mode
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] t_sum, t_car, keep, car_sh;
    assign t_sum = acc_s ^ acc_c ^ prod;
    assign t_car = (acc_s & acc_c) | (acc_s & prod) | (acc_c & prod);
    assign keep  = ~{15'b0, is8, 15'b0, (is8 | is16), 15'b0, is8, 16'b0};
    assign car_sh = {t_car[62:0], 1'b0} & keep;

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            acc_s         <= '0;
            acc_c         <= '0;
            vector_output <= '0;
        end else if (ser_load_acc) begin
            acc_s         <= ser_res_acc;
            acc_c         <= ser_res_acc_c;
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

module rare_unit #(parameter SW = 3, parameter bit REGISTER_METADATA = 0) (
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
    output logic [`PE_ACCUMULATION_BITWIDTH-1:0] res_acc,
    output logic [`PE_ACCUMULATION_BITWIDTH-1:0] res_acc_c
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

    logic [`PE_MODE_BITWIDTH-1:0] round_mode;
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

    wire is8  = (round_mode == `MODE_INT8);
    wire is16 = (round_mode == `MODE_INT16);
    wire [4:0] rnd_k = round_shift - 5'd1;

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

        a_val = round_is_rnd ? ((round_shift == 5'd0) ? acc_u : qv) : {32'b0, clamp_v};
        a_inc = (round_is_rnd && (round_shift != 5'd0)) ? inc_v : 4'b0;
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
            r_rnd   <= round_is_rnd;
            r_mode  <= round_mode;
            r_valid <= s0_valid;
            r_slot  <= s0_slot;
        end
    end

    logic [63:0] addend_b;

    always_comb begin
        addend_b    = 64'b0;
        addend_b[0] = r_inc[0];
        if (r_mode == `MODE_INT8) begin
            addend_b[16] = r_inc[1];
            addend_b[32] = r_inc[2];
            addend_b[48] = r_inc[3];
        end else if (r_mode == `MODE_INT16) begin
            addend_b[32] = r_inc[1];
        end
    end

    // No write-back adder: the PE accumulator is carry-save, so the rounding increments are written back as
    // the carry vector (one bit at the LSB of each lane) and resolved later together with everything else.
    assign res_acc   = r_val;
    assign res_acc_c = addend_b;
    assign res_out  = r_val[31:0];
    assign load_out = r_valid & ~r_rnd;
    assign load_acc = r_valid & r_rnd;
    assign out_slot = r_slot;

endmodule

// E replaces the six normal B mode/op bits with eleven decisions per PE.
// Keep the cluster decoder and the individual register banks as separate
// synthesis boundaries. PE datapath logic remains open to optimization.
// VCS can rescan a library file in the same compilation unit.
`ifndef EE271_NWB_E_CONTROL_T_DEFINED
`define EE271_NWB_E_CONTROL_T_DEFINED
typedef struct packed {
    logic [2:0] mac_mode, pass_mode;
    logic mac, clr, hold_s, hold_c, keep_outer;
} cs_e_control_t;
`endif

module cs_e_decode (
    input logic valid,
    input logic [2:0] mode_oh, op_oh,
    output cs_e_control_t decoded
);
    wire clr = valid && op_oh[1];
    wire pass = valid && !op_oh[1] && op_oh[2];
    wire mac = valid && !op_oh[1] && !op_oh[2] && op_oh[0] && (|mode_oh);
    assign decoded.mac_mode = {3{mac}} & mode_oh;
    assign decoded.pass_mode = {3{pass}} & mode_oh;
    assign decoded.mac = mac;
    assign decoded.clr = clr;
    assign decoded.hold_s = !(clr || mac || (pass && (|mode_oh)));
    // PASS with a reserved mode still clears C in the original PE.
    assign decoded.hold_c = !(clr || mac || pass);
    assign decoded.keep_outer = !mode_oh[0];
endmodule

module cs_e_control_bank (
    input wire clk, rst_n,
    input cs_e_control_t d,
    output cs_e_control_t q
);
    // An empty token holds both accumulator vectors.
    localparam cs_e_control_t HOLD = '{hold_s:1'b1, hold_c:1'b1, default:'0};
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) q <= HOLD;
        else        q <= d;
    end
endmodule

module pe_nwb_e (
    input wire clk, rst_n,
    input cs_e_control_t ctrl,
    input logic [31:0] vector_input, matrix_input,
    output logic [31:0] vector_output,
    output logic [63:0] acc_s_out, acc_c_out,
    input logic ser_load_out, ser_load_acc,
    input logic [31:0] ser_res_out,
    input logic [63:0] ser_res_acc, ser_res_acc_c
);
    logic [63:0] acc_s, acc_c;
    assign acc_s_out = acc_s;
    assign acc_c_out = acc_c;

    logic [`PE_ACCUMULATION_BITWIDTH-1:0] p32, p16, p8, prod;
    always_comb begin
        p32 = $signed(vector_input) * $signed(matrix_input);
        p16[63:32] = $signed(vector_input[31:16]) * $signed(matrix_input[31:16]);
        p16[31:0]  = $signed(vector_input[15:0])  * $signed(matrix_input[15:0]);
        p8[63:48]  = $signed(vector_input[31:24]) * $signed(matrix_input[31:24]);
        p8[47:32]  = $signed(vector_input[23:16]) * $signed(matrix_input[23:16]);
        p8[31:16]  = $signed(vector_input[15:8])  * $signed(matrix_input[15:8]);
        p8[15:0]   = $signed(vector_input[7:0])   * $signed(matrix_input[7:0]);
        prod = ({64{ctrl.mac_mode[2]}} & p32) |
               ({64{ctrl.mac_mode[1]}} & p16) |
               ({64{ctrl.mac_mode[0]}} & p8);
    end

    wire [63:0] t_sum = acc_s ^ acc_c ^ prod;
    wire [63:0] t_car = (acc_s & acc_c) | (acc_s & prod) | (acc_c & prod);
    wire [63:0] keep = {15'h7fff, ctrl.keep_outer, 15'h7fff, ctrl.mac_mode[2],
                        15'h7fff, ctrl.keep_outer, 16'hffff};
    wire [63:0] car_sh = {t_car[62:0], 1'b0} & keep;

    wire [63:0] pass32 = {{32{vector_input[31]}}, vector_input};
    wire [63:0] pass16 = {{16{vector_input[31]}}, vector_input[31:16],
                          {16{vector_input[15]}}, vector_input[15:0]};
    wire [63:0] pass8 = {{8{vector_input[31]}}, vector_input[31:24],
                         {8{vector_input[23]}}, vector_input[23:16],
                         {8{vector_input[15]}}, vector_input[15:8],
                         {8{vector_input[7]}}, vector_input[7:0]};

    // A rare result is known at this stage only. OUT suppresses all regular
    // actions, and accumulator write-back wins if both rare strobes assert.
    wire do_out = ser_load_out && !ser_load_acc;
    wire regular = !(ser_load_acc || ser_load_out);
    wire do_mac = regular && ctrl.mac;
    wire do_clr = regular && ctrl.clr;
    wire hold_s = !ser_load_acc && (ser_load_out || ctrl.hold_s);
    wire hold_c = !ser_load_acc && (ser_load_out || ctrl.hold_c);
    wire [2:0] do_pass = {3{regular}} & ctrl.pass_mode;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            acc_s <= '0;
            acc_c <= '0;
            vector_output <= '0;
        end else begin
            acc_s <= ({64{ser_load_acc}} & ser_res_acc) |
                     ({64{hold_s}} & acc_s) |
                     ({64{do_mac}} & t_sum) |
                     ({64{do_pass[2]}} & pass32) |
                     ({64{do_pass[1]}} & pass16) |
                     ({64{do_pass[0]}} & pass8);
            acc_c <= ({64{ser_load_acc}} & ser_res_acc_c) |
                     ({64{hold_c}} & acc_c) |
                     ({64{do_mac}} & car_sh);
            vector_output <= ({32{do_out}} & ser_res_out) |
                             ({32{!(do_out || do_clr)}} & vector_output);
        end
    end

`ifdef CS_VERIFY_ASSERTIONS
    always @(posedge clk) if (rst_n) begin
        assert ($onehot0(ctrl.mac_mode) && $onehot0(ctrl.pass_mode));
        assert ($onehot0({ser_load_acc, hold_s, do_mac, do_clr, do_pass}));
        assert ($onehot0({ser_load_acc, hold_c, do_mac}));
        assert ($onehot0({do_out, do_clr}));
    end
`endif
endmodule

// Common PCS/NWB system logic. render_cs.py combines it with the unchanged
// arithmetic from the selected original variant to produce a standalone top.sv.
module cs_local_control #(parameter W = 1) (
    input wire clk, rst_n,
    input logic [W-1:0] d,
    output logic [W-1:0] q
);
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) q <= '0;
        else        q <= d;
    end
endmodule

module pe_cluster #(
    parameter NP = 8, parameter SW = 3,
    parameter bit OPT_B = 1, parameter bit OPT_C = 0
) (
    input wire clk,
    input wire rst_n,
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
    output logic pe_pending,
    output logic [NP*`PE_OUTPUT_BITWIDTH-1:0] vector_output
);

    logic pe_valid_l, ser_valid_l;
    logic [NP-1:0] sel_l;
    logic [SW-1:0] slot_l;
    logic [`PE_MODE_BITWIDTH-1:0] cs_mode_l;
    pe_inst_t ser_inst_l;

    if (OPT_B) begin : local_control
        cs_local_control #(.W(2 + NP + SW + `PE_MODE_BITWIDTH + $bits(pe_inst_t)))
        u_control (
            .clk(clk), .rst_n(rst_n),
            .d({pe_inst_valid, ser_valid, ser_sel, ser_slot, cs_mode, ser_inst}),
            .q({pe_valid_l, ser_valid_l, sel_l, slot_l, cs_mode_l, ser_inst_l})
        );
    end else begin : direct_control
        assign {pe_valid_l, ser_valid_l, sel_l, slot_l, cs_mode_l, ser_inst_l} =
               {pe_inst_valid, ser_valid, ser_sel, ser_slot, cs_mode, ser_inst};
    end
    assign pe_pending = pe_valid_l;

    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_s_out [0:NP-1];
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_c_out [0:NP-1];
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_sel_s, acc_sel_c;
    logic load_out, load_acc;
    logic [SW-1:0] out_slot;
    logic [`PE_OUTPUT_BITWIDTH-1:0] res_out;
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] res_acc, res_acc_c;

    always_comb begin
        acc_sel_s = '0;
        acc_sel_c = '0;
        for (int j = 0; j < NP; j = j + 1) begin
            if (sel_l[j]) begin
                acc_sel_s = acc_sel_s | acc_s_out[j];
                acc_sel_c = acc_sel_c | acc_c_out[j];
            end
        end
    end

    logic [`PE_ACCUMULATION_BITWIDTH-1:0] resolve_s, resolve_c;
    logic [`PE_MODE_BITWIDTH-1:0] resolve_mode;
    logic resolve_valid;
    logic [SW-1:0] resolve_slot;
    pe_inst_t resolve_inst;

    if (OPT_C) begin : select_stage
        // Treat the selected accumulator and its metadata as one pipeline token.
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                {resolve_s, resolve_c, resolve_mode, resolve_valid, resolve_slot, resolve_inst} <= '0;
            end else begin
                {resolve_s, resolve_c, resolve_mode, resolve_valid, resolve_slot, resolve_inst} <=
                    {acc_sel_s, acc_sel_c, cs_mode_l, ser_valid_l, slot_l, ser_inst_l};
            end
        end
    end else begin : direct_select
        assign {resolve_s, resolve_c, resolve_mode, resolve_valid, resolve_slot, resolve_inst} =
               {acc_sel_s, acc_sel_c, cs_mode_l, ser_valid_l, slot_l, ser_inst_l};
    end

    rare_unit #(.SW(SW), .REGISTER_METADATA(OPT_C)) u_unit (
        .clk(clk),
        .rst_n(rst_n),
        .acc_s_in(resolve_s),
        .acc_c_in(resolve_c),
        .cs_mode(resolve_mode),
        .in_valid(resolve_valid),
        .in_slot(resolve_slot),
        .is_rnd(resolve_inst.opcode == `PE_RND_OPCODE),
        .mode(resolve_inst.mode),
        .shift(resolve_inst.value),
        .load_out(load_out),
        .load_acc(load_acc),
        .out_slot(out_slot),
        .res_out(res_out),
        .res_acc(res_acc),
        .res_acc_c(res_acc_c)
    );

    cs_e_control_t decoded;
    cs_e_decode u_decode (
        .valid(pe_inst_valid), .mode_oh(pe_mode_oh), .op_oh(pe_op_oh), .decoded(decoded)
    );

    for (genvar j = 0; j < NP; j++) begin : pe
        cs_e_control_t pe_control;
        cs_e_control_bank u_decoded_control (
            .clk(clk), .rst_n(rst_n), .d(decoded), .q(pe_control)
        );
        pe_nwb_e u_pe (
            .clk(clk), .rst_n(rst_n), .ctrl(pe_control),
            .vector_input(vector_input),
            .matrix_input(matrix_input[j*`PE_INPUT_BITWIDTH +: `PE_INPUT_BITWIDTH]),
            .vector_output(vector_output[j*`PE_OUTPUT_BITWIDTH +: `PE_OUTPUT_BITWIDTH]),
            .acc_s_out(acc_s_out[j]),
            .acc_c_out(acc_c_out[j]),
            .ser_load_out(load_out & (out_slot == j)),
            .ser_res_out(res_out),
            .ser_load_acc(load_acc & (out_slot == j)),
            .ser_res_acc(res_acc),
            .ser_res_acc_c(res_acc_c)
        );
    end

endmodule

module ser_sequencer #(
    parameter K = 8, parameter SW = 3,
    parameter bit OPT_A = 0, parameter bit NWB = 1
) (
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

    if (OPT_A) begin : running_address
        // The instruction memory holds this instruction through Q_NEXT.
        // Do not change either address between the read/execute and write issues.
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                ma <= '0;
                mb <= '0;
            end else if (st == Q_PASS && (is_ser || need_res)) begin
                ma <= inst.buf_instruction.mema_offset;
                mb <= inst.buf_instruction.memb_offset;
            end else if (st == Q_NEXT && !last) begin
                // The destination widths implement the same modulo arithmetic.
                ma <= ma + inst.mema_inc;
                mb <= mb + inst.memb_inc;
            end
        end
    end else begin : indexed_address
        assign ma = inst.buf_instruction.mema_offset + (inst.mema_inc * j);
        assign mb = inst.buf_instruction.memb_offset + (inst.memb_inc * j);
    end

    always_comb begin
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
                    // Last slot commits at ph=K+1 in the baseline. With both
                    // added stages it commits on the following Q_NEXT or
                    // Q_ISSUE_W edge. Q_ISSUE_W only latches a command there;
                    // the actual memory write happens later.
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
                    if (resolving) begin
                        dirty <= 1'b0;                             // a resolve writes back a clean (C = 0) state
                    end else if (is_rnd) begin
                        dirty   <= NWB;                            // NWB retains the rounding increments,
                        if (NWB) cs_mode <= inst.pe_instruction.mode;
                    end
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

module top #(
    parameter bit OPT_A = 1,
    parameter bit OPT_C = 1
) (

    // Clock and Reset Inputs
    input wire clk,
    input wire rst_n,

    // Controls How Many Instructions Will be Executed
    input logic [`IMEM_ADDR_WIDTH-1:0] instruction_count
);

    localparam bit OPT_B = 1;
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
    wire [2:0]    pe_mode_oh;
    wire [2:0]    pe_op_oh;

    instruction_memory u_instruction_memory (
        .clk(clk),
        .rst_n(rst_n),
        .inst(inst),
        .inst_valid(inst_valid),
        .advance_pointer(advance_imem),
        .instruction_count(instruction_count)
    );

    // START IMPLEMENTATION
    ser_sequencer #(.K(K), .SW(SW), .OPT_A(OPT_A)) u_sequencer (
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
        .busy(ser_busy),
        .ser_pe_inst(ser_pe_inst),
        .cs_mode_o(cs_mode)
    );

    pe_inst_t pe_inst;
    wire pe_inst_valid_c;
    wire pe_inst_valid;
    buf_inst_t buf_inst, buf_inst_c;
    wire buf_inst_valid, buf_inst_valid_c;
    wire [NC-1:0] cluster_pe_pending;

    controller u_controller (
        .clk(clk),
        .rst_n(rst_n),
        .inst(inst_c),
        .inst_valid(inst_valid_c),
        .inst_exec_begins(inst_exec_begins),
        .pe_inst(pe_inst),
        .pe_inst_valid(pe_inst_valid_c),
        .pe_mode_oh(pe_mode_oh),
        .pe_op_oh(pe_op_oh),
        .buf_inst(buf_inst_c),
        .buf_inst_valid(buf_inst_valid_c)
    );

    // Move the whole buffer stream with the PE control stream. Reads still
    // precede their PE beats by one cycle and writes still follow their PE beats.
    if (OPT_B) begin : buffer_control
        logic valid_q;
        buf_inst_t inst_q;
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) {valid_q, inst_q} <= '0;
            else        {valid_q, inst_q} <= {buf_inst_valid_c, buf_inst_c};
        end
        assign {buf_inst_valid, buf_inst} = {valid_q, inst_q};
    end else begin : direct_buffer
        assign {buf_inst_valid, buf_inst} = {buf_inst_valid_c, buf_inst_c};
    end

    // Staff completion observes these top-level aliases. Raw buffer valid
    // covers the edge before a command enters the extra buffer stage.
    wire buffer_pending = buf_inst_valid_c | buf_inst_valid;
    assign pe_inst_valid = pe_inst_valid_c | cluster_pe_pending[0] | ser_busy | buffer_pending;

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
        pe_cluster #(.NP(NP), .SW(SW), .OPT_B(OPT_B), .OPT_C(OPT_C)) u_cluster (
            .clk(clk),
            .rst_n(rst_n),
            .pe_inst_valid(pe_inst_valid_c),
            .ser_inst(ser_pe_inst),
            .ser_valid(ser_valid),
            .ser_slot(ser_slot),
            .cs_mode(cs_mode),
            .ser_sel(ser_sel[NP-1:0]),
            .pe_mode_oh(pe_mode_oh),
            .pe_op_oh(pe_op_oh),
            .vector_input(vector_data),
            .matrix_input(matrix_data[c*K*`PE_INPUT_BITWIDTH +: NP*`PE_INPUT_BITWIDTH]),
            .pe_pending(cluster_pe_pending[c]),
            .vector_output(output_data[c*K*`PE_OUTPUT_BITWIDTH +: NP*`PE_OUTPUT_BITWIDTH])
        );
    end
    // END IMPLEMENTATION

endmodule
