// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the SN76489 sound chip (4 MHz clock, divided by 16 inside). Written for this project. A tone of period 0 counts as 1024; the noise register has
// 15 bits (taps 0 and 1, the BBC's part), periodic noise turns one bit round.
`timescale 1ns / 1ps
module bbc_sn76489 (
    input  wire       clk,
    input  wire       reset,
    input  wire       ce250k,           // 4 MHz / 16
    input  wire       wr,               // one clock
    input  wire [7:0] d,
    output reg  [12:0] out = 13'd0      // unsigned sum of the four channels
);
    reg [9:0] per [0:3];
    reg [3:0] vol [0:3];
    reg [9:0] cnt [0:3];
    reg [3:0] q = 4'd0;
    reg [2:0] nc = 3'd0;
    reg [2:0] lat = 3'd0;
    reg [14:0] lf = 15'h4000;
    integer i;
    initial for (i = 0; i < 4; i = i + 1) begin per[i] = 10'd0; vol[i] = 4'hF; cnt[i] = 10'd0; end
    function [10:0] lev(input [3:0] v);                                     // 2 dB a step
        case (v)
            4'd0: lev = 11'd2047; 4'd1: lev = 11'd1626; 4'd2: lev = 11'd1292; 4'd3: lev = 11'd1026; 4'd4: lev = 11'd815; 4'd5: lev = 11'd647;
            4'd6: lev = 11'd514; 4'd7: lev = 11'd408; 4'd8: lev = 11'd324; 4'd9: lev = 11'd258; 4'd10: lev = 11'd205; 4'd11: lev = 11'd163;
            4'd12: lev = 11'd129; 4'd13: lev = 11'd103; 4'd14: lev = 11'd82; default: lev = 11'd0;
        endcase
    endfunction
    wire [9:0] nper = (nc[1:0] == 2'd0) ? 10'd16 : (nc[1:0] == 2'd1) ? 10'd32 : (nc[1:0] == 2'd2) ? 10'd64 : per[2];
    reg nq_d = 1'b0;
    wire [1:0] ch = d[7] ? d[6:5] : lat[2:1];
    wire       vl = d[7] ? d[4] : lat[0];
    always @(posedge clk) begin
        if (wr) begin
            if (d[7]) lat <= d[6:4];
            if (vl) vol[ch] <= d[3:0];
            else if (ch == 2'd3) begin nc <= d[2:0]; lf <= 15'h4000; end
            else if (d[7]) per[ch][3:0] <= d[3:0];
            else per[ch][9:4] <= d[5:0];
        end
        if (ce250k) begin
            for (i = 0; i < 4; i = i + 1) begin
                if (cnt[i] <= 10'd1 && cnt[i] != 10'd0 || (cnt[i] == 10'd0 && ((i == 3) ? nper : per[i]) != 10'd0)) begin cnt[i] <= (i == 3) ? nper : per[i]; q[i] <= ~q[i]; end
                else cnt[i] <= cnt[i] - 10'd1;
            end
            nq_d <= q[3];
            if (q[3] & ~nq_d) lf <= {nc[2] ? lf[1] ^ lf[0] : lf[0], lf[14:1]};
        end
        out <= {2'b00, lev(vol[0]) & {11{q[0]}}} + {2'b00, lev(vol[1]) & {11{q[1]}}} + {2'b00, lev(vol[2]) & {11{q[2]}}} + {2'b00, lev(vol[3]) & {11{lf[0]}}};
        if (reset) for (i = 0; i < 4; i = i + 1) vol[i] <= 4'hF;
    end
endmodule
