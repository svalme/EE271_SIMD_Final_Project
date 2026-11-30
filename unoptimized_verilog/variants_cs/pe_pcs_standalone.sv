`include "defines.sv"

// Standalone copy of the partial carry-save pe_lite_cs (same module name and ports as v3) for the single-PE flow.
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
    // Partial carry-save accumulator ("block carry-save").
    // The accumulator is a sum vector S plus ONE carry bit per CB-bit block (the carry INTO that block),
    // instead of a full 64-bit carry vector. value = S + sum_k cb[k] * 2^(k*CB), lane-wise, with carries
    // dropped at the lane boundaries of the mode the state was built in (16/32/48 for INT8, 32 for INT16).
    // A MAC is one CB-bit add per block (S_k + P_k + cb[k]); the block carry-out is stored as the carry
    // into the next block. The exported carry vector (acc_c_out) has bits only at block starts, so the
    // shared unit's S + C resolve is unchanged. Flops per PE: 64 + (64/CB - 1) + 32 instead of 64 + 64 + 32.
    localparam int AW = `PE_ACCUMULATION_BITWIDTH;
    localparam int CB = 4;                       // carry block size in bits (must divide 16)
    localparam int NB = AW / CB;                 // number of blocks

    logic [AW-1:0]   acc_s;
    logic [NB-1:1]   acc_cb;                     // acc_cb[k] = stored carry into block k (block 0 never has one)

    always_comb begin
        acc_c_out = '0;
        for (int k = 1; k < NB; k++) acc_c_out[k*CB] = acc_cb[k];
    end
    assign acc_s_out = acc_s;

    // per-mode products (same expressions as the original MAC), assembled into one 64-bit addend
    wire is8  = pe_inst_is8;
    wire is16 = pe_inst_is16;
    wire is32 = pe_inst_is32;

    logic [AW-1:0] p32, p16, p8, prod;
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

    // a carry into bit position 16 / 32 / 48 is dropped where that position is a lane boundary of the mode
    logic [AW-1:0] keep;
    assign keep = ~{15'b0, is8, 15'b0, (is8 | is16), 15'b0, is8, 16'b0};

    // block adds: {cout, s} = S_k + P_k + cb[k]
    logic [AW-1:0] mac_s;
    logic [NB-1:1] mac_cb;
    always_comb begin
        for (int k = 0; k < NB; k++) begin
            logic [CB:0] t;
            t = {1'b0, acc_s[k*CB +: CB]} + {1'b0, prod[k*CB +: CB]} + ((k == 0) ? 1'b0 : acc_cb[k]);
            mac_s[k*CB +: CB] = t[CB-1:0];
            if (k < NB - 1) mac_cb[k+1] = t[CB] & keep[(k+1)*CB];
        end
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            acc_s         <= '0;
            acc_cb        <= '0;
            vector_output <= '0;
        end else if (ser_load_acc) begin
            acc_s         <= ser_res_acc;
            acc_cb        <= '0;
        end else if (ser_load_out) begin
            vector_output <= ser_res_out;
        end else if (pe_inst_valid) begin
            // CLR
            if (pe_inst_clr) begin
                acc_s <= '0;
                acc_cb <= '0;
                vector_output <= '0;
            end
            // PASS
            else if (pe_inst_pass) begin
                acc_cb <= '0;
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
            // MAC (block carry-save)
            else if (pe_inst_mac && (is8 | is16 | is32)) begin
                acc_s  <= mac_s;
                acc_cb <= mac_cb;
            end
        end
    end

endmodule
