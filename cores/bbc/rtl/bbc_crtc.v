// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the 6845 CRTC (Hitachi HD6845SP). Written for this project; the order of the chip's decisions in a character clock (latched "last line of the
// frame", vertical adjust, the dummy line of an interlaced field, vsync from any character, R6 seen in the middle of a line) follows jsbeeb's src/video.js
// (Matt Godbolt, GPL-3.0), whose rules are measured on real machines.
//
// ce ends a character clock. ma / ra / de / hs / vs / cur describe the running character. tt = the Video ULA shows teletext (its picture is two characters late).
`timescale 1ns / 1ps
module bbc_crtc (
    input  wire        clk,
    input  wire        reset,
    input  wire        ce,
    input  wire        tt,
    input  wire        wr,              // one clock: a write of the processor
    input  wire        a0,
    input  wire [7:0]  din,
    output reg  [7:0]  dout,
    input  wire        lpstb,           // light pen strobe, rising edge
    output wire [13:0] ma,
    output wire [4:0]  ra,
    output wire        de,              // the picture shows this character
    output wire        de_tt,           // the SAA5050 takes this character (no skew)
    output wire        de_v,            // vertical display on
    output reg         hs = 1'b0,
    output reg         vs = 1'b0,
    output wire        cur,             // the cursor starts at this character (R8's cursor skew not applied)
    output wire [1:0]  cskew,
    output wire        ilace_sv,        // interlace sync and video
    output wire        field,           // the field's parity (frame counter bit 0)
    output wire        half             // the field whose vsync stands in the middle of a line (interlace): its lines lie half a line lower
);
    reg [4:0] rsel = 5'd0;
    reg [7:0] r0 = 8'd127, r1 = 8'd80, r2 = 8'd98, r3 = 8'h28;
    reg [6:0] r4 = 7'd38, r6 = 7'd32, r7 = 7'd34;
    reg [4:0] r5 = 5'd0, r9 = 5'd7, r11 = 5'd8;
    reg [7:0] r8 = 8'd0;
    reg [6:0] r10 = 7'h67;
    reg [13:0] r12 = 14'h600, r14 = 14'd0, r16 = 14'd0;
    reg       lp_d = 1'b0;

    reg [7:0]  hc = 8'd0;
    reg [6:0]  vc = 7'd0;
    reg [4:0]  sl = 5'd0, va = 5'd0;
    reg [13:0] addr = 14'd0, ls = 14'd0, nls = 14'd0;
    reg [3:0]  hpc = 4'd0, vpc = 4'd0;
    reg        hd = 1'b1, vd = 1'b1, sd = 1'b1, kd = 1'b0;                  // horizontal, vertical, scan line (RA3), skew display enables
    reg        first = 1'b1, chk = 1'b0, eom = 1'b0, eova = 1'b0, eof = 1'b0, inva = 1'b0;
    reg        lvs = 1'b0, hvs = 1'b0, hadl = 1'b0, hadh = 1'b0;
    reg        con = 1'b0, coff = 1'b0, ctf = 1'b0, evn = 1'b1;
    reg [4:0]  fc = 5'd0;                                                   // frame counter
    assign ma = addr;
    wire       isv = (r8[1:0] == 2'b11);
    assign ra = isv ? {sl[4:1], sl[0] | fc[0]} : sl;
    assign ilace_sv = isv;
    assign field = fc[0];
    assign half = r8[0] & evn;
    assign cskew = r8[7:6];
    wire       ud = (r8[5:4] != 2'b11);
    wire [2:0] pos = {1'b0, ud ? r8[5:4] : 2'd0} + {1'b0, tt, 1'b0};
    // the enables of the running character: the set and clear decisions of this character included
    wire       hend = (hc == r1 + {5'd0, pos}) | (hc == r0 + {5'd0, pos});
    wire       kd_c = (kd | (hc == {5'd0, pos})) & ~hend;
    wire       hd_c = hd & ~hend;
    assign de = hd_c & vd & kd_c & ud & (sd | tt);
    assign de_tt = hd_c & vd;
    assign de_v = vd;
    assign cur = hd_c & vd & (addr == r14) & con & ~coff & (hc < r1) & ctf;

    always @* begin
        case (rsel)
            5'd12: dout = {2'b00, r12[13:8]};
            5'd13: dout = r12[7:0];
            5'd14: dout = {2'b00, r14[13:8]};
            5'd15: dout = r14[7:0];
            5'd16: dout = {2'b00, r16[13:8]};
            5'd17: dout = r16[7:0];
            default: dout = 8'd0;
        endcase
        if (!a0) dout = 8'd0;
    end

    wire       r9h = (sl == r9);
    wire       r7h = (vc == r7);
    wire       halfr0 = ({1'b0, hc} == ({1'b0, r0} + 9'd1) >> 1);
    reg [4:0]  sl_n;
    reg [6:0]  vc_n;
    reg        t_eof, t_eova, t_eom, t_first, ending, endingh, row_end;
    reg [13:0] ls_n, nls_n;
    always @(posedge clk) begin
        lp_d <= lpstb;
        if (lpstb & ~lp_d) r16 <= addr;
        if (ce) begin
            // ---- hsync: starts at R2, R3 low characters wide
            if (hs) begin hpc <= hpc + 4'd1; if (hpc + 4'd1 == r3[3:0]) hs <= 1'b0; end
            else if (hc == r2) begin hs <= 1'b1; hpc <= 4'd0; end
            nls_n = (hc == r1) ? addr : nls;
            kd <= kd_c;
            // ---- vsync: both the full line's and the half line's run all the time, R8 and the field choose
            if (r7h | lvs | hvs) begin
                ending = lvs & (vpc == r3[7:4]);
                if (ending) lvs <= 1'b0;
                if (r7h && (!lvs || ending) && !hadl) begin
                    lvs <= 1'b1;
                    if (!ending) begin hadl <= 1'b1; vpc <= 4'd0; end
                end
                if (halfr0) begin
                    endingh = hvs & (vpc == r3[7:4]);
                    if (endingh) hvs <= 1'b0;
                    if (r7h && (!hvs || endingh) && !hadh) begin hvs <= 1'b1; if (!endingh) hadh <= 1'b1; end
                end
            end
            // ---- vertical adjust is decided in the character after the one that latched the end of the frame
            t_eova = eova; t_eom = eom; t_eof = eof;
            chk <= 1'b0;
            if (chk && eom) begin
                if (va == r5) t_eova = 1'b1;
                va <= va + 5'd1;
            end
            if (hc == 8'd1) begin
                if (vc == r4 && r9h) begin t_eom = 1'b1; va <= 5'd0; end
                chk <= 1'b1;
            end
            addr <= addr + 14'd1;
            sl_n = sl; vc_n = vc; t_first = first; row_end = 1'b0; ls_n = ls;
            hd <= hd_c;
            if (hc == r0) begin                                             // the end of the line
                hc <= 8'd0; hd <= 1'b1;
                t_first = 1'b0;
                if (sl == r11) coff <= 1'b1;
                vpc <= vpc + 4'd1;
                if (r9h) ls_n = nls_n;
                sl_n = isv ? ((sl + 5'd2) & 5'h1E) : sl + 5'd1;
                if (!inva && r9h) row_end = 1'b1;
                if (t_eom && !t_eova) inva <= 1'b1;
                if (t_eova) begin
                    inva <= 1'b0;
                    if (r8[0] && fc[0] && !eof) t_eof = 1'b1;               // the dummy line of an interlaced field
                end
                if (eof || (t_eova && !(r8[0] && fc[0]))) begin             // a new frame
                    t_eom = 1'b0; t_eova = 1'b0; t_eof = 1'b0; row_end = 1'b1;
                    vc_n = 7'h7F;
                    t_first = 1'b1; nls_n = r12; ls_n = r12; vd <= 1'b1;
                    ctf <= (r10[6:5] == 2'b00) | (r10[6] & (r10[5] ? fc[4] : fc[3]));
                    evn <= ~fc[0];
                end
                if (row_end) begin
                    vc_n = vc_n + 7'd1; sl_n = 5'd0; hadl <= 1'b0; hadh <= 1'b0; con <= 1'b0; coff <= 1'b0;
                end
                sd <= ~sl_n[3];
                if (sl_n == r10[4:0]) con <= 1'b1;
                addr <= ls_n;
            end else hc <= hc + 8'd1;
            sl <= sl_n; vc <= vc_n; first <= t_first; eom <= t_eom; eova <= t_eova; eof <= t_eof; ls <= ls_n; nls <= nls_n;
            // ---- R6 is seen at any character, one character late, but not in a frame's first line
            if (vc_n == r6 && !t_first && vd) begin vd <= 1'b0; fc <= fc + 5'd1; end
        end
        vs <= (r8[0] & evn) ? hvs : lvs;
        if (wr) begin
            if (!a0) rsel <= din[4:0];
            else case (rsel)
                5'd0: r0 <= din;
                5'd1: r1 <= din;
                5'd2: r2 <= din;
                5'd3: r3 <= din;
                5'd4: r4 <= din[6:0];
                5'd5: r5 <= din[4:0];
                5'd6: r6 <= din[6:0];
                5'd7: r7 <= din[6:0];
                5'd8: r8 <= din & 8'hF3;
                5'd9: r9 <= din[4:0];
                5'd10: r10 <= din[6:0];
                5'd11: r11 <= din[4:0];
                5'd12: r12[13:8] <= din[5:0];
                5'd13: r12[7:0] <= din;
                5'd14: r14[13:8] <= din[5:0];
                5'd15: r14[7:0] <= din;
                default: ;
            endcase
        end
        if (reset) begin
            hc <= 0; vc <= 0; sl <= 0; hs <= 0; lvs <= 0; hvs <= 0; vs <= 0; eom <= 0; eova <= 0; eof <= 0; inva <= 0; first <= 1; chk <= 0;
        end
    end
endmodule
