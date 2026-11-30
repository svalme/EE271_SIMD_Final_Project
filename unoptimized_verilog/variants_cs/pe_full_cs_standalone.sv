`include "defines.sv"

// Carry-save accumulator experiment (single-PE flow). The accumulator is kept as two vectors, sum S and carry C, with
// acc value = S + C (lane-wise modulo the lane width, carries killed at the lane boundaries of the current mode).
// A MAC is one 3:2 compression of (S, C, product): no carry-propagate add in the loop. The resolve adder (S + C) is NOT inside the PE:
// the PE exports S and C (acc_s_out, acc_c_out); in a cluster the resolution is done once per cluster.
// NOTE: a mode change between accumulating instructions needs a resolve with the old mode first (not handled here; see carry-save-design.md).
module processing_element (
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
