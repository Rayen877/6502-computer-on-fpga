// rom.v - 8 KB ROM loaded from program.hex, ASYNCHRONOUS read (LUT ROM, no block RAM).
// program.hex: one byte per line, 8192 lines, plain hex (as made by prog/build.bat).
module rom #(parameter AW = 13, parameter FILE = "program_1.hex") (
    input  wire          clk,        // unused, kept so top.v does not change
    input  wire [AW-1:0] addr,
    output wire [7:0]    dout
);
    reg [7:0] mem [0:(1<<AW)-1];
    initial $readmemh(FILE, mem);
    assign dout = mem[addr];
endmodule