`timescale 1ns / 1ps
`include "defines.sv"

`define I_MAC(m)   mk(`PE_MAC_OPCODE,  m, `PE_MAC_VALUE)
`define I_NOP(m)   mk(`PE_NOP_OPCODE,  m, `PE_NOP_VALUE)
`define I_OUT(m)   mk(`PE_OUT_OPCODE,  m, `PE_OUT_VALUE)
`define I_PASS(m)  mk(`PE_PASS_OPCODE, m, `PE_PASS_VALUE)
`define I_CLR(m)   mk(`PE_CLR_OPCODE,  m, `PE_CLR_VALUE)
`define I_RND(m,s) mk(`PE_RND_OPCODE,  m, s)

module tb_pe_unit_rnd2;

    localparam IN  = `PE_INPUT_BITWIDTH;
    localparam ACC = `PE_ACCUMULATION_BITWIDTH;
    localparam OUT = `PE_OUTPUT_BITWIDTH;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic            rst_n;
    pe_inst_t        pe_inst;
    logic            pe_inst_valid;
    logic [IN-1:0]   vector_input;
    logic [IN-1:0]   matrix_input;
    wire  [OUT-1:0]  vector_output;

    processing_element dut (
        .clk(clk),
        .rst_n(rst_n),
        .pe_inst(pe_inst),
        .pe_inst_valid(pe_inst_valid),
        .vector_input(vector_input),
        .matrix_input(matrix_input),
        .vector_output(vector_output)
    );

    logic [ACC-1:0] m_acc;
    logic [OUT-1:0] m_out;
    integer         rnd_phase = 0;
    integer         errors = 0;
    integer         steps  = 0;
    integer         total_steps = 20000;
    integer         seed = 1;
    string          last_desc = "reset";

    function automatic logic [63:0] mask(input integer width);
        begin
            if (width >= 64) return {64{1'b1}};
            return (64'd1 << width) - 64'd1;
        end
    endfunction

    function automatic longint sext(input logic [63:0] v, input integer width);
        logic signed [63:0] t;
        begin
            t = v << (64 - width);
            return t >>> (64 - width);
        end
    endfunction

    function automatic pe_inst_t mk(input logic [`PE_OPCODE_BITWIDTH-1:0] opcode, input logic [`PE_MODE_BITWIDTH-1:0] mode, input logic [`PE_VALUE_BITWIDTH-1:0] value);
        pe_inst_t i;
        begin
            i.opcode = opcode;
            i.mode   = mode;
            i.value  = value;
            return i;
        end
    endfunction

    task automatic put_acc_lane(input integer j, input integer aw, input longint r);
        logic [63:0] rb;
        logic [63:0] cur;
        begin
            rb  = r;
            cur = m_acc;
            cur = (cur & ~(mask(aw) << (j * aw))) | ((rb & mask(aw)) << (j * aw));
            m_acc = cur[ACC-1:0];
        end
    endtask

    task automatic put_out_lane(input integer j, input integer ow, input longint r);
        logic [63:0] rb;
        logic [63:0] cur;
        begin
            rb  = r;
            cur = m_out;
            cur = (cur & ~(mask(ow) << (j * ow))) | ((rb & mask(ow)) << (j * ow));
            m_out = cur[OUT-1:0];
        end
    endtask

    function automatic bit mac_overflows(input logic [IN-1:0] a, input logic [IN-1:0] b, input logic [`PE_MODE_BITWIDTH-1:0] mode);
        integer w, n, aw, j;
        longint acc_l, prod, r, lo, hi;
        bit     bad;
        begin
            w = 8 << mode;
            n = IN / w;
            aw = ACC / n;
            bad = 1'b0;
            for (j = 0; j < n; j = j + 1) begin
                acc_l = sext(m_acc >> (j * aw), aw);
                prod  = sext(a >> (j * w), w) * sext(b >> (j * w), w);
                r     = acc_l + prod;
                if (aw == 64) begin
                    if (((acc_l >= 0) == (prod >= 0)) && ((r >= 0) != (acc_l >= 0))) bad = 1'b1;
                end else begin
                    lo = -(longint'(1) <<< (aw - 1));
                    hi = (longint'(1) <<< (aw - 1)) - 1;
                    if (r < lo || r > hi) bad = 1'b1;
                end
            end
            return bad;
        end
    endfunction

    task automatic model_step(input pe_inst_t inst, input logic valid, input logic [IN-1:0] a, input logic [IN-1:0] b);
        integer w, n, aw, ow, j, s;
        longint acc_l, a_l, b_l, r, q, rem, half, lo, hi;
        begin
            if (valid) begin
                w  = 8 << inst.mode;
                n  = IN / w;
                aw = ACC / n;
                ow = OUT / n;
                s  = inst.value;
                if (inst.opcode == `PE_CLR_OPCODE && inst.value == `PE_CLR_VALUE) begin
                    m_acc = '0;
                    m_out = '0;
                end else if (inst.opcode == `PE_RND_OPCODE) begin
                    for (j = 0; j < n; j = j + 1) begin
                        acc_l = sext(m_acc >> (j * aw), aw);
                        if (s == 0) begin
                            r = acc_l;
                        end else begin
                            q    = acc_l >>> s;
                            rem  = acc_l - (q <<< s);
                            half = longint'(1) <<< (s - 1);
                            r    = q;
                            if (rem > half || (rem == half && q[0])) r = q + 1;
                        end
                        put_acc_lane(j, aw, r);
                    end
                end else if (inst.opcode == `PE_MAC_OPCODE) begin
                    for (j = 0; j < n; j = j + 1) begin
                        acc_l = sext(m_acc >> (j * aw), aw);
                        a_l   = sext(a >> (j * w), w);
                        b_l   = sext(b >> (j * w), w);
                        if (inst.value == `PE_MAC_VALUE) begin
                            put_acc_lane(j, aw, acc_l + a_l * b_l);
                        end else if (inst.value == `PE_PASS_VALUE) begin
                            put_acc_lane(j, aw, a_l);
                        end else if (inst.value == `PE_OUT_VALUE) begin
                            lo = -(longint'(1) <<< (ow - 1));
                            hi = (longint'(1) <<< (ow - 1)) - 1;
                            r  = acc_l;
                            if (r > hi) r = hi;
                            else if (r < lo) r = lo;
                            put_out_lane(j, ow, r);
                        end
                    end
                end
            end
        end
    endtask

    task automatic flag(input string msg);
        begin
            errors = errors + 1;
            if (errors <= 10) $display("[%0t] PE CHECK ERROR (step %0d, after %s): %s", $time, steps, last_desc, msg);
        end
    endtask

    task automatic check();
        begin
            if (vector_output !== m_out)  flag($sformatf("vector_output %h, expected %h", vector_output, m_out));
            if (dut.accumulator !== m_acc) flag($sformatf("accumulator %h, expected %h", dut.accumulator, m_acc));
        end
    endtask

    task automatic step_raw(input pe_inst_t inst, input logic valid, input logic [IN-1:0] a, input logic [IN-1:0] b);
        begin
            @(negedge clk);
            if (rnd_phase == 1) rnd_phase = 0;
            else check();
            pe_inst       = inst;
            pe_inst_valid = valid;
            vector_input  = a;
            matrix_input  = b;
            model_step(inst, valid, a, b);
            if (valid && inst.opcode == `PE_RND_OPCODE) rnd_phase = 1;
            steps = steps + 1;
            last_desc = $sformatf("op=%0d mode=%0d value=%0d valid=%b a=%h b=%h", inst.opcode, inst.mode, inst.value, valid, a, b);
        end
    endtask

    task automatic step(input pe_inst_t inst, input logic valid, input logic [IN-1:0] a, input logic [IN-1:0] b);
        begin
            if (rnd_phase == 1 && valid) step_raw(`I_NOP(`MODE_INT8), 1'b0, '0, '0);
            step_raw(inst, valid, a, b);
        end
    endtask

    task automatic go(input pe_inst_t inst, input logic [IN-1:0] a, input logic [IN-1:0] b);
        step(inst, 1'b1, a, b);
    endtask

    function automatic logic [IN-1:0] rand_operand(input logic [`PE_MODE_BITWIDTH-1:0] mode);
        integer w, n, j;
        logic [63:0] v, lane;
        begin
            w = 8 << mode;
            n = IN / w;
            v = '0;
            for (j = 0; j < n; j = j + 1) begin
                case ($urandom_range(9))
                    0:       lane = 64'd1 << (w - 1);
                    1:       lane = mask(w) >> 1;
                    2:       lane = '0;
                    3:       lane = mask(w);
                    4, 5, 6: lane = $urandom_range(15) - 8;
                    default: lane = $urandom;
                endcase
                v = v | ((lane & mask(w)) << (j * w));
            end
            return v[IN-1:0];
        end
    endfunction

    task automatic random_step();
        integer pick;
        logic [`PE_MODE_BITWIDTH-1:0] mode;
        pe_inst_t inst;
        logic valid;
        logic [IN-1:0] a, b;
        begin
            mode  = $urandom_range(2);
            a     = rand_operand(mode);
            b     = rand_operand(mode);
            valid = ($urandom_range(99) >= 12);
            pick  = $urandom_range(99);
            if (!valid) begin
                inst = pe_inst_t'($urandom);
            end else if (pick < 38) begin
                if (mac_overflows(a, b, mode)) inst = `I_CLR(mode);
                else                           inst = `I_MAC(mode);
            end else if (pick < 55) begin
                inst = `I_OUT(mode);
            end else if (pick < 68) begin
                inst = `I_RND(mode, $urandom_range(31));
            end else if (pick < 80) begin
                inst = `I_PASS(mode);
            end else if (pick < 88) begin
                inst = `I_CLR(mode);
            end else begin
                inst = `I_NOP(mode);
            end
            step(inst, valid, a, b);
        end
    endtask

    function automatic logic [31:0] rnd_val(input integer i);
        begin
            case (i)
                0: return 32'd5;
                1: return 32'd7;
                2: return -32'sd5;
                3: return -32'sd7;
                4: return 32'd3;
                5: return -32'sd3;
                6: return 32'd1;
                7: return -32'sd1;
                8: return 32'h7fffffff;
                default: return 32'h80000000;
            endcase
        end
    endfunction

    function automatic integer rnd_shift(input integer k);
        begin
            case (k)
                0: return 0;
                1: return 1;
                2: return 2;
                3: return 3;
                4: return 7;
                5: return 15;
                default: return 31;
            endcase
        end
    endfunction

    task automatic directed();
        integer i, k, m;
        begin
            go(`I_CLR(`MODE_INT32), 0, 0);
            go(`I_PASS(`MODE_INT32), 32'h7fffffff, 0);
            go(`I_OUT(`MODE_INT32), 0, 0);
            go(`I_MAC(`MODE_INT32), 32'h7fffffff, 32'h7fffffff);
            go(`I_OUT(`MODE_INT32), 0, 0);
            go(`I_CLR(`MODE_INT32), 0, 0);
            go(`I_MAC(`MODE_INT32), 32'h80000000, 32'h7fffffff);
            go(`I_OUT(`MODE_INT32), 0, 0);
            go(`I_NOP(`MODE_INT32), 32'h12345678, 32'h9abcdef0);
            go(`I_CLR(`MODE_INT32), 0, 0);

            go(`I_MAC(`MODE_INT16), 32'h7fff8000, 32'h7fff7fff);
            go(`I_MAC(`MODE_INT16), 32'h7fff8000, 32'h7fff7fff);
            go(`I_OUT(`MODE_INT16), 0, 0);
            go(`I_CLR(`MODE_INT16), 0, 0);

            go(`I_MAC(`MODE_INT8), 32'h80808080, 32'h80808080);
            go(`I_MAC(`MODE_INT8), 32'h7f7f7f7f, 32'h7f7f7f7f);
            go(`I_OUT(`MODE_INT8), 0, 0);
            go(`I_PASS(`MODE_INT8), 32'h80ff7f01, 0);
            go(`I_OUT(`MODE_INT8), 0, 0);
            go(`I_OUT(`MODE_INT32), 0, 0);
            go(`I_OUT(`MODE_INT16), 0, 0);

            for (m = 0; m < 3; m = m + 1) begin
                for (i = 0; i < 10; i = i + 1) begin
                    for (k = 0; k < 7; k = k + 1) begin
                        go(`I_PASS(m[1:0]), rnd_val(i), 0);
                        go(`I_RND(m[1:0], rnd_shift(k)), 0, 0);
                        go(`I_OUT(m[1:0]), 0, 0);
                    end
                end
            end

            go(`I_CLR(`MODE_INT8), 0, 0);
            go(`I_MAC(`MODE_INT8), 32'h01020304, 32'h05060708);
            go(`I_MAC(`MODE_INT16), 32'h01020304, 32'h05060708);
            go(`I_OUT(`MODE_INT32), 0, 0);
            go(`I_OUT(`MODE_INT8), 0, 0);
            go(`I_RND(`MODE_INT16, 5'd3), 0, 0);
            go(`I_OUT(`MODE_INT16), 0, 0);

            step(`I_CLR(`MODE_INT8), 1'b0, 0, 0);
            step(`I_MAC(`MODE_INT8), 1'b0, 32'h01010101, 32'h01010101);
            step(`I_PASS(`MODE_INT32), 1'b0, 32'h11111111, 0);
            step(`I_OUT(`MODE_INT8), 1'b0, 0, 0);
        end
    endtask

    task automatic reset_test();
        begin
            @(negedge clk);
            if (rnd_phase == 1) rnd_phase = 0;
            else check();
            rst_n         = 1'b0;
            pe_inst       = `I_PASS(`MODE_INT32);
            pe_inst_valid = 1'b1;
            vector_input  = 32'h7fffffff;
            matrix_input  = 32'h7fffffff;
            m_acc         = '0;
            m_out         = '0;
            last_desc     = "async reset with a valid PASS";
            #1;
            check();
            @(negedge clk);
            check();
            rst_n         = 1'b1;
            pe_inst_valid = 1'b0;
        end
    endtask

    initial begin
        if (!$test$plusargs("NODUMP")) $vcdpluson;
        if ($test$plusargs("STEPS")) $value$plusargs("STEPS=%d", total_steps);
        if ($test$plusargs("SEED"))  $value$plusargs("SEED=%d", seed);
        void'($urandom(seed));

        rst_n         = 1'b0;
        pe_inst       = '0;
        pe_inst_valid = 1'b0;
        vector_input  = '0;
        matrix_input  = '0;
        m_acc         = '0;
        m_out         = '0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        directed();
        reset_test();
        repeat (total_steps) random_step();
        reset_test();
        repeat (total_steps / 10) random_step();

        @(negedge clk);
        if (rnd_phase == 1) @(negedge clk);
        check();
        if (errors == 0) $display("PE CHECK PASSED (%0d steps).", steps);
        else             $display("PE CHECK FAILED with %0d errors in %0d steps.", errors, steps);
        $finish;
    end

endmodule
