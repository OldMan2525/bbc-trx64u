// SPDX-License-Identifier: GPL-3.0-or-later
// One channel of bbc_audio.v (see there)
`timescale 1ns / 1ps
module bbc_audio1 (
    input  wire               clk, last, go, mute,
    input  wire signed [15:0] a,
    output reg  signed [23:0] s = 24'sd0
);
    reg  signed [27:0] acc = 28'sd0, dc = 28'sd0, diff = 28'sd0;
    wire signed [27:0] acc_n = acc + {{12{a[15]}}, a};
    wire signed [27:0] dz = diff + (diff[27] ? 28'sd255 : 28'sd0);          // toward zero: a signal that stopped ends in exactly 0
    wire signed [35:0] m = ({{8{diff[27]}}, diff} <<< 6) + ({{8{diff[27]}}, diff} <<< 5) + ({{8{diff[27]}}, diff} <<< 2);     // x 100 / 256: (average - dc) x 256
    wire signed [35:0] m8 = m >>> 8;
    always @(posedge clk) begin
        acc <= last ? 28'sd0 : acc_n;
        if (last) diff <= acc_n - dc;
        if (go) begin
            if (!mute) dc <= dc + (dz >>> 8);
            s <= (mute | (diff > -28'sd256 && diff < 28'sd256)) ? 24'sd0 : (m8 > 36'sd8388607) ? 24'sh7FFFFF : (m8 < -36'sd8388608) ? 24'sh800000 : m8[23:0];
        end
    end
endmodule
