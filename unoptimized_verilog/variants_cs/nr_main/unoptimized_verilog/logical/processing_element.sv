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

    // Native-width multiplier reuse. Fixed 32-bit packed input / 64-bit accumulator.
    // M0 serves lane 0 in every mode; M1 serves lane 1 in INT16/INT8.
    // M2/M3 serve lanes 2/3 in INT8. No INT32 partial-product reconstruction.
    logic signed [31:0] a0, b0;
    logic signed [15:0] a1, b1;
    logic signed [7:0]  a2, b2, a3, b3;
    logic signed [63:0] p0;
    logic signed [31:0] p1;
    logic signed [15:0] p2, p3;

    always_comb begin
        a0 = '0; b0 = '0;
        a1 = '0; b1 = '0;
        a2 = '0; b2 = '0;
        a3 = '0; b3 = '0;
        case (pe_inst.mode)
            `MODE_INT32: begin
                a0 = vector_input;
                b0 = matrix_input;
            end
            `MODE_INT16: begin
                a0 = {{16{vector_input[15]}}, vector_input[15:0]};
                b0 = {{16{matrix_input[15]}}, matrix_input[15:0]};
                a1 = vector_input[31:16];
                b1 = matrix_input[31:16];
            end
            `MODE_INT8: begin
                a0 = {{24{vector_input[7]}}, vector_input[7:0]};
                b0 = {{24{matrix_input[7]}}, matrix_input[7:0]};
                a1 = {{8{vector_input[15]}}, vector_input[15:8]};
                b1 = {{8{matrix_input[15]}}, matrix_input[15:8]};
                a2 = vector_input[23:16];
                b2 = matrix_input[23:16];
                a3 = vector_input[31:24];
                b3 = matrix_input[31:24];
            end
            default: begin end
        endcase
    end

    assign p0 = a0 * b0;
    assign p1 = a1 * b1;
    assign p2 = a2 * b2;
    assign p3 = a3 * b3;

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
            // MAC: independent modulo-width accumulation in each packed lane.
            else if (pe_inst.opcode == `PE_MAC_OPCODE && pe_inst.value == `PE_MAC_VALUE) begin
                if (pe_inst.mode == `MODE_INT32) begin
                    accumulator <= accumulator + p0;
                end else if (pe_inst.mode == `MODE_INT16) begin
                    accumulator[31:0]  <= accumulator[31:0]  + p0[31:0];
                    accumulator[63:32] <= accumulator[63:32] + p1;
                end else if (pe_inst.mode == `MODE_INT8) begin
                    accumulator[15:0]  <= accumulator[15:0]  + p0[15:0];
                    accumulator[31:16] <= accumulator[31:16] + p1[15:0];
                    accumulator[47:32] <= accumulator[47:32] + p2;
                    accumulator[63:48] <= accumulator[63:48] + p3;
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
