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

    wire is8  = (pe_inst.mode == `MODE_INT8);
    wire is16 = (pe_inst.mode == `MODE_INT16);
    wire is32 = (pe_inst.mode == `MODE_INT32);

    wire [31:0] x = vector_input;
    wire [31:0] y = matrix_input;

    logic signed [16:0] xa0, ya0, xa1, ya1, xa2, ya2, xa3, ya3;

    always_comb begin
        xa0 = is8 ? {{9{x[7]}}, x[7:0]}   : is16 ? {x[15], x[15:0]} : {1'b0, x[15:0]};
        ya0 = is8 ? {{9{y[7]}}, y[7:0]}   : is16 ? {y[15], y[15:0]} : {1'b0, y[15:0]};

        xa1 = is8 ? {{9{x[15]}}, x[15:8]} : is16 ? 17'sd0 : {x[31], x[31:16]};
        ya1 = is8 ? {{9{y[15]}}, y[15:8]} : is16 ? 17'sd0 : {1'b0, y[15:0]};

        xa2 = is8 ? {{9{x[23]}}, x[23:16]} : is16 ? 17'sd0 : {1'b0, x[15:0]};
        ya2 = is8 ? {{9{y[23]}}, y[23:16]} : is16 ? 17'sd0 : {y[31], y[31:16]};

        xa3 = is8 ? {{9{x[31]}}, x[31:24]} : {x[31], x[31:16]};
        ya3 = is8 ? {{9{y[31]}}, y[31:24]} : {y[31], y[31:16]};
    end

    logic signed [33:0] p0, p1, p2, p3;
    assign p0 = xa0 * ya0;
    assign p1 = xa1 * ya1;
    assign p2 = xa2 * ya2;
    assign p3 = xa3 * ya3;

    logic [63:0] t32, t16, t8, addend, hmask, acc_next;

    always_comb begin
        t32 = {{30{p0[33]}}, p0}
            + ({{30{p1[33]}}, p1} << 16)
            + ({{30{p2[33]}}, p2} << 16)
            + ({{30{p3[33]}}, p3} << 32);
        t16 = {p3[31:0], p0[31:0]};
        t8  = {p3[15:0], p2[15:0], p1[15:0], p0[15:0]};
        addend = is8 ? t8 : is16 ? t16 : t32;
        hmask  = is8 ? 64'h8000_8000_8000_8000 : is16 ? 64'h8000_0000_8000_0000 : 64'h8000_0000_0000_0000;
        acc_next = ((accumulator & ~hmask) + (addend & ~hmask)) ^ ((accumulator ^ addend) & hmask);
    end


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
                accumulator <= acc_next;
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
