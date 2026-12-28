// =============================================================================
//  cpu6502.v  -  MOS 6502 core (all 151 official opcodes, decimal mode, IRQ,
//                NMI, RESET), one bus access per cycle.
//
//  Bus model (simple, memory-agnostic):
//     addr / dout / we  : combinational outputs, stable for the whole cycle
//     din               : must hold the data for 'addr' when 'ce' = 1
//     ce                : clock enable. The CPU advances one 6502 cycle per
//                         clock edge where ce = 1. Give a synchronous BRAM a
//                         full extra clock (ce every 2nd clock) and it works.
//
//  Cycle counts match a real NMOS 6502 (including dummy reads and the
//  page-crossing penalty). Undocumented opcodes act as 1-byte NOPs.
// =============================================================================
module cpu6502 (
    input  wire        clk,
    input  wire        ce,
    input  wire        reset,      // active high, synchronous
    input  wire        irq,        // active high, level sensitive
    input  wire        nmi,        // active high, edge sensitive
    input  wire [7:0]  din,
    output reg  [15:0] addr,
    output reg  [7:0]  dout,
    output reg         we,
    output wire        sync,       // 1 during opcode fetch
    // debug
    output wire [15:0] dbg_pc,
    output wire [7:0]  dbg_a, dbg_x, dbg_y, dbg_sp, dbg_p
);

    // ---------------------------------------------------------------- state
    reg [15:0] pc;
    reg [7:0]  a, x, y, sp;
    reg        fN, fV, fD, fI, fZ, fC;       // B and bit 5 are synthesised
    reg [7:0]  ir;
    reg [7:0]  adl, adh, tmp;
    reg        crossed;
    reg [3:0]  t;                            // cycle within instruction

    reg        intr;       // current BRK sequence was triggered by an interrupt
    reg        rst_seq;    // ... by reset (writes are suppressed)
    reg [1:0]  vec;        // 0 = NMI, 1 = RESET, 2 = IRQ/BRK
    reg        rst_pend, nmi_pend, nmi_q;

    assign sync   = (t == 4'd0);
    assign dbg_pc = pc;
    assign dbg_a  = a;  assign dbg_x = x;  assign dbg_y = y;  assign dbg_sp = sp;
    assign dbg_p  = {fN, fV, 1'b1, 1'b0, fD, fI, fZ, fC};

    // ------------------------------------------------------- instruction decode
    localparam G_IMP=4'd0, G_BR=4'd1, G_PUSH=4'd2, G_PULL=4'd3, G_JSR=4'd4,
               G_RTS=4'd5, G_RTI=4'd6, G_BRK=4'd7, G_JMPA=4'd8, G_JMPI=4'd9,
               G_MEM=4'd10;
    localparam M_IMP=4'd0, M_IMM=4'd1, M_ZP=4'd2, M_ZPX=4'd3, M_ZPY=4'd4,
               M_ABS=4'd5, M_ABX=4'd6, M_ABY=4'd7, M_IZX=4'd8, M_IZY=4'd9;
    localparam K_READ=2'd0, K_WRITE=2'd1, K_RMW=2'd2;

    reg [3:0] grp;
    reg [3:0] mode;
    reg [1:0] cls;

    wire [2:0] aaa = ir[7:5];
    wire [2:0] bbb = ir[4:2];
    wire [1:0] cc  = ir[1:0];

    always @* begin
        grp = G_IMP; mode = M_IMP; cls = K_READ;
        case (ir)
            8'h00: grp = G_BRK;
            8'h20: grp = G_JSR;
            8'h40: grp = G_RTI;
            8'h60: grp = G_RTS;
            8'h08, 8'h48: grp = G_PUSH;
            8'h28, 8'h68: grp = G_PULL;
            8'h4C: grp = G_JMPA;
            8'h6C: grp = G_JMPI;
            default: begin
                if (ir[4:0] == 5'b10000) grp = G_BR;
                else case (cc)
                    2'b01: begin                       // ORA AND EOR ADC STA LDA CMP SBC
                        if (!(aaa == 3'd4 && bbb == 3'd2)) begin
                            grp = G_MEM;
                            cls = (aaa == 3'd4) ? K_WRITE : K_READ;
                            case (bbb)
                                3'd0: mode = M_IZX;  3'd1: mode = M_ZP;
                                3'd2: mode = M_IMM;  3'd3: mode = M_ABS;
                                3'd4: mode = M_IZY;  3'd5: mode = M_ZPX;
                                3'd6: mode = M_ABY;  default: mode = M_ABX;
                            endcase
                        end
                    end
                    2'b10: begin                       // shifts, INC/DEC, LDX/STX, TXA...
                        case (bbb)
                            3'd0: if (ir == 8'hA2) begin grp = G_MEM; mode = M_IMM; end
                            3'd1: begin grp = G_MEM; mode = M_ZP;
                                  cls = (aaa==3'd4) ? K_WRITE : (aaa==3'd5) ? K_READ : K_RMW; end
                            3'd3: begin grp = G_MEM; mode = M_ABS;
                                  cls = (aaa==3'd4) ? K_WRITE : (aaa==3'd5) ? K_READ : K_RMW; end
                            3'd5: begin grp = G_MEM;
                                  mode = (aaa==3'd4 || aaa==3'd5) ? M_ZPY : M_ZPX;
                                  cls = (aaa==3'd4) ? K_WRITE : (aaa==3'd5) ? K_READ : K_RMW; end
                            3'd7: if (aaa != 3'd4) begin grp = G_MEM;
                                  mode = (aaa==3'd5) ? M_ABY : M_ABX;
                                  cls = (aaa==3'd5) ? K_READ : K_RMW; end
                            default: grp = G_IMP;      // accumulator / implied / invalid
                        endcase
                    end
                    2'b00: begin                       // BIT STY LDY CPY CPX
                        case (bbb)
                            3'd0: if (aaa >= 3'd5) begin grp = G_MEM; mode = M_IMM; end
                            3'd1: if (aaa == 3'd1 || aaa >= 3'd4) begin grp = G_MEM; mode = M_ZP;
                                  cls = (aaa==3'd4) ? K_WRITE : K_READ; end
                            3'd3: if (aaa == 3'd1 || aaa >= 3'd4) begin grp = G_MEM; mode = M_ABS;
                                  cls = (aaa==3'd4) ? K_WRITE : K_READ; end
                            3'd5: if (aaa == 3'd4 || aaa == 3'd5) begin grp = G_MEM; mode = M_ZPX;
                                  cls = (aaa==3'd4) ? K_WRITE : K_READ; end
                            3'd7: if (aaa == 3'd5) begin grp = G_MEM; mode = M_ABX; end
                            default: grp = G_IMP;
                        endcase
                    end
                    default: grp = G_IMP;              // undocumented -> NOP
                endcase
            end
        endcase
    end

    // ----------------------------------------------------------------- ALU
    wire [7:0] idx = (mode == M_ZPY || mode == M_ABY || mode == M_IZY) ? y : x;

    // --- ADC / SBC (binary + NMOS decimal) on 'din'
    wire       is_sbc = (cc == 2'b01) && (aaa == 3'd7);
    wire [7:0] bsel   = is_sbc ? ~din : din;
    wire [8:0] bin_sum = {1'b0, a} + {1'b0, bsel} + {8'b0, fC};
    wire       bin_v   = (a[7] == bsel[7]) && (bin_sum[7] != a[7]);

    // decimal ADC
    wire [4:0] dal0 = {1'b0, a[3:0]} + {1'b0, din[3:0]} + {4'b0, fC};
    wire [4:0] dal  = (dal0 > 5'd9) ? (((dal0 + 5'd6) & 5'h0F) + 5'h10) : dal0;
    wire [8:0] dsum = {1'b0, a[7:4], 4'b0} + {1'b0, din[7:4], 4'b0} + {4'b0, dal};
    wire [8:0] sa   = {a[7],   a[7:4],   4'b0};      // sign-extended high nibble
    wire [8:0] sb   = {din[7], din[7:4], 4'b0};
    wire [8:0] ssum = sa + sb + {4'b0, dal};
    wire       dadc_v = ssum[8] ^ ssum[7];
    wire [8:0] dres   = (dsum >= 9'h0A0) ? (dsum + 9'h060) : dsum;

    // decimal SBC (flags come from the binary subtraction)
    wire [5:0] sl0  = {2'b0, a[3:0]} - {2'b0, din[3:0]} + {5'b0, fC} - 6'd1;
    wire [5:0] sl   = sl0[5] ? ({2'b0, (sl0[3:0] - 4'd6)} - 6'd16) : sl0;
    wire [9:0] sh0  = {2'b0, a[7:4], 4'b0} - {2'b0, din[7:4], 4'b0} + {{4{sl[5]}}, sl};
    wire [9:0] sh   = sh0[9] ? (sh0 - 10'h060) : sh0;

    // --- compare
    reg  [7:0] cmp_r;
    always @* case (cc)
        2'b01:   cmp_r = a;
        default: cmp_r = (aaa == 3'd7) ? x : y;       // CPX / CPY
    endcase
    wire [8:0] cmp_d = {1'b0, cmp_r} - {1'b0, din};

    // --- shifts / INC / DEC (accumulator and memory forms)
    wire [7:0] rmw_src = (grp == G_IMP) ? a : tmp;
    reg  [7:0] rmw_res;
    reg        rmw_c;
    always @* begin
        rmw_c = fC;
        case (aaa)
            3'd0: {rmw_c, rmw_res} = {rmw_src, 1'b0};            // ASL
            3'd1: {rmw_c, rmw_res} = {rmw_src, fC};              // ROL
            3'd2: {rmw_res, rmw_c} = {1'b0, rmw_src};            // LSR
            3'd3: {rmw_res, rmw_c} = {fC, rmw_src};              // ROR
            3'd6: rmw_res = rmw_src - 8'd1;                      // DEC
            default: rmw_res = rmw_src + 8'd1;                   // INC
        endcase
    end
    wire rmw_is_shift = (aaa <= 3'd3);

    // --- branch condition & target
    reg br_taken;
    always @* begin
        case (ir[7:6])
            2'b00: br_taken = (fN == ir[5]);
            2'b01: br_taken = (fV == ir[5]);
            2'b10: br_taken = (fC == ir[5]);
            default: br_taken = (fZ == ir[5]);
        endcase
    end
    wire [15:0] br_target = pc + {{8{tmp[7]}}, tmp};
    wire        br_cross  = (br_target[15:8] != pc[15:8]);

    // --- who is being stored by a STA/STX/STY
    wire [7:0] store_val = (cc == 2'b01) ? a : (cc == 2'b10) ? x : y;

    // --- status byte for pushes
    wire [7:0] p_push_brk = {fN, fV, 1'b1, 1'b1, fD, fI, fZ, fC};
    wire [7:0] p_push_int = {fN, fV, 1'b1, 1'b0, fD, fI, fZ, fC};

    // does the current cycle complete a "read" instruction?
    wire rd_now = (grp == G_MEM) && (cls == K_READ) && (
                     (mode == M_IMM && t == 4'd1) ||
                     (t == 4'd8) ||
                     ((mode == M_ABX || mode == M_ABY) && t == 4'd3 && !crossed) ||
                     (mode == M_IZY && t == 4'd4 && !crossed));

    // ------------------------------------------------------------ bus (comb)
    wire [15:0] vec_addr = (vec == 2'd0) ? 16'hFFFA :
                           (vec == 2'd1) ? 16'hFFFC : 16'hFFFE;

    always @* begin
        addr = pc;  dout = 8'h00;  we = 1'b0;
        if (t == 4'd0) begin
            addr = pc;
        end else case (grp)
            G_IMP, G_BR, G_JMPA: addr = pc;
            G_PUSH: begin
                if (t == 4'd2) begin addr = {8'h01, sp}; we = 1'b1;
                                     dout = (ir == 8'h48) ? a : p_push_brk; end
            end
            G_PULL: if (t != 4'd1) addr = {8'h01, sp};
            G_JSR: case (t)
                4'd1: addr = pc;
                4'd2: addr = {8'h01, sp};
                4'd3: begin addr = {8'h01, sp}; we = 1'b1; dout = pc[15:8]; end
                4'd4: begin addr = {8'h01, sp}; we = 1'b1; dout = pc[7:0];  end
                default: addr = pc;
            endcase
            G_RTS: case (t)
                4'd1, 4'd5: addr = pc;
                default:    addr = {8'h01, sp};
            endcase
            G_RTI: if (t != 4'd1) addr = {8'h01, sp};
            G_BRK: case (t)
                4'd1: addr = pc;
                4'd2: begin addr = {8'h01, sp}; we = !rst_seq; dout = pc[15:8]; end
                4'd3: begin addr = {8'h01, sp}; we = !rst_seq; dout = pc[7:0];  end
                4'd4: begin addr = {8'h01, sp}; we = !rst_seq;
                            dout = intr ? p_push_int : p_push_brk; end
                4'd5: addr = vec_addr;
                default: addr = vec_addr + 16'd1;
            endcase
            G_JMPI: case (t)
                4'd3: addr = {adh, adl};
                4'd4: addr = {adh, adl + 8'd1};          // famous NMOS page-wrap bug
                default: addr = pc;
            endcase
            default: begin                                  // G_MEM
                case (t)
                    4'd1: addr = pc;
                    4'd2: case (mode)
                              M_ZPX, M_ZPY, M_IZX: addr = {8'h00, adl};   // dummy read
                              M_IZY:               addr = {8'h00, adl};
                              default:             addr = pc;             // ABS high byte
                          endcase
                    4'd3: case (mode)
                              M_ABX, M_ABY: addr = {adh, adl};            // maybe wrong page
                              M_IZX:        addr = {8'h00, adl};
                              M_IZY:        addr = {8'h00, adl + 8'd1};   // pointer high byte
                              default:             addr = pc;
                          endcase
                    4'd4: case (mode)
                              M_IZX: addr = {8'h00, adl + 8'd1};
                              M_IZY: addr = {adh, adl};
                              default: addr = pc;
                          endcase
                    4'd5: addr = {adh, adl};
                    default: begin                         // 8, 9, 10
                        addr = {adh, adl};
                        if (t == 4'd8 && cls == K_WRITE) begin we = 1'b1; dout = store_val; end
                        if (t == 4'd9)  begin we = 1'b1; dout = tmp; end
                        if (t == 4'd10) begin we = 1'b1; dout = rmw_res; end
                    end
                endcase
            end
        endcase
    end

    // -------------------------------------------------------------- helpers
    task set_nz(input [7:0] v);
        begin fN <= v[7]; fZ <= (v == 8'h00); end
    endtask

    // ------------------------------------------------------------ sequencer
    always @(posedge clk) begin
        nmi_q <= nmi;

        if (reset) begin
            rst_pend <= 1'b1;  nmi_pend <= 1'b0;
            t <= 4'd0;  sp <= 8'h00;
            a <= 8'h00; x <= 8'h00; y <= 8'h00;
            fN <= 0; fV <= 0; fD <= 0; fI <= 1; fZ <= 0; fC <= 0;
            ir <= 8'hEA; intr <= 0; rst_seq <= 0; vec <= 2'd1;
            crossed <= 0; pc <= 16'h0000;
        end else if (ce) begin
            // =================================================== opcode fetch
            if (t == 4'd0) begin
                if (rst_pend) begin
                    rst_pend <= 1'b0; intr <= 1; rst_seq <= 1; vec <= 2'd1;
                    ir <= 8'h00; t <= 4'd1;
                end else if (nmi_pend) begin
                    nmi_pend <= 1'b0; intr <= 1; rst_seq <= 0; vec <= 2'd0;
                    ir <= 8'h00; t <= 4'd1;
                end else if (irq && !fI) begin
                    intr <= 1; rst_seq <= 0; vec <= 2'd2;
                    ir <= 8'h00; t <= 4'd1;
                end else begin
                    intr <= 0; rst_seq <= 0; vec <= 2'd2;
                    ir <= din; pc <= pc + 16'd1; t <= 4'd1;
                end
            end else begin
            // ===================================================== execution
            case (grp)
            // ------------------------------------------------------ implied
            G_IMP: begin
                t <= 4'd0;
                case (ir)
                    8'h0A, 8'h2A, 8'h4A, 8'h6A: begin
                        a <= rmw_res; fC <= rmw_c; set_nz(rmw_res); end
                    8'h8A: begin a <= x; set_nz(x); end                 // TXA
                    8'hAA: begin x <= a; set_nz(a); end                 // TAX
                    8'h98: begin a <= y; set_nz(y); end                 // TYA
                    8'hA8: begin y <= a; set_nz(a); end                 // TAY
                    8'hBA: begin x <= sp; set_nz(sp); end               // TSX
                    8'h9A: sp <= x;                                     // TXS
                    8'hE8: begin x <= x + 8'd1; set_nz(x + 8'd1); end   // INX
                    8'hC8: begin y <= y + 8'd1; set_nz(y + 8'd1); end   // INY
                    8'hCA: begin x <= x - 8'd1; set_nz(x - 8'd1); end   // DEX
                    8'h88: begin y <= y - 8'd1; set_nz(y - 8'd1); end   // DEY
                    8'h18: fC <= 1'b0;   8'h38: fC <= 1'b1;
                    8'h58: fI <= 1'b0;   8'h78: fI <= 1'b1;
                    8'hB8: fV <= 1'b0;
                    8'hD8: fD <= 1'b0;   8'hF8: fD <= 1'b1;
                    default: ;                                          // NOP
                endcase
            end
            // ------------------------------------------------------ branch
            G_BR: case (t)
                4'd1: begin tmp <= din; pc <= pc + 16'd1;
                            t <= br_taken ? 4'd2 : 4'd0; end
                4'd2: begin
                    if (br_cross) begin
                        pc <= {pc[15:8], br_target[7:0]};
                        adh <= br_target[15:8]; t <= 4'd3;
                    end else begin pc <= br_target; t <= 4'd0; end
                end
                default: begin pc <= {adh, pc[7:0]}; t <= 4'd0; end
            endcase
            // -------------------------------------------------- PHA / PHP
            G_PUSH: case (t)
                4'd1: t <= 4'd2;
                default: begin sp <= sp - 8'd1; t <= 4'd0; end
            endcase
            // -------------------------------------------------- PLA / PLP
            G_PULL: case (t)
                4'd1: t <= 4'd2;
                4'd2: begin sp <= sp + 8'd1; t <= 4'd3; end
                default: begin
                    if (ir == 8'h68) begin a <= din; set_nz(din); end
                    else begin fN<=din[7]; fV<=din[6]; fD<=din[3]; fI<=din[2];
                               fZ<=din[1]; fC<=din[0]; end
                    t <= 4'd0;
                end
            endcase
            // ------------------------------------------------------- JSR
            G_JSR: case (t)
                4'd1: begin adl <= din; pc <= pc + 16'd1; t <= 4'd2; end
                4'd2: t <= 4'd3;
                4'd3: begin sp <= sp - 8'd1; t <= 4'd4; end
                4'd4: begin sp <= sp - 8'd1; t <= 4'd5; end
                default: begin pc <= {din, adl}; t <= 4'd0; end
            endcase
            // ------------------------------------------------------- RTS
            G_RTS: case (t)
                4'd1: t <= 4'd2;
                4'd2: begin sp <= sp + 8'd1; t <= 4'd3; end
                4'd3: begin pc[7:0] <= din; sp <= sp + 8'd1; t <= 4'd4; end
                4'd4: begin pc[15:8] <= din; t <= 4'd5; end
                default: begin pc <= pc + 16'd1; t <= 4'd0; end
            endcase
            // ------------------------------------------------------- RTI
            G_RTI: case (t)
                4'd1: t <= 4'd2;
                4'd2: begin sp <= sp + 8'd1; t <= 4'd3; end
                4'd3: begin fN<=din[7]; fV<=din[6]; fD<=din[3]; fI<=din[2];
                            fZ<=din[1]; fC<=din[0]; sp <= sp + 8'd1; t <= 4'd4; end
                4'd4: begin adl <= din; sp <= sp + 8'd1; t <= 4'd5; end
                default: begin pc <= {din, adl}; t <= 4'd0; end
            endcase
            // -------------------------------- BRK / IRQ / NMI / RESET
            G_BRK: case (t)
                4'd1: begin if (!intr) pc <= pc + 16'd1; t <= 4'd2; end
                4'd2: begin sp <= sp - 8'd1; t <= 4'd3; end
                4'd3: begin sp <= sp - 8'd1; t <= 4'd4; end
                4'd4: begin sp <= sp - 8'd1; fI <= 1'b1; t <= 4'd5; end
                4'd5: begin adl <= din; t <= 4'd6; end
                default: begin pc <= {din, adl}; t <= 4'd0; end
            endcase
            // ------------------------------------------------------ JMP abs
            G_JMPA: case (t)
                4'd1: begin adl <= din; pc <= pc + 16'd1; t <= 4'd2; end
                default: begin pc <= {din, adl}; t <= 4'd0; end
            endcase
            // ------------------------------------------------------ JMP (ind)
            G_JMPI: case (t)
                4'd1: begin adl <= din; pc <= pc + 16'd1; t <= 4'd2; end
                4'd2: begin adh <= din; pc <= pc + 16'd1; t <= 4'd3; end
                4'd3: begin tmp <= din; t <= 4'd4; end
                default: begin pc <= {din, tmp}; t <= 4'd0; end
            endcase
            // ---------------------------------------- memory-operand group
            default: begin
                case (t)
                4'd1: begin
                    if (mode == M_IMM) begin pc <= pc + 16'd1; t <= 4'd0; end  // executed in rd_now section
                    else begin
                        adl <= din; adh <= 8'h00; pc <= pc + 16'd1;
                        case (mode)
                            M_ZP:  t <= 4'd8;
                            default: t <= 4'd2;
                        endcase
                    end
                end
                4'd2: case (mode)
                    M_ZPX, M_ZPY: begin adl <= adl + idx; t <= 4'd8; end
                    M_ABS:        begin adh <= din; pc <= pc + 16'd1; t <= 4'd8; end
                    M_ABX, M_ABY: begin adh <= din; pc <= pc + 16'd1;
                                        {crossed, adl} <= {1'b0, adl} + {1'b0, idx};
                                        t <= 4'd3; end
                    M_IZX:        begin adl <= adl + x; t <= 4'd3; end
                    M_IZY:        begin tmp <= din; t <= 4'd3; end
                    default: t <= 4'd0;
                endcase
                4'd3: case (mode)
                    M_ABX, M_ABY: begin
                        if (cls == K_READ && !crossed) t <= 4'd0;    // rd_now handles it
                        else begin adh <= adh + {7'b0, crossed}; t <= 4'd8; end
                    end
                    M_IZX: begin tmp <= din; t <= 4'd4; end
                    M_IZY: begin adh <= din;
                                 {crossed, adl} <= {1'b0, tmp} + {1'b0, y}; t <= 4'd4; end
                    default: t <= 4'd0;
                endcase
                4'd4: case (mode)
                    M_IZX: begin adh <= din; adl <= tmp; t <= 4'd8; end
                    M_IZY: begin
                        if (cls == K_READ && !crossed) t <= 4'd0;
                        else begin adh <= adh + {7'b0, crossed}; t <= 4'd8; end
                    end
                    default: t <= 4'd0;
                endcase
                4'd8: case (cls)
                    K_RMW:   begin tmp <= din; t <= 4'd9; end
                    default: t <= 4'd0;                    // READ / WRITE finish here
                endcase
                4'd9:  t <= 4'd10;
                default: begin                              // t == 10: write result
                    set_nz(rmw_res);
                    if (rmw_is_shift) fC <= rmw_c;
                    t <= 4'd0;
                end
                endcase
            end
            endcase

            // ------------------------------- completion of read-type opcodes
            if (rd_now) begin
                if (cc == 2'b01) begin
                    case (aaa)
                        3'd0: begin a <= a | din;  set_nz(a | din);  end   // ORA
                        3'd1: begin a <= a & din;  set_nz(a & din);  end   // AND
                        3'd2: begin a <= a ^ din;  set_nz(a ^ din);  end   // EOR
                        3'd5: begin a <= din;      set_nz(din);      end   // LDA
                        3'd6: begin fC <= cmp_d[8] == 1'b0; set_nz(cmp_d[7:0]); end // CMP
                        default: begin                                        // ADC / SBC
                            if (fD) begin
                                if (!is_sbc) begin
                                    a  <= dres[7:0]; fC <= dres[8];
                                    fN <= dsum[7];   fV <= dadc_v;
                                    fZ <= (bin_sum[7:0] == 8'h00);
                                end else begin
                                    a  <= sh[7:0];   fC <= bin_sum[8];
                                    fN <= bin_sum[7]; fV <= bin_v;
                                    fZ <= (bin_sum[7:0] == 8'h00);
                                end
                            end else begin
                                a  <= bin_sum[7:0]; fC <= bin_sum[8];
                                fN <= bin_sum[7];   fV <= bin_v;
                                fZ <= (bin_sum[7:0] == 8'h00);
                            end
                        end
                    endcase
                end else if (cc == 2'b10) begin
                    x <= din; set_nz(din);                                  // LDX
                end else begin
                    case (aaa)
                        3'd1: begin fZ <= ((a & din) == 8'h00); fN <= din[7]; fV <= din[6]; end // BIT
                        3'd5: begin y <= din; set_nz(din); end                                  // LDY
                        default: begin fC <= cmp_d[8] == 1'b0; set_nz(cmp_d[7:0]); end          // CPX / CPY
                    endcase
                end
            end
            end // t != 0
        end // ce

        // NMI is edge sensitive: latch it last so it can't be lost
        if (!reset && nmi && !nmi_q) nmi_pend <= 1'b1;
    end
endmodule
