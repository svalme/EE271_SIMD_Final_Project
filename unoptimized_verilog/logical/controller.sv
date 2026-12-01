`include "defines.sv"

module controller(

    // Clock and Reset
    input wire clk,
    input wire rst_n,

    // Input Instruction
    input  instruction_t inst,
    input  logic         inst_valid,
    output logic         inst_exec_begins,

    // Output Instructions to PEs/Buffer
    output pe_inst_t     pe_inst,
    output logic         pe_inst_valid,
    output logic [2:0]   pe_mode_oh,
    output logic [2:0]   pe_op_oh,
    output buf_inst_t    buf_inst,
    output logic         buf_inst_valid

);

    typedef enum {IDLE, EXECUTING} fsm_t;
    fsm_t state;

    // START IMPLEMENTATION
    // Bubble-free version: the next instruction is latched on the last beat of the
    // current one, so there is no IDLE cycle between instructions unless the two
    // instructions would collide on the PE or buffer port (see `hazard`).

    buf_inst_t lat_buf;
    pe_inst_t  lat_pe;
    logic [`CONTROLLER_MEMA_INC_BITWIDTH-1:0] lat_mema_inc;
    logic [`CONTROLLER_MEMB_INC_BITWIDTH-1:0] lat_memb_inc;
    logic [`CONTROLLER_COUNT_BITWIDTH-1:0]    cnt;

    // One-cycle-delayed copies: a READ's PE beat and a WRITE's buffer beat
    // are issued one cycle after the beat itself.
    pe_inst_t  pe_q;
    logic [2:0] lat_mode_oh, lat_op_oh, q_mode_oh, q_op_oh;
    function automatic logic [2:0] decode_mode(input pe_inst_t p);
        decode_mode = {(p.mode == `MODE_INT32), (p.mode == `MODE_INT16), (p.mode == `MODE_INT8)};
    endfunction
    function automatic logic [2:0] decode_op(input pe_inst_t p);
        decode_op = {(p.opcode == `PE_PASS_OPCODE && p.value == `PE_PASS_VALUE),
                     (p.opcode == `PE_CLR_OPCODE && p.value == `PE_CLR_VALUE),
                     (p.opcode == `PE_MAC_OPCODE && p.value == `PE_MAC_VALUE)};
    endfunction

    logic      pe_q_valid;
    buf_inst_t buf_q;
    logic      buf_q_valid;

    wire executing  = (state == EXECUTING);
    wire last_beat  = executing && (cnt == '0);

    wire is_read    = (lat_buf.opcode == `BUF_READ);
    wire is_write   = (lat_buf.opcode == `BUF_WRITE);
    wire next_read  = (inst.buf_instruction.opcode == `BUF_READ);
    wire next_write = (inst.buf_instruction.opcode == `BUF_WRITE);

    // If the current instruction is a READ, its last PE beat lands in the next cycle.
    // Issuing a non-READ instruction then would put two PE beats in the same cycle.
    // Same for WRITE on the buffer port. Instructions delayed the same way don't collide.
    wire hazard     = (is_read && !next_read) || (is_write && !next_write);

    // Accept a new instruction from IDLE, or back-to-back on the last beat.
    wire take_next  = inst_valid && ((state == IDLE) || (last_beat && !hazard));

    assign inst_exec_begins = take_next;

    assign pe_inst        = pe_q_valid ? pe_q : lat_pe;
    assign pe_mode_oh = pe_q_valid ? q_mode_oh : lat_mode_oh;
    assign pe_op_oh   = pe_q_valid ? q_op_oh   : lat_op_oh;
    assign pe_inst_valid  = pe_q_valid | (executing & ~is_read);
    assign buf_inst       = buf_q_valid ? buf_q : lat_buf;
    assign buf_inst_valid = buf_q_valid | (executing & ~is_write);

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            lat_buf      <= '0;
            lat_pe       <= '0;
            lat_mode_oh <= '0;
            lat_op_oh <= '0;
            lat_mema_inc <= '0;
            lat_memb_inc <= '0;
            cnt          <= '0;
            pe_q         <= '0;
            q_mode_oh <= '0;
            q_op_oh <= '0;
            pe_q_valid   <= 1'b0;
            buf_q        <= '0;
            buf_q_valid  <= 1'b0;
        end else begin
            // Delayed beats always capture the beat being issued this cycle
            pe_q        <= lat_pe;
            q_mode_oh <= lat_mode_oh;
            q_op_oh <= lat_op_oh;
            pe_q_valid  <= executing & is_read;
            buf_q       <= lat_buf;
            buf_q_valid <= executing & is_write;

            if (take_next) begin
                // Start the next instruction (from IDLE or back-to-back)
                lat_buf      <= inst.buf_instruction;
                lat_pe       <= inst.pe_instruction;
                        lat_mode_oh <= decode_mode(inst.pe_instruction);
                        lat_op_oh <= decode_op(inst.pe_instruction);
                lat_mema_inc <= inst.mema_inc;
                lat_memb_inc <= inst.memb_inc;
                cnt          <= inst.count;
                state        <= EXECUTING;
            end else if (executing) begin
                if (cnt == '0) begin
                    // Last beat, but no next instruction or a hazard: one IDLE cycle
                    state <= IDLE;
                end else begin
                    cnt                 <= cnt - 1'b1;
                    lat_buf.mema_offset <= lat_buf.mema_offset + lat_mema_inc;
                    lat_buf.memb_offset <= lat_buf.memb_offset + lat_memb_inc;
                end
            end
        end
    end
    // END IMPLEMENTATION

endmodule