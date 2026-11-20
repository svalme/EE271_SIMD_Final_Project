`define BCHK_MEM2 dut.u_buffer.u_output_mem

    integer bchk_cyc    = 0;
    integer bchk_errors = 0;
    integer bchk_reads  = 0;
    integer bchk_writes = 0;
    integer bchk_i;

    logic                      bchk_have_pending = 1'b0;
    logic                      bchk_have_exp     = 1'b0;
    logic [`MEM0_BITWIDTH-1:0] bchk_pend_mat;
    logic [`MEM0_BITWIDTH-1:0] bchk_exp_mat;
    logic [`MEM1_BITWIDTH-1:0] bchk_pend_vec;
    logic [`MEM1_BITWIDTH-1:0] bchk_exp_vec;
    logic [`MEM2_BITWIDTH-1:0] bchk_shadow [0:`MEM2_DEPTH-1];

    initial begin
        for (bchk_i = 0; bchk_i < `MEM2_DEPTH; bchk_i = bchk_i + 1) bchk_shadow[bchk_i] = '0;
    end

    task bchk_error(input string msg);
        bchk_errors = bchk_errors + 1;
        if (bchk_errors <= 10) $display("[%0t] BUFFER CHECK ERROR (cycle %0d): %s", $time, bchk_cyc, msg);
    endtask

    function automatic logic [`MEM1_BITWIDTH-1:0] bchk_vector(
        input logic [`BUF_MODE_BITWIDTH-1:0]        mode,
        input logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0] memb
    );
        integer width;
        integer lanes;
        integer shift;
        integer idx;
        integer j;
        logic [`MEM1_BITWIDTH-1:0] word;
        logic [`MEM1_BITWIDTH-1:0] chunk;
        logic [`MEM1_BITWIDTH-1:0] result;
        begin
            width  = 8 << mode;
            lanes  = `MEM1_BITWIDTH / width;
            shift  = $clog2(lanes);
            word   = `MEM1.data[memb >> shift];
            idx    = memb & (lanes - 1);
            chunk  = (word >> (idx * width)) & ((64'd1 << width) - 64'd1);
            result = '0;
            for (j = 0; j < lanes; j = j + 1) result = result | (chunk << (j * width));
            return result;
        end
    endfunction

    always @(negedge clk) begin
        #1;
        if (rst_n === 1'b1) begin
            if (bchk_have_pending) begin
                bchk_exp_mat      = bchk_pend_mat;
                bchk_exp_vec      = bchk_pend_vec;
                bchk_have_exp     = 1'b1;
                bchk_have_pending = 1'b0;
            end

            if (bchk_have_exp) begin
                if (dut.matrix_data !== bchk_exp_mat) bchk_error($sformatf("matrix_data %h, expected %h", dut.matrix_data, bchk_exp_mat));
                if (dut.vector_data !== bchk_exp_vec) bchk_error($sformatf("vector_data %h, expected %h", dut.vector_data, bchk_exp_vec));
            end

            if (dut.buf_inst_valid === 1'b1 && dut.buf_inst.opcode == `BUF_READ) begin
                bchk_pend_mat     = `MEM0.data[dut.buf_inst.mema_offset];
                bchk_pend_vec     = bchk_vector(dut.buf_inst.mode, dut.buf_inst.memb_offset);
                bchk_have_pending = 1'b1;
                bchk_reads        = bchk_reads + 1;
            end

            if (dut.buf_inst_valid === 1'b1 && dut.buf_inst.opcode == `BUF_WRITE) begin
                bchk_shadow[dut.buf_inst.mema_offset] = dut.u_buffer.output_data;
                bchk_writes = bchk_writes + 1;
                if (dut.u_buffer.write_control_n !== 1'b0) bchk_error("mem2 write enable not asserted on a WRITE");
            end else if (dut.u_buffer.write_control_n !== 1'b1) begin
                bchk_error("mem2 write enable asserted without a WRITE");
            end
        end
        bchk_cyc = bchk_cyc + 1;
    end

    task bchk_report();
        for (bchk_i = 0; bchk_i < `MEM2_DEPTH; bchk_i = bchk_i + 1) begin
            if (`BCHK_MEM2.data[bchk_i] !== bchk_shadow[bchk_i]) begin
                bchk_error($sformatf("mem2[%0d] is %h, expected %h", bchk_i, `BCHK_MEM2.data[bchk_i], bchk_shadow[bchk_i]));
            end
        end
        if (bchk_reads + bchk_writes == 0) bchk_error("no READ or WRITE instructions were observed");
        if (bchk_errors == 0) $display("BUFFER CHECK PASSED (%0d reads, %0d writes, %0d cycles).", bchk_reads, bchk_writes, bchk_cyc);
        else                  $display("BUFFER CHECK FAILED with %0d errors.", bchk_errors);
    endtask
