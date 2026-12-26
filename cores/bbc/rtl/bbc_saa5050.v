// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the SAA5050 teletext character generator. Written for this project; the order of its state changes (hold, held graphics, double height, flash
// and conceal "set at" / "set after", the row counter clocked by the end of DISPTMG) follows jsbeeb's src/teletext.js (Matt Godbolt, GPL-3.0).
//
// ce_ch ends a character clock (1 MHz in MODE 7). The rounded character has 12 half dots by 20 half lines; both half lines of a picture line come out at the
// same time (w0: the even field's, w1: the odd field's), as the share of the foreground colour of each 16 MHz pixel in thirds (12 half dots on 16 pixels).
`timescale 1ns / 1ps
module bbc_saa5050 (
    input  wire       clk,
    input  wire       reset,
    input  wire       ce16,
    input  wire       ce_ch,
    input  wire       slow,             // the CRTC runs at 1 MHz (at 2 MHz the chip shows black)
    input  wire [7:0] d,                // the byte of the running character, taken at ce_ch
    input  wire       ma13,
    input  wire       de_tt,            // the character is inside the displayed area
    input  wire       de_v,
    input  wire       vs,
    output wire [2:0] fg,
    output wire [2:0] bg,
    output wire [1:0] w0,
    output wire [1:0] w1,
    output wire       ok
);
    // ---- the pipeline: two characters here, one more in the cell (c_*) while its glyph is read
    reg [6:0] q1 = 7'd0, q2 = 7'd0;
    // ---- the state of a line
    reg [2:0] col = 3'd7, lbg = 3'd0;
    reg       hold = 0, flash = 0, sep = 0, gfx = 0, conc = 0, dbl = 0, wasd = 0, half2 = 0;
    reg [1:0] ng = 2'd0, hg = 2'd0;                                         // glyph set: 0 letters, 1 graphics, 2 separated graphics
    reg [6:0] hch = 7'h20;
    reg [3:0] sl = 4'd0;
    reg [5:0] ft = 6'd0;
    reg       dt_d = 0, vs_d = 0;
    // ---- the cell shown next
    reg [6:0] c_ch = 7'h20;
    reg [1:0] c_g = 2'd0;
    reg       c_hide = 1, c_dbl = 0;
    reg [2:0] c_fg = 7, c_bg = 0;
    reg       c_ok = 0;
    wire [6:0] cc = q2;
    reg [6:0] ch;
    reg [1:0] g;
    reg       n_gfx, n_dbl, n_hold, n_flash, n_conc, n_sep, fl_c, co_c;
    reg [2:0] n_col, n_bg;
    wire      dt = de_tt & ma13;
    always @* begin
        n_gfx = gfx; n_dbl = dbl; n_hold = hold; n_flash = flash; n_conc = conc; n_sep = sep; n_col = col; n_bg = lbg;
        ch = cc; g = ng;
        if (cc[6:5] == 2'b00) begin
            case (cc[4:0])
                5'd1, 5'd2, 5'd3, 5'd4, 5'd5, 5'd6, 5'd7: begin n_gfx = 1'b0; n_col = cc[2:0]; n_conc = 1'b0; end
                5'd8: n_flash = 1'b1;
                5'd9: n_flash = 1'b0;
                5'd12: n_dbl = 1'b0;
                5'd13: n_dbl = 1'b1;
                5'd17, 5'd18, 5'd19, 5'd20, 5'd21, 5'd22, 5'd23: begin n_gfx = 1'b1; n_col = cc[2:0]; n_conc = 1'b0; end
                5'd24: n_conc = 1'b1;
                5'd25: n_sep = 1'b0;
                5'd26: n_sep = 1'b1;
                5'd28: n_bg = 3'd0;
                5'd29: n_bg = col;
                5'd30: n_hold = 1'b1;
                5'd31: n_hold = 1'b0;
                default: ;
            endcase
            if (gfx && (hold || n_hold) && n_dbl == dbl) begin ch = hch; g = hg; end
            else ch = 7'h20;
        end
        fl_c = flash & n_flash;
        co_c = conc | n_conc;
    end
    wire ctl = (cc[6:5] == 2'b00);
    always @(posedge clk) begin
        if (ce16 && ce_ch) begin
            dt_d <= dt;
            if (de_tt) begin
                q1 <= ma13 ? d[6:0] : 7'd0; q2 <= q1;
                gfx <= n_gfx; dbl <= n_dbl; hold <= n_hold; flash <= n_flash; conc <= n_conc; sep <= n_sep; col <= n_col; lbg <= n_bg;
                if (n_dbl && ctl) wasd <= 1'b1;
                ng <= n_gfx ? (n_sep ? 2'd2 : 2'd1) : 2'd0;
                if (ctl) begin if (!(gfx && (hold || n_hold) && n_dbl == dbl)) hch <= 7'h20; end
                else if (gfx) begin if (cc[5]) begin hch <= cc; hg <= ng; end end
                else hch <= 7'h20;
                c_ch <= ch; c_g <= g; c_fg <= col; c_bg <= n_bg; c_dbl <= dbl;
                c_hide <= co_c | (fl_c & (ft < 6'd16)) | (half2 & ~n_dbl);
            end else if (de_v) begin q1 <= {1'b1, d[5:0]}; q2 <= q1; end
            c_ok <= dt & slow;
            if (dt_d & ~dt) begin                                           // the end of a line
                col <= 3'd7; lbg <= 3'd0; hold <= 0; hch <= 7'h20; ng <= 0; hg <= 0; flash <= 0; sep <= 0; gfx <= 0; conc <= 0; dbl <= 0; wasd <= 0;
                if (sl == 4'd9) begin sl <= 4'd0; half2 <= ~half2 & wasd; end
                else sl <= sl + 4'd1;
            end
        end
        vs_d <= vs;
        if (vs_d & ~vs) begin sl <= 4'd0; half2 <= 1'b0; ft <= ft + 6'd1; end
        if (reset) begin sl <= 4'd0; half2 <= 1'b0; ft <= 6'd0; dt_d <= 1'b0; end
    end

    // ---- the glyph: three rows of the ROM (the row, the one above, the one below) in the first clocks of the cell
    reg  [2:0]  rs = 3'd7;
    wire [4:0]  hr0 = c_dbl ? {1'b0, sl} + (half2 ? 5'd10 : 5'd0) : {sl, 1'b0};      // the half line shown on w0; w1 shows the next one (or the same one in double height)
    wire [3:0]  row = hr0[4:1];
    wire [3:0]  rr = (rs == 3'd0) ? row : (rs == 3'd1) ? row - 4'd1 : row + 4'd1;
    wire [5:0]  rq;
    bbc_saa5050_rom rom (.clk(clk), .a({c_ch - 7'h20, rr}), .q(rq));
    reg  [5:0]  gr, ga, gb;                                                 // this row, above, below
    wire        blk = (c_g != 2'd0) & c_ch[5];                              // a graphics block
    function [5:0] block(input [6:0] c, input [3:0] y, input s);
        reg [1:0] b;
        reg       gap;
        begin
            if (y < 4'd3) begin b = c[1:0]; gap = (y == 4'd2); end
            else if (y < 4'd7) begin b = c[3:2]; gap = (y == 4'd6); end
            else begin b = {c[6], c[4]}; gap = (y == 4'd9); end
            if (y > 4'd9) b = 2'b00;
            block = {{3{b[0]}}, {3{b[1]}}};
            if (s) block = gap ? 6'd0 : block & 6'b011011;
        end
    endfunction
    function [11:0] wide(input [5:0] r); wide = {r[5], r[5], r[4], r[4], r[3], r[3], r[2], r[2], r[1], r[1], r[0], r[0]}; endfunction
    // character rounding: a half dot is added where the neighbouring row makes a diagonal
    function [11:0] round(input [11:0] a, input [11:0] b);
        round = a | ({1'b0, a[11:1]} & b & ~{1'b0, b[11:1]}) | ({a[10:0], 1'b0} & b & ~{b[10:0], 1'b0});
    endfunction
    wire [11:0] lo_r = round(wide(gr), (row == 4'd0) ? 12'd0 : wide(ga));
    wire [11:0] hi_r = round(wide(gr), (row == 4'd9) ? 12'd0 : wide(gb));
    wire [11:0] bk = wide(block(c_ch, row, c_g[1]));
    wire [11:0] s_lo = blk ? bk : lo_r, s_hi = blk ? bk : hi_r;
    reg  [11:0] s0 = 12'd0, s1 = 12'd0;                                     // the half dots left to show, MSB first
    reg  [1:0]  ph = 2'd0;
    reg  [2:0]  fg_q = 3'd7, bg_q = 3'd0;
    reg         ok_q = 1'b0, hd_q = 1'b1;
    // four pixels show three half dots: 1 | 1/3 + 2/3 | 2/3 + 1/3 | 1
    function [1:0] w4(input [1:0] p, input a, input b);
        case (p)
            2'd0, 2'd3: w4 = {2{a}};
            2'd1: w4 = {b, a} == 2'b11 ? 2'd3 : b ? 2'd2 : a ? 2'd1 : 2'd0;
            default: w4 = {b, a} == 2'b11 ? 2'd3 : a ? 2'd2 : b ? 2'd1 : 2'd0;
        endcase
    endfunction
    always @(posedge clk) begin
        // the ROM reads run on the clock, not on the pixel: done in five clocks
        if (ce16 && ce_ch) rs <= 3'd0;
        else if (rs != 3'd7) rs <= rs + 3'd1;
        if (rs == 3'd1) gr <= rq;
        if (rs == 3'd2) ga <= rq;
        if (rs == 3'd3) gb <= rq;
        if (ce16) begin
            ph <= ph + 2'd1;
            if (ce_ch) begin
                s0 <= (hr0[0] & c_dbl) ? s_hi : s_lo; s1 <= c_dbl ? (hr0[0] ? s_hi : s_lo) : s_hi; ph <= 2'd0;
                fg_q <= c_fg; bg_q <= c_bg; ok_q <= c_ok; hd_q <= c_hide;
            end else if (ph != 2'd0) begin s0 <= {s0[10:0], 1'b0}; s1 <= {s1[10:0], 1'b0}; end
        end
    end
    assign fg = fg_q; assign bg = bg_q; assign ok = ok_q;
    assign w0 = hd_q ? 2'd0 : w4(ph, s0[11], s0[10]);
    assign w1 = hd_q ? 2'd0 : w4(ph, s1[11], s1[10]);
endmodule
