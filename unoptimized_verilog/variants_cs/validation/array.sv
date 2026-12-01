// Portable synchronous RAM model for Verilator. Not used in synthesis.
module array #(
    parameter DW=32, NW=32, AW=$clog2(NW), INITIALIZE_MEMORY=0
) (
    input logic clk, cen, gwen,
    input logic [DW-1:0] wen,
    input logic [AW-1:0] a,
    input logic [DW-1:0] d,
    output logic [DW-1:0] q
);
    logic [DW-1:0] data [0:NW-1];

    initial if (INITIALIZE_MEMORY)
        for (int i = 0; i < NW; i++) data[i] = '0;

    always @(posedge clk) if (!cen) begin
        if (!gwen) data[a] <= (data[a] & wen) | (d & ~wen);
        q <= data[a];
    end

    task loadmem(input string fname);
        $readmemb(fname, data);
    endtask

    task dumpmem(input string fname);
        int fd;
        fd = $fopen(fname, "w");
        if (!fd) $fatal(1, "Cannot open %s", fname);
        for (int i = 0; i < NW; i++) $fdisplay(fd, "%b", data[i]);
        $fclose(fd);
    endtask
endmodule
