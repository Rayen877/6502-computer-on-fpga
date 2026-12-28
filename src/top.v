// =============================================================================
//  top.v - 6502 SoC for the Sipeed Tang Nano 20K
//
//  Memory map
//    $0000-$07FF  2 KB RAM (mirrored up to $1FFF)   (zero page $00xx, stack $01xx)
//    $4000        LEDs       (write: bits 5..0 -> LED0..5, 1 = on; read back)
//    $4001        UART TX    (write a byte to send it, 115200 8N1 via USB)
//    $4002        UART status(bit 7 = busy)   -> "BIT $4002 / BMI wait"
//    $4003        Buttons    (bit0 = S1, bit1 = S2, 1 = pressed)
//    $E000-$FFFF  8 KB ROM   (program.hex, vectors at $FFFA-$FFFF)
// =============================================================================
module top #(
    parameter CLK_HZ  = 27_000_000,
    parameter BAUD    = 115200,
    parameter CE_DIV  = 4,           // CPU speed = CLK_HZ / CE_DIV  (>= 2)
    parameter TRACE   = 0,           // 1 = UART sends a bus trace instead of the program's output
    parameter TRACE_PAUSE = 13_500_000
)(
    input  wire       clk,           // 27 MHz
    input  wire       btn_s1,        // active high when pressed (see .cst)
    input  wire       btn_s2,
    output wire [5:0] led_n,         // active low LEDs
    output wire       uart_tx_pin
);
    // ------------------------------------------------------------ reset
    reg [3:0] rst_cnt = 4'd0;
    wire      reset   = ~rst_cnt[3] | btn_s2;         // power-on + S2 = reset
    always @(posedge clk) if (!rst_cnt[3]) rst_cnt <= rst_cnt + 4'd1;

    // --------------------------------------------------- clock enable
    reg [15:0] ce_cnt = 0;
    reg        ce     = 1'b0;
    always @(posedge clk) begin
        if (ce_cnt == CE_DIV - 1) begin ce_cnt <= 0; ce <= 1'b1; end
        else                      begin ce_cnt <= ce_cnt + 16'd1; ce <= 1'b0; end
    end
    // With CE_DIV = 2 the sequence is: ce=0 clock (BRAM latches), ce=1 clock (CPU samples)
    // -> every CPU cycle gets >= 1 full clock for the synchronous BRAM read.

    // -------------------------------------------------------------- CPU
    wire [15:0] addr;
    wire [7:0]  cpu_dout;
    wire        we;
    reg  [7:0]  cpu_din;

    cpu6502 cpu (
        .clk(clk), .ce(ce), .reset(reset), .irq(1'b0), .nmi(1'b0),
        .din(cpu_din), .addr(addr), .dout(cpu_dout), .we(we), .sync(),
        .dbg_pc(), .dbg_a(), .dbg_x(), .dbg_y(), .dbg_sp(), .dbg_p()
    );

    // ----------------------------------------------------- address decode
    wire sel_ram = (addr[15:13] == 3'b000);
    wire sel_io  = (addr[15:8]  == 8'h40);
    wire sel_rom = (addr[15:13] == 3'b111);

    wire [7:0] ram_q, rom_q;
    ram #(.AW(13)) u_ram (.clk(clk), .addr(addr[12:0]), .din(cpu_dout),
                          .we(we & ce & sel_ram), .dout(ram_q));
    rom #(.AW(13)) u_rom (.clk(clk), .addr(addr[12:0]), .dout(rom_q));

    // ------------------------------------------------------------- I/O
    reg [5:0] leds = 6'b000000;
    wire      tx_busy;
    wire      tx_start = we & ce & sel_io & (addr[7:0] == 8'h01);
    always @(posedge clk)
        if (we & ce & sel_io & (addr[7:0] == 8'h00)) leds <= cpu_dout[5:0];
    assign led_n = ~leds;

    wire uart_tx_main;
    uart_tx #(.CLKS_PER_BIT(CLK_HZ / BAUD)) u_uart (
        .clk(clk), .data(cpu_dout), .start(tx_start), .tx(uart_tx_main), .busy(tx_busy));

    // ---- bus trace (debug): first 256 CPU cycles after reset, dumped over the UART
    wire trace_tx;
    trace_dump #(.CLKS_PER_BIT(CLK_HZ / BAUD), .PAUSE(TRACE_PAUSE)) u_trace (
        .clk(clk), .ce(ce), .reset(reset), .addr(addr),
        .data(we ? cpu_dout : cpu_din), .we(we), .tx(trace_tx));
    assign uart_tx_pin = TRACE ? trace_tx : uart_tx_main;

    reg [7:0] io_q;
    always @* case (addr[1:0])
        2'd0:    io_q = {2'b00, leds};
        2'd2:    io_q = {tx_busy, 7'b0};
        2'd3:    io_q = {6'b0, btn_s2, btn_s1};
        default: io_q = 8'h00;
    endcase

    always @* begin
        if      (sel_ram) cpu_din = ram_q;
        else if (sel_rom) cpu_din = rom_q;
        else if (sel_io)  cpu_din = io_q;
        else              cpu_din = 8'hFF;
    end
endmodule