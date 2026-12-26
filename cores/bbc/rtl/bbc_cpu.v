// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the processor. One module for the 6502A of the Model B / B+ (c02 = 0, with the undocumented opcodes) and the 65C12 of the Master 128
// and the 65C102 of the second processor (c02 = 1). Written for this project; every bus cycle is checked against SingleStepTests (sim/cpu).
//
// The bus: addr / we / dout belong to the running cycle and are registers. A clock with ce = 1 ends the cycle: din is taken, and the next cycle's address
// stands after that clock edge. The caller stretches a cycle by holding ce low.
// Interrupts: irq_n and nmi_n are sampled at the end of each cycle; an instruction asks at the end of its last cycle what the sample at the end of the cycle
// before it was (the 6502's "penultimate cycle" rule), a taken branch that crosses no page looks one cycle further back.
`timescale 1ns / 1ps
module bbc_cpu (
    input  wire        clk,
    input  wire        ce,
    input  wire        reset,           // synchronous; the reset sequence starts when it falls
    input  wire        c02,
    input  wire        irq_n,
    input  wire        nmi_n,
    input  wire [7:0]  din,
    output reg  [15:0] addr = 16'd0,
    output reg  [7:0]  dout = 8'd0,
    output reg         we = 1'b0,
    output reg         sync = 1'b0,     // the running cycle fetches an opcode
    output wire        vpull,           // the running cycle reads a vector
    output wire [15:0] pc_o,
    // test access: load the registers (simulation only; tie load to 0)
    input  wire        load,
    input  wire [55:0] load_r,          // {pc, s, a, x, y, p}
    output wire [55:0] regs
);
    // ------------------------------------------------------------ registers
    reg [15:0] pc = 16'd0;
    reg [7:0]  a = 8'd0, x = 8'd0, y = 8'd0, s = 8'd0;
    reg        fn = 1'b0, fv = 1'b0, fd = 1'b0, fi = 1'b1, fz = 1'b0, fc = 1'b0;
    reg [7:0]  ir = 8'd0;
    reg [7:0]  adl = 8'd0, adh = 8'd0;  // address latch
    reg [7:0]  dl = 8'd0;               // data / pointer latch
    reg        cy = 1'b0;               // carry of the index addition
    reg [5:0]  st = 6'd0;
    reg [2:0]  nopc = 3'd0;
    reg        intr = 1'b0, is_rst = 1'b0, is_nmi = 1'b0;
    reg        do_int = 1'b0, do_nmi = 1'b0;
    reg        nmi_l = 1'b1, nmi_pend = 1'b0;
    reg        irq_q = 1'b0, nmi_q = 1'b0, irq_qq = 1'b0, nmi_qq = 1'b0;
    wire [7:0] p = {fn, fv, 1'b1, 1'b1, fd, fi, fz, fc};
    assign pc_o = pc;
    assign regs = {pc, s, a, x, y, p};

    localparam [5:0] T0 = 6'd0, T1 = 6'd1, ZPI = 6'd2, AHI = 6'd3, IXF = 6'd4, IXD = 6'd5, ILO = 6'd6, IHI = 6'd7, DAT = 6'd8, RM1 = 6'd9, RM2 = 6'd10,
                     BR1 = 6'd11, BR2 = 6'd12, STK = 6'd13, PSH = 6'd14, PLL = 6'd15, JS2 = 6'd16, JS3 = 6'd17, JS4 = 6'd18, JS5 = 6'd19, RT2 = 6'd20,
                     RT3 = 6'd21, RT4 = 6'd22, RT5 = 6'd23, JI1 = 6'd24, JI2 = 6'd25, JI3 = 6'd26, BK5 = 6'd27, BK6 = 6'd28, DEC = 6'd29, NPX = 6'd30, BK4 = 6'd31, JI4 = 6'd32;
    assign vpull = (st == BK5) | (st == BK6);

    // ------------------------------------------------------------ decode
    // mode
    localparam [3:0] M_IMP = 4'd0, M_IMM = 4'd1, M_ZP = 4'd2, M_ZPX = 4'd3, M_ZPY = 4'd4, M_ABS = 4'd5, M_ABX = 4'd6, M_ABY = 4'd7, M_INX = 4'd8, M_INY = 4'd9,
                     M_IZP = 4'd10, M_REL = 4'd11, M_SPC = 4'd12;
    // read operations (the last cycle's byte)
    localparam [4:0] R_NOP = 5'd0, R_ORA = 5'd1, R_AND = 5'd2, R_EOR = 5'd3, R_ADC = 5'd4, R_SBC = 5'd5, R_CMP = 5'd6, R_CPX = 5'd7, R_CPY = 5'd8, R_BIT = 5'd9,
                     R_LDA = 5'd10, R_LDX = 5'd11, R_LDY = 5'd12, R_LAX = 5'd13, R_ANC = 5'd14, R_ALR = 5'd15, R_ARR = 5'd16, R_XAA = 5'd17, R_LXA = 5'd18,
                     R_SBX = 5'd19, R_LAS = 5'd20, R_BTI = 5'd21;
    // read-modify-write
    localparam [2:0] W_ASL = 3'd0, W_ROL = 3'd1, W_LSR = 3'd2, W_ROR = 3'd3, W_TSB = 3'd4, W_TRB = 3'd5, W_DEC = 3'd6, W_INC = 3'd7;
    // stores
    localparam [3:0] S_A = 4'd0, S_X = 4'd1, S_Y = 4'd2, S_Z = 4'd3, S_AX = 4'd4, S_AHX = 4'd5, S_SHX = 4'd6, S_SHY = 4'd7, S_TAS = 4'd8;

    reg [3:0] mode;
    reg [4:0] rop;
    reg [2:0] wop;
    reg [3:0] sop;
    reg       is_w, is_rmw;             // store, read-modify-write
    wire [2:0] ga = ir[7:5], gb = ir[4:2];
    always @* begin
        mode = M_IMP; rop = R_NOP; wop = ir[7:5]; sop = S_A; is_w = 1'b0; is_rmw = 1'b0;
        case (ir[1:0])
            2'b01: begin
                case (gb)
                    3'd0: mode = M_INX;
                    3'd1: mode = M_ZP;
                    3'd2: mode = M_IMM;
                    3'd3: mode = M_ABS;
                    3'd4: mode = M_INY;
                    3'd5: mode = M_ZPX;
                    3'd6: mode = M_ABY;
                    default: mode = M_ABX;
                endcase
                case (ga)
                    3'd0: rop = R_ORA;
                    3'd1: rop = R_AND;
                    3'd2: rop = R_EOR;
                    3'd3: rop = R_ADC;
                    3'd4: begin is_w = (gb != 3'd2); rop = c02 ? R_BTI : R_NOP; end
                    3'd5: rop = R_LDA;
                    3'd6: rop = R_CMP;
                    default: rop = R_SBC;
                endcase
            end
            2'b10: begin
                case (gb)
                    3'd0: begin mode = M_IMM; rop = (ga == 3'd5) ? R_LDX : R_NOP; end
                    3'd1, 3'd3, 3'd5, 3'd7: begin
                        mode = (gb == 3'd1) ? M_ZP : (gb == 3'd3) ? M_ABS : (gb == 3'd5) ? ((ga[2:1] == 2'b10) ? M_ZPY : M_ZPX) : (ga == 3'd5) ? M_ABY : M_ABX;
                        if (ga == 3'd4) begin
                            is_w = 1'b1; sop = S_X;
                            if (gb == 3'd7) begin sop = c02 ? S_Z : S_SHX; mode = c02 ? M_ABX : M_ABY; end
                        end else if (ga == 3'd5) rop = R_LDX;
                        else is_rmw = 1'b1;
                    end
                    3'd4: begin                 // CMOS: (zp); NMOS: the processor stops
                        mode = c02 ? M_IZP : M_SPC;
                        case (ga)
                            3'd0: rop = R_ORA;
                            3'd1: rop = R_AND;
                            3'd2: rop = R_EOR;
                            3'd3: rop = R_ADC;
                            3'd4: is_w = 1'b1;
                            3'd5: rop = R_LDA;
                            3'd6: rop = R_CMP;
                            default: rop = R_SBC;
                        endcase
                    end
                    default: mode = M_IMP;
                endcase
            end
            2'b11: begin                        // NMOS only (the CMOS ones are one-cycle NOPs, handled in T0)
                case (gb)
                    3'd0: mode = M_INX;
                    3'd1: mode = M_ZP;
                    3'd2: mode = M_IMM;
                    3'd3: mode = M_ABS;
                    3'd4: mode = M_INY;
                    3'd5: mode = (ga[2:1] == 2'b10) ? M_ZPY : M_ZPX;
                    3'd6: mode = M_ABY;
                    default: mode = (ga[2:1] == 2'b10) ? M_ABY : M_ABX;
                endcase
                if (gb == 3'd2) begin
                    case (ga)
                        3'd0, 3'd1: rop = R_ANC;
                        3'd2: rop = R_ALR;
                        3'd3: rop = R_ARR;
                        3'd4: rop = R_XAA;
                        3'd5: rop = R_LXA;
                        3'd6: rop = R_SBX;
                        default: rop = R_SBC;
                    endcase
                end else if (ga == 3'd4) begin
                    is_w = 1'b1;
                    sop = (gb == 3'd4 || gb == 3'd7) ? S_AHX : (gb == 3'd6) ? S_TAS : S_AX;
                end else if (ga == 3'd5) rop = (gb == 3'd6) ? R_LAS : R_LAX;
                else begin
                    is_rmw = 1'b1;
                    case (ga)                   // the second half of the undocumented pairs
                        3'd0: rop = R_ORA;
                        3'd1: rop = R_AND;
                        3'd2: rop = R_EOR;
                        3'd3: rop = R_ADC;
                        3'd6: rop = R_CMP;
                        default: rop = R_SBC;
                    endcase
                end
            end
            default: begin
                case (gb)
                    3'd0: begin
                        if (ga == 3'd4) mode = c02 ? M_REL : M_IMM;
                        else if (ga >= 3'd5) mode = M_IMM;
                        else mode = M_SPC;
                        rop = (ga == 3'd5) ? R_LDY : (ga == 3'd6) ? R_CPY : (ga == 3'd7) ? R_CPX : R_NOP;
                    end
                    3'd1, 3'd3: begin
                        mode = (gb == 3'd1) ? M_ZP : M_ABS;
                        case (ga)
                            3'd0: if (c02) begin is_rmw = 1'b1; wop = W_TSB; end
                            3'd1: rop = R_BIT;
                            3'd2: if (gb == 3'd3) mode = M_SPC;             // JMP
                            3'd3: if (gb == 3'd3) mode = M_SPC; else if (c02) begin is_w = 1'b1; sop = S_Z; end
                            3'd4: begin is_w = 1'b1; sop = S_Y; end
                            3'd5: rop = R_LDY;
                            3'd6: rop = R_CPY;
                            default: rop = R_CPX;
                        endcase
                    end
                    3'd4: mode = M_REL;
                    3'd5: begin
                        mode = M_ZPX;
                        case (ga)
                            3'd0: if (c02) begin is_rmw = 1'b1; wop = W_TRB; mode = M_ZP; end
                            3'd1: if (c02) rop = R_BIT;
                            3'd3: if (c02) begin is_w = 1'b1; sop = S_Z; end
                            3'd4: begin is_w = 1'b1; sop = S_Y; end
                            3'd5: rop = R_LDY;
                            default: ;
                        endcase
                    end
                    3'd7: begin
                        mode = M_ABX;
                        case (ga)
                            3'd0: if (c02) begin is_rmw = 1'b1; wop = W_TRB; mode = M_ABS; end
                            3'd1: if (c02) rop = R_BIT;
                            3'd2: if (c02) mode = M_SPC;                   // 5C: eight cycles
                            3'd3: if (c02) mode = M_SPC;                   // JMP (abs,X)
                            3'd4: begin is_w = 1'b1; sop = c02 ? S_Z : S_SHY; if (c02) mode = M_ABS; end
                            3'd5: rop = R_LDY;
                            default: if (c02) mode = M_ABS;                // DC, FC: four cycles, no indexing
                        endcase
                    end
                    default: mode = M_IMP;
                endcase
            end
        endcase
    end

    // ------------------------------------------------------------ the arithmetic
    wire [7:0] sh_in = (st == RM1) ? dl : a;
    reg  [7:0] sh_out;
    reg        sh_c;
    reg  [2:0] sh_op;
    always @* begin
        sh_op = (st == RM1) ? wop : ir[7:5];
        sh_c = fc;
        case (sh_op)
            W_ASL: {sh_c, sh_out} = {sh_in, 1'b0};
            W_ROL: {sh_c, sh_out} = {sh_in, fc};
            W_LSR: {sh_out, sh_c} = {1'b0, sh_in};
            W_ROR: {sh_out, sh_c} = {fc, sh_in};
            W_TSB: sh_out = sh_in | a;
            W_TRB: sh_out = sh_in & ~a;
            W_DEC: sh_out = sh_in - 8'd1;
            default: sh_out = sh_in + 8'd1;
        endcase
    end

    wire [7:0] opb = (st == RM2) ? dout : (st == DEC) ? dl : din;
    wire       sub = (rop == R_SBC);
    wire [7:0] addb = sub ? ~opb : opb;
    wire [4:0] lo5 = {1'b0, a[3:0]} + {1'b0, addb[3:0]} + {4'd0, fc};
    wire [8:0] bin9 = {1'b0, a} + {1'b0, addb} + {8'd0, fc};
    // BCD addition
    wire       a_hc = (lo5 > 5'd9);
    wire [3:0] a_lo = a_hc ? lo5[3:0] + 4'd6 : lo5[3:0];
    wire [4:0] a_hi = {1'b0, a[7:4]} + {1'b0, opb[7:4]} + {4'd0, a_hc};
    wire       a_c  = (a_hi > 5'd9);
    wire [3:0] a_hd = a_c ? a_hi[3:0] + 4'd6 : a_hi[3:0];
    wire       a_v  = (~(a[7] ^ opb[7])) & (a[7] ^ a_hi[3]);
    // BCD subtraction
    wire       s_lb = ~lo5[4];                                              // borrow out of the low digit
    wire [3:0] s_lo = s_lb ? lo5[3:0] - 4'd6 : lo5[3:0];
    wire [4:0] s_hi = {1'b0, a[7:4]} - {1'b0, opb[7:4]} - {4'd0, s_lb};
    wire [3:0] s_hd = s_hi[4] ? s_hi[3:0] - 4'd6 : s_hi[3:0];
    // the CMOS parts correct the whole byte: a borrow out of the corrected low digit reaches the high one
    wire [7:0] c_s1 = bin9[8] ? bin9[7:0] : bin9[7:0] - 8'h60;
    wire [7:0] c_sd = s_lb ? c_s1 - 8'h06 : c_s1;
    wire       bin_v = (a[7] ^ bin9[7]) & (addb[7] ^ bin9[7]);
    reg  [7:0] add_r;
    reg        add_c, add_n, add_v, add_z;
    always @* begin
        add_r = bin9[7:0]; add_c = bin9[8]; add_v = bin_v; add_n = bin9[7]; add_z = (bin9[7:0] == 8'd0);
        if (fd) begin
            if (sub) add_r = c02 ? c_sd : {s_hd, s_lo};
            else begin
                add_r = {a_hd, a_lo}; add_c = a_c; add_v = a_v; add_n = a_hi[3];
            end
            if (c02) begin add_n = add_r[7]; add_z = (add_r == 8'd0); end
        end
    end
    wire [7:0] cmp_a = (rop == R_CPX) ? x : (rop == R_CPY) ? y : (rop == R_SBX) ? (a & x) : a;
    wire [8:0] cmp9 = {1'b0, cmp_a} + {1'b0, ~opb} + 9'd1;
    wire [7:0] and_r = a & opb;
    wire [7:0] arr_r = {fc, and_r[7:1]};

    // ------------------------------------------------------------ helpers for the sequencer
    wire [15:0] pc1 = pc + 16'd1;
    wire [8:0]  idx_x = {1'b0, din} + {1'b0, x};
    wire [8:0]  idx_y = {1'b0, din} + {1'b0, y};
    wire [8:0]  ilo_x = {1'b0, adl} + {1'b0, (mode == M_ABY) ? y : x};      // AHI: low byte + index
    wire [8:0]  iny_y = {1'b0, dl} + {1'b0, y};                             // IHI: pointer low + Y
    reg  [7:0]  st_val;
    always @* begin
        case (sop)
            S_A: st_val = a;
            S_X: st_val = x;
            S_Y: st_val = y;
            S_Z: st_val = 8'd0;
            default: st_val = a & x;
        endcase
    end
    // AHX, SHX, SHY, TAS: the register AND (high byte + 1)
    wire       sh_hi = (sop >= S_AHX);
    wire [7:0] sh_reg = (sop == S_SHX) ? x : (sop == S_SHY) ? y : (a & x);
    reg        take;
    always @* begin
        case (ir[7:6])
            2'd0: take = fn;
            2'd1: take = fv;
            2'd2: take = fc;
            default: take = fz;
        endcase
        take = (take == ir[5]) | (ir == 8'h80);
    end
    reg  [15:0] br_t;
    wire        irq_now = irq_q & ~fi;
    wire        dec_x = c02 & fd & (rop == R_ADC | rop == R_SBC);          // the CMOS parts' extra cycle in decimal mode
    wire        one_nop = c02 & (din[1:0] == 2'b11);                       // x3 x7 xB xF: one cycle
    reg  [15:0] np;                                                         // the next instruction's address
    reg         fin;                                                        // this cycle is the instruction's last
    reg         fin_br;

    always @(posedge clk) begin
        if (reset) begin
            st <= T1; ir <= 8'd0; intr <= 1'b1; is_rst <= 1'b1; is_nmi <= 1'b0; we <= 1'b0; sync <= 1'b0; addr <= 16'h00FF; s <= 8'd0;
            do_int <= 1'b0; do_nmi <= 1'b0; nmi_pend <= 1'b0; nmi_l <= 1'b1; fd <= 1'b0; fi <= 1'b1; irq_q <= 1'b0; nmi_q <= 1'b0; irq_qq <= 1'b0; nmi_qq <= 1'b0;
        end else if (load) begin
            {pc, s, a, x, y, fn, fv, fd, fi, fz, fc} <= {load_r[55:6], load_r[3:0]};
            addr <= load_r[55:40]; we <= 1'b0; sync <= 1'b1; st <= T0; do_int <= 1'b0; intr <= 1'b0; is_rst <= 1'b0; nmi_pend <= 1'b0;
        end else if (ce) begin
            fin = 1'b0; fin_br = 1'b0; np = pc;
            we <= 1'b0; sync <= 1'b0;
            nmi_l <= nmi_n;
            if (nmi_l & ~nmi_n) nmi_pend <= 1'b1;
            irq_q <= ~irq_n; irq_qq <= irq_q;
            nmi_q <= nmi_pend | (nmi_l & ~nmi_n); nmi_qq <= nmi_q;
            case (st)
                T0: begin
                    if (do_int) begin
                        ir <= 8'd0; intr <= 1'b1; is_nmi <= do_nmi; st <= T1; addr <= pc;
                    end else if (one_nop) begin
                        pc <= pc1; np = pc1; fin = 1'b1;
                    end else begin
                        ir <= din; intr <= 1'b0; pc <= pc1; addr <= pc1; st <= T1;
                    end
                end
                T1: case (mode)
                    M_IMP: begin
                        fin = 1'b1;
                        case (ir)
                            8'h0A, 8'h2A, 8'h4A, 8'h6A: begin a <= sh_out; fc <= sh_c; fn <= sh_out[7]; fz <= (sh_out == 8'd0); end
                            8'h1A: if (c02) begin a <= a + 8'd1; fn <= (a + 8'd1) >> 7; fz <= (a == 8'hFF); end
                            8'h3A: if (c02) begin a <= a - 8'd1; fn <= (a - 8'd1) >> 7; fz <= (a == 8'h01); end
                            8'hCA: begin x <= x - 8'd1; fn <= (x - 8'd1) >> 7; fz <= (x == 8'h01); end
                            8'h88: begin y <= y - 8'd1; fn <= (y - 8'd1) >> 7; fz <= (y == 8'h01); end
                            8'hE8: begin x <= x + 8'd1; fn <= (x + 8'd1) >> 7; fz <= (x == 8'hFF); end
                            8'hC8: begin y <= y + 8'd1; fn <= (y + 8'd1) >> 7; fz <= (y == 8'hFF); end
                            8'hAA: begin x <= a; fn <= a[7]; fz <= (a == 8'd0); end
                            8'hA8: begin y <= a; fn <= a[7]; fz <= (a == 8'd0); end
                            8'h8A: begin a <= x; fn <= x[7]; fz <= (x == 8'd0); end
                            8'h98: begin a <= y; fn <= y[7]; fz <= (y == 8'd0); end
                            8'hBA: begin x <= s; fn <= s[7]; fz <= (s == 8'd0); end
                            8'h9A: s <= x;
                            8'h18: fc <= 1'b0;
                            8'h38: fc <= 1'b1;
                            8'h58: fi <= 1'b0;
                            8'h78: fi <= 1'b1;
                            8'hB8: fv <= 1'b0;
                            8'hD8: fd <= 1'b0;
                            8'hF8: fd <= 1'b1;
                            8'h08, 8'h48: begin                             // PHP, PHA
                                fin = 1'b0; st <= PSH; addr <= {8'h01, s}; we <= 1'b1; dout <= ir[6] ? a : p; s <= s - 8'd1;
                            end
                            8'h28, 8'h68: begin fin = 1'b0; st <= STK; addr <= {8'h01, s}; s <= s + 8'd1; end
                            8'h5A, 8'hDA: if (c02) begin
                                fin = 1'b0; st <= PSH; addr <= {8'h01, s}; we <= 1'b1; dout <= ir[7] ? x : y; s <= s - 8'd1;
                            end
                            8'h7A, 8'hFA: if (c02) begin fin = 1'b0; st <= STK; addr <= {8'h01, s}; s <= s + 8'd1; end
                            default: ;
                        endcase
                    end
                    M_IMM: begin
                        pc <= pc1; np = pc1;
                        if (dec_x) begin st <= DEC; dl <= din; addr <= {8'd0, din}; end
                        else fin = 1'b1;
                    end
                    M_ZP: begin
                        pc <= pc1; adl <= din; adh <= 8'd0; addr <= {8'd0, din}; st <= DAT; we <= is_w; dout <= st_val;
                    end
                    M_ZPX, M_ZPY: begin
                        pc <= pc1; adl <= (mode == M_ZPX) ? idx_x[7:0] : idx_y[7:0]; adh <= 8'd0; st <= ZPI; addr <= {8'd0, din};
                    end
                    M_ABS, M_ABX, M_ABY: begin pc <= pc1; adl <= din; addr <= pc1; st <= AHI; end
                    M_INX: begin pc <= pc1; adl <= idx_x[7:0]; st <= IXD; addr <= {8'd0, din}; end
                    M_INY, M_IZP: begin pc <= pc1; adl <= din; addr <= {8'd0, din}; st <= ILO; end
                    M_REL: begin
                        pc <= pc1; np = pc1; dl <= din;
                        if (take) begin st <= BR1; addr <= pc1; end
                        else fin = 1'b1;
                    end
                    default: case (ir)                                      // M_SPC
                        8'h00: begin
                            if (!intr) pc <= pc1;
                            st <= JS3; addr <= {8'h01, s}; we <= ~is_rst; dout <= intr ? pc[15:8] : pc1[15:8]; s <= s - 8'd1;
                        end
                        8'h20: begin pc <= pc1; adl <= din; st <= JS2; addr <= {8'h01, s}; end
                        8'h40, 8'h60: begin st <= RT2; addr <= {8'h01, s}; s <= s + 8'd1; end
                        8'h4C, 8'h6C, 8'h7C: begin pc <= pc1; adl <= din; st <= AHI; addr <= pc1; end
                        8'h5C: begin pc <= pc1; adl <= din; st <= AHI; addr <= pc1; end
                        default: begin st <= NPX; nopc <= 3'd0; addr <= 16'hFFFF; end       // KIL: stays there
                    endcase
                endcase
                ZPI: begin addr <= {8'd0, adl}; st <= DAT; we <= is_w; dout <= st_val; end
                AHI: begin
                    adh <= din;
                    if (mode == M_SPC) begin
                        if (ir == 8'h4C) begin pc <= {din, adl}; np = {din, adl}; fin = 1'b1; end
                        else if (ir == 8'h5C) begin pc <= pc1; st <= NPX; nopc <= 3'd1; addr <= {8'hFF, adl}; end
                        else if (ir == 8'h7C) begin                         // JMP (abs,X): one cycle to index
                            st <= JI1; addr <= pc - 16'd1;
                            {adh, adl} <= {din, adl} + {8'd0, x};
                        end else begin st <= JI2; addr <= {din, adl}; end
                    end else begin
                        pc <= pc1;
                        if (mode == M_ABS) begin
                            addr <= (c02 && gb == 3'd7 && ga >= 3'd6 && ir[1:0] == 2'b00) ? pc : {din, adl}; st <= DAT; we <= is_w; dout <= st_val;      // DC, FC read nothing
                        end else begin
                            adl <= ilo_x[7:0]; cy <= ilo_x[8]; st <= IXF; addr <= {din, ilo_x[7:0]};
                            if (c02) begin
                                // the dummy read of the 65C12: the instruction's last byte when the page is crossed, else the address itself also before a
                                // write (Tom Seddon's timing tests 21, 31, 71 on a Master; the Synertek vectors have the last byte there too)
                                if (ilo_x[8]) addr <= pc;
                                if (!ilo_x[8] && is_rmw && wop < W_TSB) begin st <= DAT; end        // shifts: six cycles without a page crossing
                            end
                        end
                    end
                end
                IXD: begin addr <= {8'd0, adl}; st <= ILO; end
                ILO: begin dl <= din; addr <= {8'd0, adl + 8'd1}; st <= IHI; end
                IHI: begin
                    adh <= din;
                    if (mode == M_INY) begin
                        adl <= iny_y[7:0]; cy <= iny_y[8]; st <= IXF; addr <= (c02 && (iny_y[8] || is_w)) ? pc - 16'd1 : {din, iny_y[7:0]};
                    end else begin
                        adl <= dl; addr <= {din, dl}; st <= DAT; we <= is_w; dout <= st_val;
                    end
                end
                IXF: begin                                                  // the indexed address before its high byte is corrected
                    if (is_w || is_rmw || cy) begin
                        st <= DAT; adh <= adh + {7'd0, cy}; addr <= {adh + {7'd0, cy}, adl}; we <= is_w; dout <= st_val;
                        if (is_w && sh_hi) begin
                            dout <= sh_reg & (adh + 8'd1);
                            if (cy) addr <= {sh_reg & (adh + 8'd1), adl};
                            if (sop == S_TAS) s <= a & x;
                        end
                    end else if (dec_x) begin st <= DEC; dl <= din; end
                    else fin = 1'b1;
                end
                DAT: begin
                    if (is_rmw) begin st <= RM1; dl <= din; dout <= din; we <= ~c02; end
                    else if (!is_w && dec_x) begin st <= DEC; dl <= din; end
                    else fin = 1'b1;
                end
                RM1: begin
                    st <= RM2; we <= 1'b1; dout <= sh_out;
                    if (wop == W_TSB || wop == W_TRB) begin fz <= ((dl & a) == 8'd0); end
                    else if (wop[2]) begin fn <= sh_out[7]; fz <= (sh_out == 8'd0); end
                    else begin fc <= sh_c; fn <= sh_out[7]; fz <= (sh_out == 8'd0); end
                end
                RM2: fin = 1'b1;
                DEC: fin = 1'b1;
                BR1: begin
                    br_t = pc + {{8{dl[7]}}, dl};
                    if (br_t[15:8] != pc[15:8]) begin
                        st <= BR2; adl <= br_t[7:0]; adh <= br_t[15:8]; addr <= {pc[15:8], br_t[7:0]};
                    end else begin pc <= br_t; np = br_t; fin = 1'b1; fin_br = 1'b1; end
                end
                BR2: begin pc <= {adh, adl}; np = {adh, adl}; fin = 1'b1; end
                PSH: fin = 1'b1;
                STK: begin addr <= {8'h01, s}; st <= PLL; end
                PLL: begin
                    fin = 1'b1;
                    case (ir)
                        8'h28: {fn, fv, fd, fi, fz, fc} <= {din[7:6], din[3:0]};
                        8'h68: begin a <= din; fn <= din[7]; fz <= (din == 8'd0); end
                        8'h7A: begin y <= din; fn <= din[7]; fz <= (din == 8'd0); end
                        default: begin x <= din; fn <= din[7]; fz <= (din == 8'd0); end
                    endcase
                end
                JS2: begin st <= JS3; addr <= {8'h01, s}; we <= 1'b1; dout <= pc[15:8]; s <= s - 8'd1; end
                JS3: begin                                                  // PCH was pushed: PCL
                    addr <= {8'h01, s}; we <= ~is_rst; dout <= pc[7:0]; s <= s - 8'd1; st <= (ir == 8'h20) ? JS4 : BK4;
                end
                JS4: begin addr <= pc; st <= JS5; end
                JS5: begin pc <= {din, adl}; np = {din, adl}; fin = 1'b1; end
                BK4: begin addr <= {8'h01, s}; we <= ~is_rst; dout <= {fn, fv, 1'b1, ~intr, fd, fi, fz, fc}; s <= s - 8'd1; st <= BK5; adl <= 8'd0; end
                BK5: begin
                    // the first of the two vector reads is set up here: this state is entered with the push of P on the bus
                    if (adl == 8'd0) begin
                        adl <= 8'd1;
                        if (is_rst) addr <= 16'hFFFC;
                        else if (is_nmi | nmi_q | nmi_pend) begin addr <= 16'hFFFA; is_nmi <= 1'b1; nmi_pend <= 1'b0; nmi_q <= 1'b0; nmi_qq <= 1'b0; end
                        else addr <= 16'hFFFE;
                        fi <= 1'b1;
                        if (c02) fd <= 1'b0;
                    end else begin dl <= din; addr <= {addr[15:1], 1'b1}; st <= BK6; end
                end
                BK6: begin pc <= {din, dl}; np = {din, dl}; fin = 1'b1; intr <= 1'b0; is_rst <= 1'b0; is_nmi <= 1'b0; end
                RT2: begin addr <= {8'h01, s}; st <= (ir == 8'h40) ? RT3 : RT4; s <= s + 8'd1; end
                RT3: begin {fn, fv, fd, fi, fz, fc} <= {din[7:6], din[3:0]}; addr <= {8'h01, s}; st <= RT4; s <= s + 8'd1; end
                RT4: begin adl <= din; addr <= {8'h01, s}; st <= RT5; end
                RT5: begin
                    if (ir == 8'h40) begin pc <= {din, adl}; np = {din, adl}; fin = 1'b1; end
                    else begin pc <= {din, adl}; addr <= {din, adl}; st <= JI3; end
                end
                JI1: begin addr <= {adh, adl}; st <= JI2; end
                JI2: begin
                    dl <= din; st <= (c02 && ir == 8'h6C) ? JI4 : JI3;      // the CMOS parts fix the page wrap in one more cycle
                    addr <= (c02 && ir == 8'h7C) ? {adh, adl} + 16'd1 : {adh, adl + 8'd1};
                end
                JI4: begin st <= JI3; addr <= {adh, adl} + 16'd1; end
                JI3: begin
                    if (ir == 8'h60) begin pc <= pc1; np = pc1; fin = 1'b1; end
                    else begin pc <= {din, dl}; np = {din, dl}; fin = 1'b1; end
                end
                NPX: begin                                                  // 5C (CMOS) and KIL (NMOS)
                    addr <= 16'hFFFF;
                    if (nopc != 3'd0) begin
                        nopc <= nopc + 3'd1;
                        if (nopc == 3'd5) fin = 1'b1;
                    end
                end
                default: st <= T0;
            endcase

            if (fin) begin
                // the read operations take their byte in the last cycle
                if (st == DEC || st == RM2 || (!is_w && (st == DAT || st == IXF)) || (st == T1 && mode == M_IMM)) begin
                    if (st != RM2 || ir[1:0] == 2'b11) case (rop)
                        R_ORA: begin a <= a | opb; fn <= a[7] | opb[7]; fz <= ((a | opb) == 8'd0); end
                        R_AND: begin a <= and_r; fn <= and_r[7]; fz <= (and_r == 8'd0); end
                        R_EOR: begin a <= a ^ opb; fn <= a[7] ^ opb[7]; fz <= (a == opb); end
                        R_ADC, R_SBC: begin a <= add_r; fc <= add_c; fn <= add_n; fv <= add_v; fz <= add_z; end
                        R_CMP, R_CPX, R_CPY: begin fc <= cmp9[8]; fn <= cmp9[7]; fz <= (cmp9[7:0] == 8'd0); end
                        R_BIT: begin fn <= opb[7]; fv <= opb[6]; fz <= (and_r == 8'd0); end
                        R_BTI: fz <= (and_r == 8'd0);
                        R_LDA: begin a <= opb; fn <= opb[7]; fz <= (opb == 8'd0); end
                        R_LDX: begin x <= opb; fn <= opb[7]; fz <= (opb == 8'd0); end
                        R_LDY: begin y <= opb; fn <= opb[7]; fz <= (opb == 8'd0); end
                        R_LAX: begin a <= opb; x <= opb; fn <= opb[7]; fz <= (opb == 8'd0); end
                        R_ANC: begin a <= and_r; fn <= and_r[7]; fc <= and_r[7]; fz <= (and_r == 8'd0); end
                        R_ALR: begin a <= {1'b0, and_r[7:1]}; fc <= and_r[0]; fn <= 1'b0; fz <= (and_r[7:1] == 7'd0); end
                        R_ARR: begin
                            a <= arr_r; fn <= arr_r[7]; fz <= (arr_r == 8'd0); fv <= arr_r[6] ^ arr_r[5];
                            if (!fd) fc <= arr_r[6];
                            else begin
                                fv <= arr_r[6] ^ and_r[6];
                                if ({1'b0, and_r[3:0]} + {4'd0, and_r[0]} > 5'd5) a[3:0] <= arr_r[3:0] + 4'd6;
                                if ({1'b0, and_r[7:4]} + {4'd0, and_r[4]} > 5'd5) begin a[7:4] <= arr_r[7:4] + 4'd6; fc <= 1'b1; end
                                else fc <= 1'b0;
                            end
                        end
                        R_XAA: begin a <= (a | 8'hEE) & x & opb; fn <= ((a | 8'hEE) & x & opb) >> 7; fz <= (((a | 8'hEE) & x & opb) == 8'd0); end
                        R_LXA: begin a <= (a | 8'hEE) & opb; x <= (a | 8'hEE) & opb; fn <= ((a | 8'hEE) & opb) >> 7; fz <= (((a | 8'hEE) & opb) == 8'd0); end
                        R_SBX: begin x <= cmp9[7:0]; fc <= cmp9[8]; fn <= cmp9[7]; fz <= (cmp9[7:0] == 8'd0); end
                        R_LAS: begin a <= opb & s; x <= opb & s; s <= opb & s; fn <= opb[7] & s[7]; fz <= ((opb & s) == 8'd0); end
                        default: ;
                    endcase
                end
                st <= T0; addr <= np; we <= 1'b0; sync <= 1'b1;
                do_int <= fin_br ? ((irq_qq & ~fi) | nmi_qq) : (irq_now | nmi_q);
                do_nmi <= fin_br ? nmi_qq : nmi_q;
            end
        end
    end
endmodule
