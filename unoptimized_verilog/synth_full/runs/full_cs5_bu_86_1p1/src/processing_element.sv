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

    logic        rnd_b;
    logic [1:0]  rnd_mode_q;
    logic [3:0]  rnd_inc_q;

    wire is8  = (pe_inst.mode == `MODE_INT8);
    wire is16 = (pe_inst.mode == `MODE_INT16);
    wire [4:0] rnd_k = pe_inst.value - 5'd1;

    logic [63:0] acc_u, shifted, fill_v, sgn_v, low_v, q1, qv, stk_all, addend_b, hmask_b, acc_after_inc;
    logic [3:0]  inc_v;
    integer      bi;

    always_comb begin
        acc_u   = accumulator;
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

        addend_b    = 64'b0;
        addend_b[0] = rnd_inc_q[0];
        if (rnd_mode_q == `MODE_INT8) begin
            addend_b[16] = rnd_inc_q[1];
            addend_b[32] = rnd_inc_q[2];
            addend_b[48] = rnd_inc_q[3];
            hmask_b      = 64'h8000_8000_8000_8000;
        end else if (rnd_mode_q == `MODE_INT16) begin
            addend_b[32] = rnd_inc_q[1];
            hmask_b      = 64'h8000_0000_8000_0000;
        end else begin
            hmask_b      = 64'h8000_0000_0000_0000;
        end
        acc_after_inc = ((acc_u & ~hmask_b) + (addend_b & ~hmask_b)) ^ ((acc_u ^ addend_b) & hmask_b);
    end


    always_ff @(posedge clk, negedge rst_n) begin
        // case - reset
        if (!rst_n) begin 
            accumulator <= '0; 
            vector_output <= '0;
            rnd_b <= 1'b0;
            rnd_inc_q <= '0;
            rnd_mode_q <= '0;
        // normal operations
        end else if (rnd_b) begin
            accumulator <= acc_after_inc;
            rnd_b       <= 1'b0;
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
                if (pe_inst.value != 5'd0) begin
                    accumulator <= qv;
                    rnd_inc_q   <= inc_v;
                    rnd_mode_q  <= pe_inst.mode;
                    rnd_b       <= 1'b1;
                end
            end
        end
    end
    // END IMPLEMENTATION

endmodule
