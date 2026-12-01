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
    output logic [2:0]   pe_mode_oh,       // one-hot decode of pe_inst.mode {INT32, INT16, INT8}, registered, same timing as pe_inst
    output logic [2:0]   pe_op_oh,         // one-hot decode of pe_inst {PASS, CLR, MAC}, registered, same timing as pe_inst
    output logic [2:0]   pe_mode_oh_nxt,   // value of pe_mode_oh in the next cycle (combinational): each cluster registers its own copy
    output logic [2:0]   pe_op_oh_nxt,     // value of pe_op_oh in the next cycle (combinational)
    output logic         pe_inst_valid_nxt, // value of pe_inst_valid in the next cycle (combinational): each cluster registers its own copy
    output buf_inst_t    buf_inst,
    output logic         buf_inst_valid

);

    typedef enum {IDLE, EXECUTING} fsm_t; 
    fsm_t state;

    // START IMPLEMENTATION
    buf_inst_t lat_buf;
    pe_inst_t  lat_pe;
    logic [`CONTROLLER_MEMA_INC_BITWIDTH-1:0] lat_mema_inc;
    logic [`CONTROLLER_MEMB_INC_BITWIDTH-1:0] lat_memb_inc;
    logic [`CONTROLLER_COUNT_BITWIDTH-1:0]    cnt;

    pe_inst_t  pe_q;
    pe_inst_t pe_inst_nxt;                      // value pe_inst will have in the next cycle
    logic [2:0] mode_oh_r, op_oh_r;
    logic      pe_q_valid;
    buf_inst_t buf_q;
    logic      buf_q_valid;

    wire executing = (state == EXECUTING);
    wire is_read   = (lat_buf.opcode == `BUF_READ);
    wire is_write  = (lat_buf.opcode == `BUF_WRITE);

    assign inst_exec_begins = (state == IDLE) && inst_valid;

    assign pe_inst        = pe_q_valid ? pe_q : lat_pe;
    assign pe_mode_oh     = mode_oh_r;
    // pe_inst_valid(t) = pe_q_valid(t) | (executing(t) & ~is_read(t)); its next-state value from the state before the clock edge
    wire executing_nxt = (state == IDLE) ? inst_valid : (cnt != '0);
    wire is_read_nxt   = ((state == IDLE) && inst_valid) ? (inst.buf_instruction.opcode == `BUF_READ) : is_read;
    assign pe_inst_valid_nxt = (executing & is_read) | (executing_nxt & ~is_read_nxt);
    assign pe_mode_oh_nxt = {pe_inst_nxt.mode == `MODE_INT32, pe_inst_nxt.mode == `MODE_INT16, pe_inst_nxt.mode == `MODE_INT8};
    assign pe_op_oh_nxt   = {(pe_inst_nxt.opcode == `PE_PASS_OPCODE) && (pe_inst_nxt.value == `PE_PASS_VALUE),
                             (pe_inst_nxt.opcode == `PE_CLR_OPCODE)  && (pe_inst_nxt.value == `PE_CLR_VALUE),
                             (pe_inst_nxt.opcode == `PE_MAC_OPCODE)  && (pe_inst_nxt.value == `PE_MAC_VALUE)};
    assign pe_op_oh       = op_oh_r;
    always_comb begin
        if (executing & is_read)              pe_inst_nxt = lat_pe;                 // next cycle pe_q_valid = 1: pe_inst = pe_q = lat_pe
        else if ((state == IDLE) && inst_valid) pe_inst_nxt = inst.pe_instruction;   // instruction accepted now: lat_pe takes it
        else                                  pe_inst_nxt = lat_pe;
    end
    assign pe_inst_valid  = pe_q_valid | (executing & ~is_read);
    assign buf_inst       = buf_q_valid ? buf_q : lat_buf;
    assign buf_inst_valid = buf_q_valid | (executing & ~is_write);

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            lat_buf      <= '0;
            lat_pe       <= '0;
            lat_mema_inc <= '0;
            lat_memb_inc <= '0;
            cnt          <= '0;
            pe_q         <= '0;
            mode_oh_r    <= '0;
            op_oh_r      <= '0;
            pe_q_valid   <= 1'b0;
            buf_q        <= '0;
            buf_q_valid  <= 1'b0;
        end else begin
            pe_q        <= lat_pe;
            mode_oh_r   <= {pe_inst_nxt.mode == `MODE_INT32, pe_inst_nxt.mode == `MODE_INT16, pe_inst_nxt.mode == `MODE_INT8};
            op_oh_r     <= {(pe_inst_nxt.opcode == `PE_PASS_OPCODE) && (pe_inst_nxt.value == `PE_PASS_VALUE),
                            (pe_inst_nxt.opcode == `PE_CLR_OPCODE)  && (pe_inst_nxt.value == `PE_CLR_VALUE),
                            (pe_inst_nxt.opcode == `PE_MAC_OPCODE)  && (pe_inst_nxt.value == `PE_MAC_VALUE)};
            pe_q_valid  <= executing & is_read;
            buf_q       <= lat_buf;
            buf_q_valid <= executing & is_write;

            case (state)
                IDLE: begin
                    if (inst_valid) begin
                        lat_buf      <= inst.buf_instruction;
                        lat_pe       <= inst.pe_instruction;
                        lat_mema_inc <= inst.mema_inc;
                        lat_memb_inc <= inst.memb_inc;
                        cnt          <= inst.count;
                        state        <= EXECUTING;
                    end
                end
                EXECUTING: begin
                    lat_buf.mema_offset <= lat_buf.mema_offset + lat_mema_inc;
                    lat_buf.memb_offset <= lat_buf.memb_offset + lat_memb_inc;
                    if (cnt == '0) begin
                        state <= IDLE;
                    end else begin
                        cnt <= cnt - 1'b1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
    // END IMPLEMENTATION

endmodule

