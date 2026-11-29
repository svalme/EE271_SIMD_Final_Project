// Unit test for the generated shared MAC core: compares mac_core with the original per-mode expressions.
// Compile (from unoptimized_verilog/validation/testbenches):
//   vcs -sverilog -full64 -timescale=1ns/1ps ../../variants_shared/mac_core.sv tb_mac_core.sv -top tb_mac_core -o simv_mac && ./simv_mac
`timescale 1ns/1ps
module tb_mac_core;
    logic [63:0] acc;
    logic [31:0] a, b;
    logic        is8, is16, is32;
    logic [63:0] acc_next;
    logic [63:0] expected;
    integer errors, n, mode, k;
    integer seed;

    mac_core dut (.acc(acc), .a(a), .b(b), .is8(is8), .is16(is16), .is32(is32), .acc_next(acc_next));

    function automatic logic [7:0] special_byte(input integer r);
        case (r % 9)
            0: special_byte = 8'h00;
            1: special_byte = 8'h01;
            2: special_byte = 8'h7f;
            3: special_byte = 8'h80;
            4: special_byte = 8'hff;
            5: special_byte = 8'hfe;
            6: special_byte = 8'h81;
            7: special_byte = 8'h40;
            default: special_byte = 8'hc0;
        endcase
    endfunction

    // reference: the original expressions of processing_element.sv
    function automatic logic [63:0] ref_mac(input logic [63:0] acc_i, input logic [31:0] a_i, input logic [31:0] b_i,
                                            input integer m);
        logic signed [63:0] r;
        logic signed [31:0] r32;
        logic signed [15:0] r16;
        begin
            r = acc_i;
            if (m == 32) begin
                r = $signed(acc_i) + $signed(a_i) * $signed(b_i);
            end else if (m == 16) begin
                r32 = $signed(acc_i[63:32]) + $signed(a_i[31:16]) * $signed(b_i[31:16]);  r[63:32] = r32;
                r32 = $signed(acc_i[31:0])  + $signed(a_i[15:0])  * $signed(b_i[15:0]);   r[31:0]  = r32;
            end else if (m == 8) begin
                r16 = $signed(acc_i[63:48]) + $signed(a_i[31:24]) * $signed(b_i[31:24]);  r[63:48] = r16;
                r16 = $signed(acc_i[47:32]) + $signed(a_i[23:16]) * $signed(b_i[23:16]);  r[47:32] = r16;
                r16 = $signed(acc_i[31:16]) + $signed(a_i[15:8])  * $signed(b_i[15:8]);   r[31:16] = r16;
                r16 = $signed(acc_i[15:0])  + $signed(a_i[7:0])   * $signed(b_i[7:0]);    r[15:0]  = r16;
            end
            ref_mac = r;
        end
    endfunction

    task automatic check(input integer m);
        begin
            is8 = (m == 8); is16 = (m == 16); is32 = (m == 32);
            #1;
            expected = ref_mac(acc, a, b, m);
            if (acc_next !== expected) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("MISMATCH mode=%0d acc=%h a=%h b=%h got=%h expected=%h", m, acc, a, b, acc_next, expected);
            end
        end
    endtask

    initial begin
        errors = 0;
        seed = 271;
        for (mode = 0; mode < 3; mode = mode + 1) begin
            for (n = 0; n < 300000; n = n + 1) begin
                case (n % 4)
                    0: begin a = $random(seed); b = $random(seed); acc = {$random(seed), $random(seed)}; end
                    1: begin
                        for (k = 0; k < 4; k = k + 1) begin
                            a[8*k +: 8] = special_byte($unsigned($random(seed)));
                            b[8*k +: 8] = special_byte($unsigned($random(seed)));
                        end
                        acc = {$random(seed), $random(seed)};
                    end
                    2: begin
                        for (k = 0; k < 4; k = k + 1) begin
                            a[8*k +: 8] = special_byte($unsigned($random(seed)));
                            b[8*k +: 8] = special_byte($unsigned($random(seed)));
                        end
                        case ($unsigned($random(seed)) % 6)
                            0: acc = 64'h0;
                            1: acc = 64'hffffffffffffffff;
                            2: acc = 64'h8000000000000000;
                            3: acc = 64'h7fffffffffffffff;
                            4: acc = 64'h8000800080008000;
                            default: acc = 64'h7fff7fff7fff7fff;
                        endcase
                    end
                    default: begin
                        a = $random(seed); b = $random(seed); acc = {$random(seed), $random(seed)};
                        for (k = 0; k < 4; k = k + 1) begin
                            if ($random(seed) & 1) a[8*k +: 8] = 8'h00;
                            if ($random(seed) & 1) b[8*k +: 8] = 8'h00;
                        end
                    end
                endcase
                check(mode == 0 ? 8 : (mode == 1 ? 16 : 32));
            end
        end
        if (errors == 0) $display("tb_mac_core: PASSED (900000 vectors)");
        else $display("tb_mac_core: FAILED, %0d errors", errors);
        $finish;
    end
endmodule
