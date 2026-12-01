`timescale 1ns/1ps
`include "defines.sv"

// Drive late rare strobes independently of normal control to test priorities
// even for overlaps that the system sequencer normally prevents.
module tb_pe_e;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic valid, valid_q;
    logic [2:0] mode, op, mode_q, op_q;
    cs_e_control_t decoded, control_q;
    logic [31:0] vector_input, matrix_input, rare_out, got_out, want_out;
    logic [63:0] rare_s, rare_c, got_s, got_c, want_s, want_c;
    logic load_acc, load_out;
    int checked;
    logic [31:0] rng = 32'h612a04d7;
    function automatic logic [31:0] random_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) {valid_q, mode_q, op_q} <= '0;
        else        {valid_q, mode_q, op_q} <= {valid, mode, op};

    cs_e_decode u_decode(valid, mode, op, decoded);
    cs_e_control_bank u_bank(clk, rst_n, decoded, control_q);
    pe_nwb_e dut (
        .clk(clk), .rst_n(rst_n), .ctrl(control_q), .vector_input(vector_input), .matrix_input(matrix_input),
        .vector_output(got_out), .acc_s_out(got_s), .acc_c_out(got_c), .ser_load_out(load_out),
        .ser_load_acc(load_acc), .ser_res_out(rare_out), .ser_res_acc(rare_s), .ser_res_acc_c(rare_c)
    );
    pe_lite_cs ref_pe (
        .clk(clk), .rst_n(rst_n), .pe_inst('0), .pe_inst_valid(valid_q),
        .pe_inst_is8(mode_q[0]), .pe_inst_is16(mode_q[1]), .pe_inst_is32(mode_q[2]),
        .pe_inst_mac(op_q[0]), .pe_inst_clr(op_q[1]), .pe_inst_pass(op_q[2]),
        .vector_input(vector_input), .matrix_input(matrix_input), .vector_output(want_out),
        .acc_s_out(want_s), .acc_c_out(want_c), .ser_load_out(load_out),
        .ser_load_acc(load_acc), .ser_res_out(rare_out), .ser_res_acc(rare_s), .ser_res_acc_c(rare_c)
    );

    always @(negedge clk) if (rst_n) begin
        if ({got_s, got_c, got_out} !== {want_s, want_c, want_out})
            $fatal(1, "PE mismatch after %0d cycles", checked);
        checked++;
    end

    task automatic drive(input int m, o, rare, input bit v, edge_operands);
        @(negedge clk);
        #1;
        mode = m == 3 ? 3'b0 : 3'b001 << m;
        op = 3'(o);
        valid = v;
        {load_acc, load_out} = 2'(rare);
        vector_input = edge_operands ? 32'h80808080 : random_word();
        matrix_input = edge_operands ? 32'hffffffff : random_word();
        rare_s = edge_operands ? '1 : {random_word(), random_word()};
        rare_c = {random_word(), random_word()};
        rare_out = random_word();
    endtask

    initial begin
        repeat (2) @(negedge clk);
        #1 rst_n = 1;
        for (int m = 0; m < 4; m++)
            for (int o = 0; o < 8; o++)
                for (int r = 0; r < 4; r++)
                    for (int v = 0; v < 2; v++) drive(m, o, r, 1'(v), 1);
        for (int i = 0; i < 2048; i++) begin
            drive(int'(random_word() % 4), int'(random_word() % 8),
                  int'(random_word() % 4), 1'(random_word()), 0);
            if (i == 1023) begin
                rst_n = 0;
                repeat (2) @(negedge clk);
                #1 rst_n = 1;
            end
        end
        repeat (3) @(negedge clk);
        #1 $display("PASS E PE priority and carry state: %0d compared cycles", checked);
        $finish;
    end
endmodule
