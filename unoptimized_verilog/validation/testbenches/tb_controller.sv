`timescale 1ns / 1ps
`include "defines.sv"

`define CLK_PERIOD   10 
`define RESET_CYCLES  5
    

module tb_controller;
    
    // Top Level Inputs
    reg clk;
    reg rst_n;
    reg [`IMEM_ADDR_WIDTH-1:0] instruction_count;

    // Misc. Variables for Loading Memory
    string instruction_file;
    
    // =========================================================================
    // DUT Instantiation
    // =========================================================================
    top_controller dut (
        .clk(clk),
        .rst_n(rst_n),
        .instruction_count(instruction_count)
    );

    //---------------------------------------------------------
    // Tasks
    //---------------------------------------------------------
    // Checks if file exists and bombs out if not
    task check_file_exists(input string file_name);
        integer file_id;
        file_id = $fopen(file_name,"r");
        if(!file_id) begin
            $display("%t: ERROR: Cannot open file: %s", $time, file_name);
            $fclose(file_id);
            $finish;
        end
        $fclose(file_id);
    endtask

    // Ends Simulation
    task end_simulation();
        $assertkill();
        #2 $finish;
    endtask

    // =========================================================================
    // Clock Generation
    // =========================================================================
    initial begin
        clk = 0;
        forever #(`CLK_PERIOD/2) clk = ~clk;
    end
    
    // =========================================================================
    // Reset Generation
    // =========================================================================
    initial begin
        rst_n = 0;
        #(`CLK_PERIOD * `RESET_CYCLES);
        rst_n = 1;
        $display("[%0t] Reset released", $time);
    end

    // =========================================================================
    // Run-Time Flags
    // =========================================================================
    initial begin
        if($test$plusargs("NODUMP")) begin
            $display("[%0t] %m: VCD/VPD DUMP OFF.",$time);
        end else begin
            $vcdpluson;
            $vcdplusmemon;
            $display("[%0t] %m: VCD/VPD DUMP ON.",$time);
        end
    end
    initial begin
        if($test$plusargs("INST_COUNT")) begin
            $value$plusargs("INST_COUNT=%d", instruction_count);
            $display("[%0t] %m: INST_COUNT IS %0d.",$time, instruction_count);
        end else begin
            $fatal("[%0t] %m: INST_COUNT IS NOT DEFINED.",$time);
        end
    end
    initial begin
        if($test$plusargs("INST_FILE")) begin
            $value$plusargs("INST_FILE=%s", instruction_file);
            $display("[%0t] %m: INST_FILE IS %0s.",$time, instruction_file);
            check_file_exists(instruction_file);
            dut.u_instruction_memory.u_instruction_memory.loadmem(instruction_file);
        end else begin
            $fatal("[%0t] %m: INST_FILE IS NOT DEFINED.",$time);
        end
    end

    // =========================================================================
    // Determining Whether to End the Simulation
    // =========================================================================
    logic simulation_complete;
    assign simulation_complete = (dut.u_instruction_memory.program_counter == instruction_count) && ~dut.pe_inst_valid && ~dut.buf_inst_valid;
    always @(posedge simulation_complete) begin
        #(`CLK_PERIOD)
        $display("Computation Complete, Ending Simulation.");
        report_results();
        $assertkill();
        #2 $finish;
    end

    // =========================================================================
    // Self-Checking Monitor
    // =========================================================================
    integer       cyc    = 0;
    integer       errors = 0;
    integer       pulses = 0;
    integer       k;
    integer       t_buf;
    integer       t_pe;
    buf_inst_t    exp_buf [integer];
    pe_inst_t     exp_pe  [integer];
    instruction_t cur;
    buf_inst_t    it_buf;

    task flag_error(input string msg);
        errors = errors + 1;
        $display("[%0t] CHECK ERROR (cycle %0d): %s", $time, cyc, msg);
    endtask

    task schedule(input integer buf_cycle, input integer pe_cycle, input buf_inst_t b, input pe_inst_t p);
        if (exp_buf.exists(buf_cycle)) flag_error("two buffer instructions scheduled for the same cycle");
        if (exp_pe.exists(pe_cycle))   flag_error("two PE instructions scheduled for the same cycle");
        exp_buf[buf_cycle] = b;
        exp_pe[pe_cycle]   = p;
    endtask

    task report_results();
        if (pulses != instruction_count) flag_error($sformatf("inst_exec_begins pulsed %0d times, expected %0d", pulses, instruction_count));
        foreach (exp_buf[i]) $display("  leftover buffer instruction expected at cycle %0d", i);
        foreach (exp_pe[i])  $display("  leftover PE instruction expected at cycle %0d", i);
        if (exp_buf.num() != 0) flag_error($sformatf("%0d expected buffer instructions never issued", exp_buf.num()));
        if (exp_pe.num() != 0)  flag_error($sformatf("%0d expected PE instructions never issued", exp_pe.num()));
        if (errors == 0) $display("CONTROLLER CHECK PASSED (%0d instructions, %0d cycles).", pulses, cyc);
        else             $display("CONTROLLER CHECK FAILED with %0d errors.", errors);
    endtask

    always @(negedge clk) begin
        #1;
        if ($test$plusargs("TRACE") && rst_n === 1'b1)
            $display("[%0t] cyc=%0d state=%0d pulse=%b pc=%0d pe_v=%b buf_v=%b done=%b", $time, cyc, dut.u_controller.state, dut.inst_exec_begins, dut.u_instruction_memory.program_counter, dut.pe_inst_valid, dut.buf_inst_valid, simulation_complete);
        if (rst_n === 1'b1) begin
            if (exp_buf.exists(cyc)) begin
                if (dut.buf_inst_valid !== 1'b1) flag_error("buf_inst_valid low when an instruction was expected");
                else if (dut.buf_inst !== exp_buf[cyc]) flag_error($sformatf("buf_inst %h, expected %h", dut.buf_inst, exp_buf[cyc]));
                exp_buf.delete(cyc);
            end else if (dut.buf_inst_valid !== 1'b0) begin
                flag_error("buf_inst_valid high when no instruction was expected");
            end

            if (exp_pe.exists(cyc)) begin
                if (dut.pe_inst_valid !== 1'b1) flag_error("pe_inst_valid low when an instruction was expected");
                else if (dut.pe_inst !== exp_pe[cyc]) flag_error($sformatf("pe_inst %h, expected %h", dut.pe_inst, exp_pe[cyc]));
                exp_pe.delete(cyc);
            end else if (dut.pe_inst_valid !== 1'b0) begin
                flag_error("pe_inst_valid high when no instruction was expected");
            end

            if (dut.inst_exec_begins === 1'b1) begin
                pulses = pulses + 1;
                cur = dut.inst;
                for (k = 0; k <= cur.count; k = k + 1) begin
                    it_buf = cur.buf_instruction;
                    it_buf.mema_offset = cur.buf_instruction.mema_offset + k * cur.mema_inc;
                    it_buf.memb_offset = cur.buf_instruction.memb_offset + k * cur.memb_inc;
                    t_buf = cyc + 1 + k;
                    t_pe  = cyc + 1 + k;
                    if (cur.buf_instruction.opcode == `BUF_READ)       t_pe  = t_pe  + 1;
                    else if (cur.buf_instruction.opcode == `BUF_WRITE) t_buf = t_buf + 1;
                    schedule(t_buf, t_pe, it_buf, cur.pe_instruction);
                end
            end
        end
        cyc = cyc + 1;
    end

    // Timeout to help debug when something locks up
    integer TIMEOUT = 0;
    initial begin
        if($test$plusargs("TIMEOUT")) begin
            $value$plusargs("TIMEOUT=%d", TIMEOUT);
            $display("[%0t] %m: TIMEOUT IS %0d.",$time, TIMEOUT);
            #(TIMEOUT)
            $display("[%0t] ERROR: Timeout!",$time);
            end_simulation();
        end
    end


    // =========================================================================
    // Starting Test
    // =========================================================================
    initial begin
        wait(rst_n == 1'b1);
        repeat(2) @(posedge clk);
        $display("=== Starting Controller Testbench ===");
    end

endmodule