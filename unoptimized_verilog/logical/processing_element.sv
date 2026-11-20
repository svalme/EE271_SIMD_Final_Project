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
    function automatic logic signed [`PE_ACCUMULATION_BITWIDTH-1:0] rnd_half_even(
        input logic signed [`PE_ACCUMULATION_BITWIDTH-1:0] a,
        input logic        [4:0]                           s
    );
        logic signed [`PE_ACCUMULATION_BITWIDTH-1:0] q;
        logic        [`PE_ACCUMULATION_BITWIDTH-1:0] r, half;
        if (s == 0) return a;
        q          = a >>> s;                                        // floor(a / 2^s)
        r          = a & ~({`PE_ACCUMULATION_BITWIDTH{1'b1}} << s);  // low s bits = remainder
        half       = '0;
        half[s-1]  = 1'b1;                                           // 2^(s-1)
        if (r > half || (r == half && q[0]))                         // above half, or a tie with q odd
            return q + 1;
        return q;
    endfunction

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
                    accumulator <= rnd_half_even(accumulator, pe_inst.value);
                end else if (pe_inst.mode == `MODE_INT16) begin
                    accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2] <= rnd_half_even($signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH/2]), pe_inst.value);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0] <= rnd_half_even($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:0]), pe_inst.value);
                end else if (pe_inst.mode == `MODE_INT8) begin
                    accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4] <= rnd_half_even($signed(accumulator[`PE_ACCUMULATION_BITWIDTH-1:`PE_ACCUMULATION_BITWIDTH*3/4]), pe_inst.value);
                    accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2] <= rnd_half_even($signed(accumulator[`PE_ACCUMULATION_BITWIDTH*3/4-1:`PE_ACCUMULATION_BITWIDTH/2]), pe_inst.value);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4] <= rnd_half_even($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/2-1:`PE_ACCUMULATION_BITWIDTH/4]), pe_inst.value);
                    accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0] <= rnd_half_even($signed(accumulator[`PE_ACCUMULATION_BITWIDTH/4-1:0]), pe_inst.value);
                end
            end
        end
    end
    // END IMPLEMENTATION

endmodule
