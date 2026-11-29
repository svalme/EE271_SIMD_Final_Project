`include "defines.sv"

module pe_lite (
    input wire clk,
    input wire rst_n,
    input pe_inst_t     pe_inst,
    input logic         pe_inst_valid,
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [`PE_INPUT_BITWIDTH-1:0] matrix_input,
    output logic [`PE_OUTPUT_BITWIDTH-1:0] vector_output,
    output logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_out,
    input logic         ser_load_out,
    input logic [`PE_OUTPUT_BITWIDTH-1:0] ser_res_out,
    input logic         ser_load_acc,
    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] ser_res_acc
);

    logic signed [`PE_ACCUMULATION_BITWIDTH-1:0] accumulator;
    assign acc_out = accumulator;

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            accumulator   <= '0;
            vector_output <= '0;
        end else if (ser_load_acc) begin
            accumulator   <= ser_res_acc;
        end else if (ser_load_out) begin
            vector_output <= ser_res_out;
        end else if (pe_inst_valid) begin
            // CLR
            if (pe_inst.opcode == `PE_CLR_OPCODE && pe_inst.value == `PE_CLR_VALUE) begin 
                accumulator <= '0;
                vector_output <= '0;
            end
            // PASS 
            else if (pe_inst.opcode ==  `PE_PASS_OPCODE && pe_inst.value == `PE_PASS_VALUE) begin
                if (pe_inst.mode == `MODE_INT32) begin
                    accumulator <= $signed(vector_input);
                end else if (pe_inst.mode == `MODE_INT16) begin 
                    accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= $signed(vector_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH/2]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= $signed(vector_input[`PE_INPUT_BITWIDTH/2-1:0]);
                end else if (pe_inst.mode == `MODE_INT8) begin 
                    accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= $signed(vector_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH*3/4]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= $signed(vector_input[`PE_INPUT_BITWIDTH*3/4-1:`PE_INPUT_BITWIDTH/2]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= $signed(vector_input[`PE_INPUT_BITWIDTH/2-1:`PE_INPUT_BITWIDTH/4]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= $signed(vector_input[`PE_INPUT_BITWIDTH/4-1:0]);
                end
            end
            // MAC
            else if (pe_inst.opcode == `PE_MAC_OPCODE && pe_inst.value == `PE_MAC_VALUE) begin
                if (pe_inst.mode == `MODE_INT32) begin 
                    accumulator <= $signed(accumulator) + $signed(vector_input) * $signed(matrix_input);
                end else if (pe_inst.mode == `MODE_INT16) begin 
                    accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2]) + $signed(vector_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH/2]) * $signed(matrix_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH/2]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0]) + $signed(vector_input[`PE_INPUT_BITWIDTH/2-1:0]) * $signed(matrix_input[`PE_INPUT_BITWIDTH/2-1:0]);
                end else if (pe_inst.mode == `MODE_INT8) begin 
                    accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4]) + $signed(vector_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH*3/4]) * $signed(matrix_input[`PE_INPUT_BITWIDTH-1:`PE_INPUT_BITWIDTH*3/4]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2]) + $signed(vector_input[`PE_INPUT_BITWIDTH*3/4-1:`PE_INPUT_BITWIDTH/2]) * $signed(matrix_input[`PE_INPUT_BITWIDTH*3/4-1:`PE_INPUT_BITWIDTH/2]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4]) + $signed(vector_input[`PE_INPUT_BITWIDTH/2-1:`PE_INPUT_BITWIDTH/4]) * $signed(matrix_input[`PE_INPUT_BITWIDTH/2-1:`PE_INPUT_BITWIDTH/4]);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0]) + $signed(vector_input[`PE_INPUT_BITWIDTH/4-1:0]) * $signed(matrix_input[`PE_INPUT_BITWIDTH/4-1:0]);
                end
            end
        end
    end

endmodule

module rare_unit #(parameter SW = 3) (
    input wire clk,
    input wire rst_n,
    input logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_in,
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

    wire is8  = (mode == `MODE_INT8);
    wire is16 = (mode == `MODE_INT16);
    wire [4:0] rnd_k = shift - 5'd1;

    logic [63:0] acc_u, shifted, fill_v, sgn_v, low_v, q1, qv, stk_all, a_val;
    logic [3:0]  inc_v, a_inc;
    logic [31:0] clamp_v;
    integer      bi;

    always_comb begin
        acc_u   = acc_in;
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
            r_valid <= in_valid;
            r_slot  <= in_slot;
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
    input logic         pe_inst_valid,
    input pe_inst_t     ser_inst,
    input logic         ser_valid,
    input logic [SW-1:0] ser_slot,
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [NP*`PE_INPUT_BITWIDTH-1:0] matrix_input,
    output logic [NP*`PE_OUTPUT_BITWIDTH-1:0] vector_output
);

    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_out [0:NP-1];
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] acc_sel;
    logic load_out, load_acc;
    logic [SW-1:0] out_slot;
    logic [`PE_OUTPUT_BITWIDTH-1:0] res_out;
    logic [`PE_ACCUMULATION_BITWIDTH-1:0] res_acc;

    always_comb begin
        acc_sel = '0;
        for (int j = 0; j < NP; j = j + 1) begin
            if (ser_slot == j) acc_sel = acc_out[j];
        end
    end

    rare_unit #(.SW(SW)) u_unit (
        .clk(clk),
        .rst_n(rst_n),
        .acc_in(acc_sel),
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
        pe_lite u_pe (
            .clk(clk),
            .rst_n(rst_n),
            .pe_inst(pe_inst),
            .pe_inst_valid(pe_inst_valid),
            .vector_input(vector_input),
            .matrix_input(matrix_input[j*`PE_INPUT_BITWIDTH +: `PE_INPUT_BITWIDTH]),
            .vector_output(vector_output[j*`PE_OUTPUT_BITWIDTH +: `PE_OUTPUT_BITWIDTH]),
            .acc_out(acc_out[j]),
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
    output logic         busy
);

    typedef enum logic [2:0] {Q_PASS, Q_ISSUE_E, Q_RUN, Q_ISSUE_W, Q_NEXT} q_t;
    q_t st;
    logic [`CONTROLLER_COUNT_BITWIDTH-1:0] j;
    logic [$clog2(K+2)-1:0] ph;

    wire is_ser = inst_valid && ((inst.pe_instruction.opcode == `PE_RND_OPCODE) ||
                                 ((inst.pe_instruction.opcode == `PE_OUT_OPCODE) && (inst.pe_instruction.value == `PE_OUT_VALUE)));
    wire is_wr  = (inst.buf_instruction.opcode == `BUF_WRITE);
    wire last   = (j == inst.count);

    logic [`BUF_MEMA_OFFSET_BITWIDTH-1:0] ma;
    logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0] mb;

    always_comb begin
        ma = inst.buf_instruction.mema_offset + (inst.mema_inc * j);
        mb = inst.buf_instruction.memb_offset + (inst.memb_inc * j);

        inst_c       = inst;
        inst_valid_c = inst_valid & ~is_ser & (st == Q_PASS);
        advance_imem = (st == Q_PASS) ? (ctrl_begins & ~is_ser) : ((st == Q_NEXT) & last);

        if (st == Q_ISSUE_E || st == Q_ISSUE_W) begin
            inst_c.buf_instruction.mema_offset = ma;
            inst_c.buf_instruction.memb_offset = mb;
            inst_c.pe_instruction.opcode       = `PE_NOP_OPCODE;
            inst_c.pe_instruction.value        = `PE_NOP_VALUE;
            inst_c.count                       = '0;
            inst_c.mema_inc                    = '0;
            inst_c.memb_inc                    = '0;
            inst_valid_c                       = 1'b1;
            if (st == Q_ISSUE_E && is_wr) inst_c.buf_instruction.opcode = `BUF_NOP;
        end
    end

    assign ser_valid = (st == Q_RUN) && (ph < K);
    assign ser_slot  = ph[SW-1:0];
    assign busy      = (st != Q_PASS);

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            st <= Q_PASS;
            j  <= '0;
            ph <= '0;
        end else begin
            case (st)
                Q_PASS: begin
                    if (is_ser) begin
                        st <= Q_ISSUE_E;
                        j  <= '0;
                    end
                end
                Q_ISSUE_E: begin
                    if (ctrl_begins) begin
                        st <= Q_RUN;
                        ph <= '0;
                    end
                end
                Q_RUN: begin
                    if (ph == K + 1) begin
                        st <= is_wr ? Q_ISSUE_W : Q_NEXT;
                        ph <= '0;
                    end else begin
                        ph <= ph + 1'b1;
                    end
                end
                Q_ISSUE_W: begin
                    if (ctrl_begins) st <= Q_NEXT;
                end
                Q_NEXT: begin
                    if (last) begin
                        st <= Q_PASS;
                        j  <= '0;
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
        .busy(ser_busy)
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
            .pe_inst_valid(pe_inst_valid_c),
            .ser_inst(inst.pe_instruction),
            .ser_valid(ser_valid),
            .ser_slot(ser_slot),
            .vector_input(vector_data),
            .matrix_input(matrix_data[c*K*`PE_INPUT_BITWIDTH +: NP*`PE_INPUT_BITWIDTH]),
            .vector_output(output_data[c*K*`PE_OUTPUT_BITWIDTH +: NP*`PE_OUTPUT_BITWIDTH])
        );
    end
    // END IMPLEMENTATION

endmodule
