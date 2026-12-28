// trace_dump.v - records the first DEPTH CPU bus cycles after reset, then sends them
// over the UART forever, one line per cycle:   AAAA DD R|W
//   AAAA = address, DD = data read (R) or written (W).  A "--" line marks the start.
module trace_dump #(
    parameter CLKS_PER_BIT = 234,
    parameter DEPTH        = 256,
    parameter AW           = 8,
    parameter PAUSE        = 13_500_000          // clocks between dumps
)(
    input  wire        clk,
    input  wire        ce,
    input  wire        reset,
    input  wire [15:0] addr,
    input  wire [7:0]  data,
    input  wire        we,
    output reg         tx = 1'b1
);
    // ---------------- recorder
    reg [24:0] mem [0:DEPTH-1];
    reg [AW:0] wp  = 0;
    reg        rec = 1'b1;
    always @(posedge clk) begin
        if (reset) begin wp <= 0; rec <= 1'b1; end
        else if (rec && ce) begin
            mem[wp[AW-1:0]] <= {we, addr, data};
            wp <= wp + 1'b1;
            if (wp == DEPTH-1) rec <= 1'b0;
        end
    end

    // ---------------- dumper
    function [7:0] hex(input [3:0] n);
        hex = (n < 10) ? (8'h30 + n) : (8'h41 + n - 10);
    endfunction

    reg [24:0]   ent;
    reg [AW-1:0] ri    = 0;
    reg [3:0]    ci    = 0;
    reg [2:0]    st    = 0;           // 0 wait, 1 pause, 2 header, 3 line, 4 fetch
    reg [24:0]   pause = 0;
    reg [9:0]    sh    = 10'h3FF;
    reg [3:0]    nb    = 0;
    reg [8:0]    bc    = 0;

    reg [7:0] ch;
    always @* begin
        case (ci)
            4'd0:  ch = hex(ent[23:20]);
            4'd1:  ch = hex(ent[19:16]);
            4'd2:  ch = hex(ent[15:12]);
            4'd3:  ch = hex(ent[11:8]);
            4'd4:  ch = " ";
            4'd5:  ch = hex(ent[7:4]);
            4'd6:  ch = hex(ent[3:0]);
            4'd7:  ch = " ";
            4'd8:  ch = ent[24] ? "W" : "R";
            4'd9:  ch = 8'h0D;
            default: ch = 8'h0A;
        endcase
    end
    reg [7:0] hch;
    always @* case (ci[1:0])
        2'd0, 2'd1: hch = "-";
        2'd2:       hch = 8'h0D;
        default:    hch = 8'h0A;
    endcase

    wire idle = (nb == 0);

    always @(posedge clk) begin
        // ---- serial shifter (same structure as the proven uart_test)
        if (!idle) begin
            if (bc == CLKS_PER_BIT - 1) begin
                bc <= 0; tx <= sh[0]; sh <= {1'b1, sh[9:1]}; nb <= nb - 4'd1;
            end else bc <= bc + 9'd1;
        end else tx <= 1'b1;

        // ---- sequencer
        case (st)
            3'd0: if (!rec) begin st <= 3'd1; pause <= 0; end
            3'd1: begin
                if (pause == PAUSE) begin st <= 3'd2; ci <= 0; ri <= 0; end
                else pause <= pause + 25'd1;
            end
            3'd2: if (idle) begin                                   // header "--\r\n"
                sh <= {1'b1, hch, 1'b0}; nb <= 4'd11; bc <= CLKS_PER_BIT - 1;
                if (ci == 4'd3) begin ci <= 0; st <= 3'd4; end else ci <= ci + 4'd1;
            end
            3'd4: begin ent <= mem[ri]; st <= 3'd3; ci <= 0; end
            default: if (idle) begin                                // one line, 11 chars
                sh <= {1'b1, ch, 1'b0}; nb <= 4'd11; bc <= CLKS_PER_BIT - 1;
                if (ci == 4'd10) begin
                    ci <= 0;
                    if (ri == DEPTH-1) st <= 3'd1; else begin ri <= ri + 1'b1; st <= 3'd4; end
                    if (ri == DEPTH-1) pause <= 0;
                end else ci <= ci + 4'd1;
            end
        endcase
    end
endmodule