// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the Video ULA with the palette of RobC's VideoNuLA (&FE22 / &FE23: 16 colours out of 4096, logical palette mode, flash per colour).
// Written for this project after the BBC Micro Advanced User Guide and jsbeeb's src/video.js (GPL-3.0).
//
// ce16 is the 16 MHz pixel; ce_ch ends a character (the CRTC's clock enable): the byte on d belongs to the character that ends and is shown in the next one.
// The SAA5050 gives two rows at once (the picture lines 2n and 2n + 1 of its rounded characters), so there are two colours a pixel; a bitmap gives the same twice.
`timescale 1ns / 1ps
module bbc_ula (
    input  wire        clk,
    input  wire        reset,           // power on: the palette of a NuLA goes back to the eight colours
    input  wire        ce16,
    input  wire        ce_ch,
    input  wire        nula,            // a VideoNuLA is fitted
    input  wire        wr,              // one clock
    input  wire [1:0]  a,
    input  wire [7:0]  din,
    output wire        fast,            // the CRTC runs at 2 MHz
    output wire        tt,
    input  wire [7:0]  d,
    input  wire        de,
    input  wire        cur,
    input  wire [1:0]  cskew,
    // the SAA5050's pixel: foreground and background colour, share of the foreground in thirds for the two rows
    input  wire [2:0]  t_fg,
    input  wire [2:0]  t_bg,
    input  wire [1:0]  t_w0,
    input  wire [1:0]  t_w1,
    input  wire        t_ok,
    output reg  [15:0] rgb0 = 16'd0,    // RGB565, one pixel after ce16
    output reg  [15:0] rgb1 = 16'd0
);
    reg [7:0]  ctl = 8'h9C;
    reg [3:0]  pal [0:15];
    reg [11:0] col [0:15];              // NuLA: 12 bit colours
    reg [7:0]  fl = 8'hFF;              // NuLA: flash enable of colours 8-15
    reg        n_off = 1'b0, n_log = 1'b0, n_2nd = 1'b0;
    reg [7:0]  n_b = 8'd0;
    integer i;
    function [11:0] basic(input [3:0] c); basic = {{4{c[0]}}, {4{c[1]}}, {4{c[2]}}}; endfunction
    initial begin
        for (i = 0; i < 16; i = i + 1) begin pal[i] = 4'd0; col[i] = {{4{i[0]}}, {4{i[1]}}, {4{i[2]}}}; end
    end
    assign fast = ctl[4];
    assign tt = ctl[1];
    wire [1:0] aa = (nula & ~n_off) ? a : {1'b0, a[0]};
    always @(posedge clk) begin
        if (wr) case (aa)
            2'd0: ctl <= din;
            2'd1: pal[din[7:4]] <= din[3:0];
            2'd2: case (din[7:4])
                4'd1: n_log <= din[0];
                4'd4: begin n_log <= 1'b0; n_2nd <= 1'b0; fl <= 8'hFF; for (i = 0; i < 16; i = i + 1) col[i] <= basic(i[3:0]); end
                4'd5: n_off <= 1'b1;
                4'd8: fl[3:0] <= {din[0], din[1], din[2], din[3]};
                4'd9: fl[7:4] <= {din[0], din[1], din[2], din[3]};
                default: ;
            endcase
            default: begin
                n_2nd <= ~n_2nd;
                n_b <= din;
                if (n_2nd) begin col[n_b[7:4]] <= {n_b[3:0], din}; if (n_b[7]) fl[n_b[6:4]] <= 1'b0; end
            end
        endcase
        if (reset) begin n_log <= 1'b0; n_2nd <= 1'b0; n_off <= 1'b0; fl <= 8'hFF; for (i = 0; i < 16; i = i + 1) col[i] <= basic(i[3:0]); end
    end

    // ---- the pixels
    reg [7:0] sr = 8'd0;
    reg [2:0] pc = 3'd0;
    reg       de_q = 1'b0, cu_q = 1'b0;
    reg [2:0] ci = 3'd0;                                                    // which part of the cursor the next character is
    wire [2:0] ci_n = cur ? 3'd3 - {1'b0, cskew} : ci;
    wire      cu_n = (ci_n == 3'd3) ? ctl[7] : (ci_n == 3'd4) ? ctl[6] : (ci_n == 3'd5 || ci_n == 3'd6) ? ctl[5] : 1'b0;
    wire [2:0] msk = {ctl[3:2] == 2'd0, ~ctl[3], ctl[3:2] != 2'd3};
    always @(posedge clk) if (ce16) begin
        pc <= pc + 3'd1;
        if ((pc & msk) == msk) sr <= {sr[6:0], 1'b1};
        if (ce_ch) begin
            sr <= d; pc <= 3'd0; de_q <= de; cu_q <= cu_n;
            ci <= (ci_n == 3'd0 || ci_n == 3'd6) ? 3'd0 : ci_n + 3'd1;
        end
    end
    wire [3:0] pix = {sr[7], sr[5], sr[3], sr[1]};
    wire [3:0] pe = pal[pix];
    wire       inv = pe[3] & ctl[0] & (fl[pe[2:0] ^ 3'd7] | ~nula);
    wire [3:0] ph = inv ? pe : pe ^ 4'd7;                                   // the physical colour
    wire [3:0] ci_a = (nula & n_log) ? pix : {ph[3] & nula, ph[2:0]};
    // two reads of the colour table: the bitmap's colour or the foreground, and the background
    wire [11:0] c_a = nula ? col[tt ? {1'b0, t_fg} : ci_a] : basic(tt ? {1'b0, t_fg} : ci_a);
    wire [11:0] c_b = nula ? col[{1'b0, t_bg}] : basic({1'b0, t_bg});
    reg  [11:0] fg1 = 0, bg1 = 0;
    reg         de1 = 0, cu1 = 0, tt1 = 0;
    reg  [1:0]  w01 = 0, w11 = 0;
    // the share of the brighter one after the screen's gamma: 0, 10/16, 13/16, 1
    function [5:0] mix(input [3:0] f, input [3:0] b, input [1:0] w);
        reg [3:0] hi, lo, df;
        reg [1:0] s;
        reg [7:0] m;
        begin
            hi = (f >= b) ? f : b; lo = (f >= b) ? b : f; s = (f >= b) ? w : 2'd3 - w; df = hi - lo;
            case (s)
                2'd0: m = 8'd0;
                2'd1: m = {1'b0, df, 3'b000} + {3'b000, df, 1'b0};             // x 10
                2'd2: m = {1'b0, df, 3'b000} + {2'b00, df, 2'b00} + {4'd0, df}; // x 13
                default: m = {df, 4'b0000};
            endcase
            m = m + {lo, 4'b0000};                                          // 4.4 bit
            mix = {m[7:2]} | {4'b0000, m[7:6]};
        end
    endfunction
    wire [5:0] r0_ = mix(fg1[11:8], bg1[11:8], w01), g0_ = mix(fg1[7:4], bg1[7:4], w01), b0_ = mix(fg1[3:0], bg1[3:0], w01);
    wire [5:0] r1_ = mix(fg1[11:8], bg1[11:8], w11), g1_ = mix(fg1[7:4], bg1[7:4], w11), b1_ = mix(fg1[3:0], bg1[3:0], w11);
    always @(posedge clk) if (ce16) begin
        fg1 <= c_a; bg1 <= tt ? c_b : 12'd0; de1 <= de_q & (~tt | t_ok); cu1 <= cu_q; tt1 <= tt;
        w01 <= tt ? t_w0 : 2'd3; w11 <= tt ? t_w1 : 2'd3;
        rgb0 <= (de1 ? {r0_[5:1], g0_, b0_[5:1]} : 16'd0) ^ {16{cu1}};
        rgb1 <= (de1 ? {r1_[5:1], g1_, b1_[5:1]} : 16'd0) ^ {16{cu1}};
    end
endmodule
