`include "defines.sv"

module processing_element(

    // Clock and Reset Inputs
    input wire clk,
    input wire rst_n,

    // Input Instruction
    input pe_inst_t     pe_inst,
    input logic         pe_inst_valid,

    // Input Operands
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [`PE_INPUT_BITWIDTH-1:0] matrix_input,

    // Output Operand
    output logic [`PE_OUTPUT_BITWIDTH-1:0] vector_output


);

    // START IMPLEMENTATION
    logic signed [`PE_ACCUMULATION_BITWIDTH-1:0] accumulator;

    always_ff @(posedge clk, negedge rst_n) begin
        // case - reset
        if (!rst_n) begin 
            accumulator <= '0; 
            vector_output <= '0;
        // normal operations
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
            // OUT
            else if (pe_inst.opcode == `PE_OUT_OPCODE && pe_inst.value == `PE_OUT_VALUE) begin
                if (pe_inst.mode == `MODE_INT32) begin
                    if ($signed(accumulator) > 64'sd2147483647) begin
                        vector_output <= 64'sd2147483647;
                    end else if ($signed(accumulator) < -64'sd2147483648) begin
                        vector_output <= -64'sd2147483648;
                    end else begin
                        vector_output <= $signed(accumulator);
                    end
                end else if (pe_inst.mode == `MODE_INT16) begin 
                    // upper lane
                    if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2]) > 32'sd32767) begin
                        vector_output[`PE_OUTPUT_BITWIDTH-1:`PE_OUTPUT_BITWIDTH/2] <= 32'sd32767;
                    end else if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2]) < -32'sd32768) begin
                        vector_output[`PE_OUTPUT_BITWIDTH-1:`PE_OUTPUT_BITWIDTH/2] <= -32'sd32768;
                    end else begin
                        vector_output[`PE_OUTPUT_BITWIDTH-1:`PE_OUTPUT_BITWIDTH/2] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2]);
                    end
                    // lower lane
                    if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0]) > 32'sd32767) begin
                        vector_output[`PE_OUTPUT_BITWIDTH/2-1:0] <= 32'sd32767;
                    end else if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0]) < -32'sd32768) begin
                        vector_output[`PE_OUTPUT_BITWIDTH/2-1:0] <= -32'sd32768;
                    end else begin
                        vector_output[`PE_OUTPUT_BITWIDTH/2-1:0] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0]);
                    end
                end else if (pe_inst.mode == `MODE_INT8) begin
                    // upper lane
                    if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4]) > 16'sd127) begin
                        vector_output[`PE_OUTPUT_BITWIDTH-1:`PE_OUTPUT_BITWIDTH*3/4] <= 16'sd127;
                    end else if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4]) < -16'sd128) begin 
                        vector_output[`PE_OUTPUT_BITWIDTH-1:`PE_OUTPUT_BITWIDTH*3/4] <= -16'sd128;
                    end else begin
                        vector_output[`PE_OUTPUT_BITWIDTH-1:`PE_OUTPUT_BITWIDTH*3/4] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4]);
                    end
                    // lane three
                    if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2]) > 16'sd127) begin
                        vector_output[`PE_OUTPUT_BITWIDTH*3/4-1:`PE_OUTPUT_BITWIDTH/2] <= 16'sd127;
                    end else if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2]) < -16'sd128) begin 
                        vector_output[`PE_OUTPUT_BITWIDTH*3/4-1:`PE_OUTPUT_BITWIDTH/2] <= -16'sd128;
                    end else begin
                        vector_output[`PE_OUTPUT_BITWIDTH*3/4-1:`PE_OUTPUT_BITWIDTH/2] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2]);
                    end
                    // lane two
                    if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4]) > 16'sd127) begin
                        vector_output[`PE_OUTPUT_BITWIDTH/2-1:`PE_OUTPUT_BITWIDTH/4] <= 16'sd127;
                    end else if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4]) < -16'sd128) begin 
                        vector_output[`PE_OUTPUT_BITWIDTH/2-1:`PE_OUTPUT_BITWIDTH/4] <= -16'sd128;
                    end else begin
                        vector_output[`PE_OUTPUT_BITWIDTH/2-1:`PE_OUTPUT_BITWIDTH/4] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4]);
                    end
                    // lower lane
                    if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0]) > 16'sd127) begin
                        vector_output[`PE_OUTPUT_BITWIDTH/4-1:0] <= 16'sd127;
                    end else if ($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0]) < -16'sd128) begin 
                        vector_output[`PE_OUTPUT_BITWIDTH/4-1:0] <= -16'sd128;
                    end else begin
                        vector_output[`PE_OUTPUT_BITWIDTH/4-1:0] <= $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0]);
                    end     
                end
            end
            // RND
            else if (pe_inst.opcode == `PE_RND_OPCODE) begin 
                if (pe_inst.mode == `MODE_INT32) begin 
                    logic signed [63:0] d;
                    logic signed [63:0] q;
                    logic signed [63:0] r;

                    q = $signed(accumulator) >>> pe_inst.value;
                    d = 64'sd1 << pe_inst.value;
                    r = $signed(accumulator) - q * d;
                    if (2 * r < d) begin
                        accumulator <= q;
                    end else if (2 * r > d) begin
                        accumulator <= q + 1;
                    end else begin
                        if (q % 2 == 0) begin
                            accumulator <= q;
                        end else begin
                            accumulator <= q + 1;
                        end
                    end
                end else if (pe_inst.mode == `MODE_INT16) begin
                    logic signed [63:0] d;
                    logic signed [31:0] q1, q2;
                    logic signed [63:0] r1, r2;

                    // upper lane
                    d = 64'sd1 << pe_inst.value;
                    q1 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2]) >>> pe_inst.value;
                    r1 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2]) - q1 * d;
                    if (2 * r1 < d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= q1;
                    end else if (2 * r1 > d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= q1 + 1;
                    end else begin
                        if (q1 % 2 == 0) begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= q1;
                        end else begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= q1 + 1;
                        end
                    end
                    // lower lane
                    q2 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0]) >>> pe_inst.value;
                    r2 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0]) - q2 * d;
                    if (2 * r2 < d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= q2;
                    end else if (2 * r2 > d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= q2 + 1;
                    end else begin
                        if (q2 % 2 == 0) begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= q2;
                        end else begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= q2 + 1;
                        end
                    end
                end else if (pe_inst.mode == `MODE_INT8) begin
                    logic signed [63:0] d;
                    logic signed [15:0] q1, q2, q3, q4;
                    logic signed [63:0] r1, r2, r3, r4;

                    // upper lane
                    d = 64'sd1 << pe_inst.value;
                    q1 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4]) >>> pe_inst.value;
                    r1 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4]) - q1 * d;
                    if (2 * r1 < d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= q1;
                    end else if (2 * r1 > d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= q1 + 1;
                    end else begin
                        if (q1 % 2 == 0) begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= q1;
                        end else begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= q1 + 1;
                        end
                    end
                    // lane three
                    q2 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2]) >>> pe_inst.value;
                    r2 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2]) - q2 * d;
                    if (2 * r2 < d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= q2;
                    end else if (2 * r2 > d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= q2 + 1;
                    end else begin
                        if (q2 % 2 == 0) begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= q2;
                        end else begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= q2 + 1;
                        end
                    end
                    // lane two
                    q3 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4]) >>> pe_inst.value;
                    r3 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4]) - q3 * d;
                    if (2 * r3 < d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= q3;
                    end else if (2 * r3 > d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= q3 + 1;
                    end else begin
                        if (q3 % 2 == 0) begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= q3;
                        end else begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= q3 + 1;
                        end
                    end
                    // lower lane
                    q4 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0]) >>> pe_inst.value;
                    r4 = $signed(accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0]) - q4 * d;
                    if (2 * r4 < d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= q4;
                    end else if (2 * r4 > d) begin
                        accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= q4 + 1;
                    end else begin
                        if (q4 % 2 == 0) begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= q4;
                        end else begin
                            accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= q4 + 1;
                        end
                    end
                end
            end
        end
    end
    // END IMPLEMENTATION

endmodule
