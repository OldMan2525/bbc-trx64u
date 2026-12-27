// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: which lines the A/V port's scan-out (mono/host/av_rgb.v) leaves out, so that the whole picture stands in what a 60 Hz television shows.
// A 60 Hz field shows about 224 lines, the BBC has 250 (25 rows of 10) or 256 (32 rows of 8). One line less in every character row makes 225 and 224:
//   teletext               the empty line at the top of a cell goes
//   rows of 10 (MODE 3, 6) the last line, an empty one, goes
//   rows of 8              the lines 4 and 5 become one, their average: the two neighbours that differ least in the BBC's own characters (45 of the 96 have them equal);
//                          the gap between the rows, descenders and the cursor stay
// A picture of 226 lines or less stays whole. The map has one entry a line of the window: 0 as it is, 1 leave out the line after it, 2 the average of it and
// the next. An entry is written once a frame with its final value, so the reader, which has its own rate, never sees a passing one.
`timescale 1ns / 1ps
module bbc_avmap (
    input  wire        clk,
    input  wire        le,               // one clock: a line of the window ends (the CRTC still is in it)
    input  wire [8:0]  row,              // its number, 0 to 269
    input  wire        vis,              // the CRTC's vertical display is on
    input  wire        rs,               // the first line of a character row
    input  wire        tt,
    input  wire        on,
    output wire [30:0] map               // {write, row, entry, on, first line shown, lines shown}
);
    reg        seen = 1'b0, fit = 1'b0;
    reg  [3:0] k = 4'd0, p = 4'd8, hl = 4'd0;       // line of the row, the rows' height, lines since the row began
    reg  [8:0] fl = 9'd0, rc = 9'd0, rl = 9'd0, tl = 9'd0;       // first line, lines that stay, the same and all lines up to the last visible one
    reg  [8:0] o_first = 9'd0, o_rows = 9'd0;
    reg        o_on = 1'b0, we = 1'b0;
    reg  [8:0] wa = 9'd0;
    reg  [1:0] wd = 2'd0;
    assign map = {we, wa, wd, o_on & on, o_first, o_rows};
    wire       s = seen & (row != 9'd0);
    wire       al = rs & vis & (tt | hl == 4'd8 | hl == 4'd10);
    wire [3:0] p_n = !al ? p : (tt | hl == 4'd10) ? 4'd10 : 4'd8;
    wire [3:0] k_n = (!s | al | k >= p - 4'd1) ? 4'd0 : k + 4'd1;
    wire       ten = (p_n == 4'd10);
    wire       drop = fit & s & (ten ? (tt ? k_n == 4'd0 : k_n == 4'd9) : k_n == 4'd5);
    wire [8:0] rc_n = !s ? 9'd1 : drop ? rc : rc + 9'd1;
    always @(posedge clk) begin
        we <= 1'b0;
        if (le) begin
            if (row == 9'd0) begin                                  // the frame before is complete
                o_on <= (tl >= 9'd16); o_first <= fl; o_rows <= rl; fit <= (tl > 9'd226);
                tl <= 9'd0; rl <= 9'd0;
            end else begin
                we <= 1'b1; wa <= row - 9'd1; wd <= !drop ? 2'd0 : ten ? 2'd1 : 2'd2;
            end
            seen <= s | vis;
            if (s | vis) begin
                k <= k_n; p <= p_n; rc <= rc_n;
                hl <= (!s | (rs & vis)) ? 4'd1 : (hl == 4'd15) ? 4'd15 : hl + 4'd1;
                if (!s) fl <= row;
                if (vis) begin rl <= rc_n; tl <= !s ? 9'd1 : row - fl + 9'd1; end
            end
        end
    end
endmodule
