`timescale 1ns/1ps
`include "defines.sv"

`ifdef TEST_NWB
`define CS_WRITEBACK_C(cluster) cluster.res_acc_c
`else
`define CS_WRITEBACK_C(cluster) 64'b0
`endif

module tb_system_cs;
    localparam int NC = (`PE_COUNT + 7) / 8;
    logic clk = 0, rst_n = 0;
    logic [`IMEM_ADDR_WIDTH-1:0] instruction_count = 0;
    always #5 clk = ~clk;

    top dut(.*);
    reference_top ref_dut(.*);

    typedef struct packed {
        buf_inst_t inst;
        logic [`MEM2_BITWIDTH-1:0] data;
    } buffer_event;
    buffer_event observed[$], expected[$];
    int seed;
    int cycle, done_dut, done_ref, stalls, wrapped_reads, wrapped_writes;
    bit finished;
    wire complete_dut = dut.u_instruction_memory.program_counter == instruction_count &&
                        !dut.pe_inst_valid && !dut.buf_inst_valid;
    wire complete_ref = ref_dut.u_instruction_memory.program_counter == instruction_count &&
                        !ref_dut.pe_inst_valid && !ref_dut.buf_inst_valid;

    task automatic emit(
        input int op, value, mode, buf_op, ma, mb, count, ia, ib
    );
        instruction_t inst;
        inst = '0;
        inst.pe_instruction = {op[`PE_OPCODE_BITWIDTH-1:0], mode[`PE_MODE_BITWIDTH-1:0],
                               value[`PE_VALUE_BITWIDTH-1:0]};
        inst.buf_instruction = {buf_op[`BUF_OPCODE_BITWIDTH-1:0], mode[`BUF_MODE_BITWIDTH-1:0],
                                ma[`BUF_MEMA_OFFSET_BITWIDTH-1:0], mb[`BUF_MEMB_OFFSET_BITWIDTH-1:0]};
        inst.count = count;
        inst.mema_inc = ia;
        inst.memb_inc = ib;
        dut.u_instruction_memory.u_instruction_memory.data[instruction_count] = inst;
        ref_dut.u_instruction_memory.u_instruction_memory.data[instruction_count] = inst;
        instruction_count++;
    endtask

    // Deterministic across simulators, including the sequence of generated instructions.
    logic [31:0] rng;
    function automatic logic [31:0] random_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    task automatic program_test(input int seed);
        int mode, code, base_a, base_b, beats;
        rng = seed;
        instruction_count = 0;

        // Force active controller stalls and dirty precision transitions.
        for (int m = 0; m < 3; m++) begin
            emit(`PE_CLR_OPCODE, `PE_CLR_VALUE, m, `BUF_NOP, 0, 0, 0, 0, 0);
            emit(`PE_PASS_OPCODE, `PE_PASS_VALUE, m, `BUF_READ, 7, 8, 0, 0, 0);
            emit(`PE_MAC_OPCODE, `PE_MAC_VALUE, m, `BUF_READ, 65534, 65534, 6, 1, 1);
            emit(`PE_MAC_OPCODE, `PE_MAC_VALUE, m, `BUF_READ, 14, 15, 3, 1, 1);
            emit(`PE_RND_OPCODE, 1+m, m, `BUF_READ, 65535, 65535, 2, 1, 1);
            emit(`PE_OUT_OPCODE, `PE_OUT_VALUE, m, `BUF_WRITE, 65535, 65535, 2, 1, 1);
            emit(`PE_MAC_OPCODE, `PE_MAC_VALUE, m, `BUF_READ, 16, 17, 5, 1, 1);
            emit(`PE_MAC_OPCODE, `PE_MAC_VALUE, (m+1)%3, `BUF_READ, 25, 28, 0, 0, 0);
        end
        for (int i = 0; i < 80; i++) begin
            mode = random_word() % 3;
            code = random_word() % 8;
            base_a = (random_word() & 1) ? 65532 : 0;
            base_b = (random_word() & 1) ? 65533 : 0;
            base_a += random_word() % 4;
            base_b += random_word() % 3;
            beats = random_word() % 6;
            case (code)
                0, 1, 2: emit(`PE_MAC_OPCODE, `PE_MAC_VALUE, mode, `BUF_READ, base_a, base_b, beats, 1, 1);
                3: emit(`PE_RND_OPCODE, random_word()%32, mode, `BUF_NOP, base_a, base_b, beats, 1, 1);
                4: emit(`PE_OUT_OPCODE, `PE_OUT_VALUE, mode, `BUF_WRITE, base_a, base_b, beats, 1, 1);
                5: emit(`PE_PASS_OPCODE, `PE_PASS_VALUE, mode, `BUF_READ, base_a, base_b, beats, 0, 0);
                6: emit(`PE_CLR_OPCODE, `PE_CLR_VALUE, mode, `BUF_NOP, 0, 0, 0, 0, 0);
                7: emit(`PE_NOP_OPCODE, `PE_NOP_VALUE, mode, `BUF_WRITE, base_a, base_b, beats, 1, 1);
            endcase
        end
        // Include both a delayed ordinary write and a serialized final write.
        emit(`PE_NOP_OPCODE, `PE_NOP_VALUE, 2, `BUF_WRITE, 6, 0, 0, 0, 0);
        if ($test$plusargs("FINAL_MAC"))
            emit(`PE_MAC_OPCODE, `PE_MAC_VALUE, 2, `BUF_READ, 4, 4, 0, 0, 0);
        else
            emit(`PE_OUT_OPCODE, `PE_OUT_VALUE, 2, `BUF_WRITE, 4, 0, 0, 0, 0);
        for (int i = -8; i < 40; i++) begin
            for (int p = 0; p < `PE_COUNT; p++) begin
                dut.u_buffer.u_matrix_mem.data[16'(i)][p*32+:32] = random_word();
                ref_dut.u_buffer.u_matrix_mem.data[16'(i)][p*32+:32] =
                    dut.u_buffer.u_matrix_mem.data[16'(i)][p*32+:32];
            end
            dut.u_buffer.u_vector_mem.data[14'(i)] = random_word();
            ref_dut.u_buffer.u_vector_mem.data[14'(i)] = dut.u_buffer.u_vector_mem.data[14'(i)];
        end
    endtask

    // Compare ordered memory commands and write payloads, independent of latency.
    always @(posedge clk) begin : monitor
        buffer_event got, want;
        if (!rst_n) begin
            observed.delete();
            expected.delete();
            cycle = 0;
            stalls = 0;
            wrapped_reads = 0;
            wrapped_writes = 0;
            done_dut = 0;
            done_ref = 0;
        end else begin
            cycle++;
            if (dut.inst_valid_c && !dut.inst_exec_begins) stalls++;
            if (dut.buf_inst_valid && dut.buf_inst.opcode != `BUF_NOP) begin
                got.inst = dut.buf_inst;
                got.data = dut.buf_inst.opcode == `BUF_WRITE ? dut.output_data : '0;
                observed.push_back(got);
                if (got.inst.mema_offset == 0 && got.inst.memb_offset == 0) begin
                    if (got.inst.opcode == `BUF_READ) wrapped_reads++;
                    if (got.inst.opcode == `BUF_WRITE) wrapped_writes++;
                end
                if (done_dut) $fatal(1, "Buffer event after completion");
            end
            if (ref_dut.buf_inst_valid && ref_dut.buf_inst.opcode != `BUF_NOP) begin
                want.inst = ref_dut.buf_inst;
                want.data = ref_dut.buf_inst.opcode == `BUF_WRITE ? ref_dut.output_data : '0;
                expected.push_back(want);
            end
            while (observed.size() && expected.size()) begin
                got = observed.pop_front();
                want = expected.pop_front();
                if (got !== want)
                    $fatal(1, "Memory mismatch at cycle %0d, got %h expected %h", cycle, got, want);
            end
            if (complete_dut && !done_dut) done_dut = cycle;
            if (complete_ref && !done_ref) done_ref = cycle;
        end
    end

    for (genvar c = 0; c < NC; c++) begin : verify_cluster
        localparam NP = (c == NC-1) ? `PE_COUNT - 8*c : 8;
        typedef struct packed {
            int slot;
            bit acc;
            logic [127:0] state_value;
        } rare_event;
        rare_event got_q[$], want_q[$];

        // Include raw redundant state for RND/resolve write-back. Ignore slots
        // for which the tail cluster has no PE.
        always @(posedge clk) begin : compare_rare
            rare_event got, want;
            if (!rst_n) begin
                got_q.delete();
                want_q.delete();
            end else begin
                if ((dut.cl[c].u_cluster.load_out || dut.cl[c].u_cluster.load_acc) &&
                    dut.cl[c].u_cluster.out_slot < NP) begin
                    got.slot = dut.cl[c].u_cluster.out_slot;
                    got.acc = dut.cl[c].u_cluster.load_acc;
                    got.state_value = got.acc ?
                        {dut.cl[c].u_cluster.res_acc, `CS_WRITEBACK_C(dut.cl[c].u_cluster)} :
                        128'(dut.cl[c].u_cluster.res_out);
                    got_q.push_back(got);
                    if (complete_dut || done_dut) $fatal(1, "Rare write-back after completion");
                end
                if ((ref_dut.cl[c].u_cluster.load_out || ref_dut.cl[c].u_cluster.load_acc) &&
                    ref_dut.cl[c].u_cluster.out_slot < NP) begin
                    want.slot = ref_dut.cl[c].u_cluster.out_slot;
                    want.acc = ref_dut.cl[c].u_cluster.load_acc;
                    want.state_value = want.acc ?
                        {ref_dut.cl[c].u_cluster.res_acc, `CS_WRITEBACK_C(ref_dut.cl[c].u_cluster)} :
                        128'(ref_dut.cl[c].u_cluster.res_out);
                    want_q.push_back(want);
                end
                while (got_q.size() && want_q.size()) begin
                    got = got_q.pop_front();
                    want = want_q.pop_front();
                    if (got !== want)
                        $fatal(1, "Rare write-back mismatch at cycle %0d, cluster %0d slot %0d", cycle, c, got.slot);
                end
                if (complete_dut && dut.cluster_pe_pending[c])
                    $fatal(1, "PE control still pending at completion");
            end
        end
        always @(posedge finished) begin
            if (got_q.size() != 0 || want_q.size() != 0) $fatal(1, "Unmatched rare write-back");
            for (int p = 0; p < NP; p++)
                if (dut.cl[c].u_cluster.acc_s_out[p] !== ref_dut.cl[c].u_cluster.acc_s_out[p] ||
                    dut.cl[c].u_cluster.acc_c_out[p] !== ref_dut.cl[c].u_cluster.acc_c_out[p])
                    $fatal(1, "Final accumulator mismatch in cluster %0d PE %0d", c, p);
        end
    end

    // Match the staff testbench's edge-based wakeup as well as sampling at
    // clock edges. Once completion rises, it must remain asserted.
    always @(posedge complete_dut) if (rst_n) begin
        @(negedge clk);
        if (!complete_dut) $fatal(1, "Transient early completion");
    end

    initial begin
        if (!$value$plusargs("SEED=%d", seed)) seed = 1729;
        program_test(271);
        repeat (3) @(negedge clk);
        rst_n = 1;
        // Interrupt a partially filled rare pipeline, then run a new program.
        wait (dut.ser_valid && dut.ser_slot == 1);
        @(negedge clk);
        rst_n = 0;
        program_test(seed);
        repeat (3) @(negedge clk);
        rst_n = 1;
        wait (done_dut && done_ref);
        repeat (4) @(negedge clk);
        if (observed.size() != 0 || expected.size() != 0) $fatal(1, "Unmatched buffer commands");
        if (stalls == 0 || wrapped_reads == 0 || wrapped_writes == 0) $fatal(1, "Directed coverage missing");
        finished = 1;
        #1;
        $display("PASS seed=%0d PEs=%0d reference=%0d optimized=%0d stalls=%0d wrapped_reads=%0d wrapped_writes=%0d",
                 seed, `PE_COUNT, done_ref, done_dut, stalls, wrapped_reads, wrapped_writes);
        $finish;
    end

    initial #100000 $fatal(1, "Timeout");
endmodule
