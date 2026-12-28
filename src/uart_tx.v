// Minimal 8N1 UART transmitter. 'start' is a 1-clock pulse; ignored while busy.
module uart_tx #(parameter CLKS_PER_BIT = 234) (   // 27 MHz / 115200
    input  wire       clk,
    input  wire [7:0] data,
    input  wire       start,
    output reg        tx   = 1'b1,
    output wire       busy
);
    reg [9:0]  shifter = 10'h3FF;
    reg [3:0]  nbits   = 0;
    reg [15:0] cnt     = 0;
    assign busy = (nbits != 0);
    always @(posedge clk) begin
        if (nbits == 0) begin
            if (start) begin
                shifter <= {1'b1, data, 1'b0};   // stop, data (LSB first), start
                nbits   <= 4'd10;
                cnt     <= 0;
            end
        end else begin
            tx <= shifter[0];
            if (cnt == CLKS_PER_BIT - 1) begin
                cnt     <= 0;
                shifter <= {1'b1, shifter[9:1]};
                nbits   <= nbits - 4'd1;
            end else cnt <= cnt + 16'd1;
        end
        if (nbits == 0 && !start) tx <= 1'b1;
    end
endmodule
