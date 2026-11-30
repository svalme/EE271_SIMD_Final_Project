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
    logic [2:0] lat_oh, pe_q_oh;
    logic      pe_q_valid;
    buf_inst_t buf_q;
    logic      buf_q_valid;

    wire executing = (state == EXECUTING);
    wire is_read   = (lat_buf.opcode == `BUF_READ);
    wire is_write  = (lat_buf.opcode == `BUF_WRITE);

    assign inst_exec_begins = (state == IDLE) && inst_valid;

    assign pe_inst        = pe_q_valid ? pe_q : lat_pe;
    assign pe_mode_oh     = pe_q_valid ? pe_q_oh : lat_oh;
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
            lat_oh       <= '0;
            pe_q_oh      <= '0;
            pe_q_valid   <= 1'b0;
            buf_q        <= '0;
            buf_q_valid  <= 1'b0;
        end else begin
            pe_q        <= lat_pe;
            pe_q_oh     <= lat_oh;
            pe_q_valid  <= executing & is_read;
            buf_q       <= lat_buf;
            buf_q_valid <= executing & is_write;

            case (state)
                IDLE: begin
                    if (inst_valid) begin
                        lat_buf      <= inst.buf_instruction;
                        lat_pe       <= inst.pe_instruction;
                        lat_oh       <= {inst.pe_instruction.mode == `MODE_INT32, inst.pe_instruction.mode == `MODE_INT16, inst.pe_instruction.mode == `MODE_INT8};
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

