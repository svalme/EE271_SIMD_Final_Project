`include "defines.sv"

module buffer (
    // Clock and Reset
    input wire clk,
    input wire rst_n,

    // Input Instruction
    input buf_inst_t    buf_inst,
    input logic         buf_inst_valid,

    // Outputs
    output logic [`MEM0_BITWIDTH-1:0] matrix_data,
    output logic [`MEM1_BITWIDTH-1:0] vector_data,
    input  logic [`MEM2_BITWIDTH-1:0] output_data
);

    // START IMPLEMENTATION
    wire do_read  = buf_inst_valid && (buf_inst.opcode == `BUF_READ);
    wire do_write = buf_inst_valid && (buf_inst.opcode == `BUF_WRITE);

    logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0] memb_offset_q;
    logic [`BUF_MODE_BITWIDTH-1:0]        mode_q;

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            memb_offset_q <= '0;
            mode_q        <= '0;
        end else if (do_read) begin
            memb_offset_q <= buf_inst.memb_offset;
            mode_q        <= buf_inst.mode;
        end
    end

    logic [`MEM1_BITWIDTH-1:0]   vector_mem_q;
    logic [`MEM1_ADDR_WIDTH-1:0] vector_mem_addr;

    vector_decoder u_vector_addr_decoder (
        .data_from_mem(vector_mem_q),
        .addr_from_controller(buf_inst.memb_offset),
        .addr_from_controller_reg(buf_inst.memb_offset),
        .mode(buf_inst.mode),
        .data_to_pe(),
        .addr_to_mem(vector_mem_addr)
    );

    vector_decoder u_vector_data_decoder (
        .data_from_mem(vector_mem_q),
        .addr_from_controller(memb_offset_q),
        .addr_from_controller_reg(memb_offset_q),
        .mode(mode_q),
        .data_to_pe(vector_data),
        .addr_to_mem()
    );

    array #(
        .DW(`MEM0_BITWIDTH),
        .NW(`MEM0_DEPTH),
        .AW(`MEM0_ADDR_WIDTH)
    ) u_matrix_mem (
        .clk(clk),
        .cen(~do_read),
        .wen('1),
        .gwen('1),
        .a(buf_inst.mema_offset),
        .d('0),
        .q(matrix_data)
    );

    array #(
        .DW(`MEM1_BITWIDTH),
        .NW(`MEM1_DEPTH),
        .AW(`MEM1_ADDR_WIDTH)
    ) u_vector_mem (
        .clk(clk),
        .cen(~do_read),
        .wen('1),
        .gwen('1),
        .a(vector_mem_addr),
        .d('0),
        .q(vector_mem_q)
    );

    logic write_control_n;
    assign write_control_n = ~do_write;

    array #(
        .DW(`MEM2_BITWIDTH),
        .NW(`MEM2_DEPTH),
        .AW(`MEM2_ADDR_WIDTH),
        .INITIALIZE_MEMORY(1)
    ) u_output_mem (
        .clk(clk),
        .cen('0),
        .wen('0),
        .gwen(write_control_n),
        .a(buf_inst.mema_offset),
        .d(output_data),
        .q()
    );
    // END IMPLEMENTATION


endmodule
