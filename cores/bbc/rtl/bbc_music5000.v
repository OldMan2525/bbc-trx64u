// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the Hybrid Music 5000 synthesizer on the 1 MHz bus: 16 channels of 128 byte waves, 46.875 kHz, stereo. Written for this project; the registers,
// the modulation rule and the converter's steps follow jsbeeb's src/music5000.js (GPL-3.0).
//   &FCFF the page (3x: the card), &FD00-&FDFF a window of its 2 KB: 14 waves, then a row of registers for each of the two register sets
`timescale 1ns / 1ps
module bbc_music5000 (
    input  wire        clk,
    input  wire        on,
    input  wire        reset,
    input  wire        ce16,
    input  wire        wr,                      // one clock, a write to &FCFF or &FD00-&FDFF
    input  wire        a_fd,                    // it is &FDxx
    input  wire [7:0]  a,
    input  wire [7:0]  d,
    output reg  signed [15:0] l = 16'sd0,
    output reg  signed [15:0] r = 16'sd0
);
    (* ram_style = "block" *) reg [7:0] m [0:2047];
    reg  [7:0]  page = 8'd0;
    reg  [11:0] clr = 12'd0;                    // the RAM is cleared after a reset
    wire        w = clr[11] ? (wr & a_fd & page[7:4] == 4'h3) : 1'b1;
    wire [10:0] wa = clr[11] ? {page[3:1], a} : clr[10:0];
    reg  [10:0] ra = 11'd0;
    reg  [7:0]  q = 8'd0;
    always @(posedge clk) begin if (w) m[wa] <= clr[11] ? d : 8'd0; q <= m[ra]; end

    reg  [5:0]  div = 6'd0;                     // a channel is 8 cycles of 6 MHz: 64 / 3 of ce16
    wire [6:0]  div_n = {1'b0, div} + 7'd3;
    reg  [3:0]  ch = 4'd0;
    reg         alt = 1'b0;                     // the other register set, for this channel
    (* ram_style = "distributed" *) reg [23:0] ph [0:15];
    reg  [3:0]  s = 4'd15;
    reg  [23:0] f = 24'd0;
    reg  [24:0] p = 25'd0;
    reg  [7:0]  wv = 8'd0, amp = 8'd0, ctl = 8'd0;
    reg  signed [19:0] al = 20'sd0, ar = 20'sd0;
    wire [23:0] pq = ph[ch];
    wire [15:0] prod = q[6:0] * (amp[7] ? 8'h80 : amp);
    reg  [6:0]  v = 7'd0;
    reg         sg = 1'b0;
    wire [13:0] mag = ({8'd0, 1'b1, v[3:0], 1'b1} << v[6:4]) - 14'd33;        // (33 + 2 x step) x 2^chord - 33
    reg  signed [14:0] smp = 15'sd0;
    function [6:0] pan(input [3:0] c);          // 64 = all of it
        case (c) 4'd0, 4'd1, 4'd2, 4'd3, 4'd4, 4'd5, 4'd6, 4'd7: pan = 7'd0; 4'd8, 4'd9, 4'd10: pan = 7'd64; 4'd11: pan = 7'd53; 4'd12: pan = 7'd43; 4'd13: pan = 7'd32; 4'd14: pan = 7'd21; default: pan = 7'd11; endcase
    endfunction
    wire signed [7:0]  pl = {1'b0, pan(ctl[3:0])}, pr = 8'sd64 - pl;
    reg  signed [22:0] ml = 23'sd0, mr = 23'sd0;
    function signed [15:0] clip(input signed [19:0] x);
        clip = (x > 20'sd32767) ? 16'sd32767 : (x < -20'sd32768) ? -16'sd32768 : x[15:0];
    endfunction
    wire [10:0] row = {3'b111, alt, 3'd0, ch};
    always @(posedge clk) begin
        if (!clr[11]) clr <= clr + 12'd1;
        if (wr & ~a_fd) page <= d;
        if (ce16) begin div <= div_n[5:0]; if (div_n[6]) s <= 4'd0; end
        case (s)
            4'd0:  begin ra <= row; s <= 4'd1; end                                    // frequency low, middle, high
            4'd1:  begin ra <= row | 11'h010; s <= 4'd2; end
            4'd2:  begin ra <= row | 11'h020; f[7:0] <= q; s <= 4'd3; end
            4'd3:  begin ra <= row | 11'h050; f[15:8] <= q; s <= 4'd4; end           // the wave
            4'd4:  begin ra <= row | 11'h060; f[23:16] <= q; s <= 4'd5; end          // amplitude
            4'd5:  begin ra <= row | 11'h070; wv <= q; p <= f[0] ? 25'd0 : {1'b0, pq} + {1'b0, f[23:1], 1'b0}; s <= 4'd6; end      // control
            4'd6:  begin ra <= {wv[7:4], p[23:17]}; amp <= q; ph[ch] <= p[23:0]; s <= 4'd7; end
            4'd7:  begin ctl <= q; s <= 4'd8; end
            4'd8:  begin v <= prod[13:7]; sg <= q[7]; s <= 4'd9; end                  // the sample
            4'd9:  begin smp <= (sg ^ ctl[4]) ? -$signed({1'b0, mag}) : $signed({1'b0, mag}); s <= 4'd10; end
            4'd10: begin ml <= smp * pl; mr <= smp * pr; s <= 4'd11; end
            4'd11: begin al <= al + (ml >>> 6); ar <= ar + (mr >>> 6); s <= 4'd12; end
            4'd12: begin
                alt <= (ch != 4'd15) & ctl[5] & (sg | p[24]);                         // the next channel is modulated
                ch <= ch + 4'd1; s <= 4'd15;
                if (ch == 4'd15) begin l <= clip(al); r <= clip(ar); al <= 20'sd0; ar <= 20'sd0; end
            end
            default: ;
        endcase
        if (reset | ~on) begin clr <= 12'd0; page <= 8'd0; ch <= 4'd0; alt <= 1'b0; s <= 4'd15; al <= 20'sd0; ar <= 20'sd0; l <= 16'sd0; r <= 16'sd0; end
    end
    integer i;
    initial for (i = 0; i < 16; i = i + 1) ph[i] = 24'd0;
endmodule
