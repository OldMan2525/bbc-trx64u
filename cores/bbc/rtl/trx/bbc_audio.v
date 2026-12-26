// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the machine's mix (two signed 16 bit samples of any rate) into the host's audio clock: averaged over 656 sys_clk (48.06 kHz), the constant part
// taken out by a slow tracker, scaled to 24 bit and handed to mclk by a toggle. After cores/zx/shared/zxcpc_audio.v of trx64-mc's CPC core (GPL-3.0, see
// NOTICE), made stereo here. `mute` (Freeze) makes the next samples 0.
`timescale 1ns / 1ps
module bbc_audio (
    input  wire               clk,
    input  wire signed [15:0] a_l, a_r,
    input  wire               mute,
    input  wire               mclk,
    output reg  signed [23:0] audio_l = 24'sd0,
    output reg  signed [23:0] audio_r = 24'sd0
);
    reg  [9:0] cnt = 10'd0;
    reg        tgl = 1'b0, go = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] t_s = 3'b000;
    wire signed [23:0] sl, sr;
    wire last = (cnt == 10'd655);
    always @(posedge clk) begin
        cnt <= last ? 10'd0 : cnt + 10'd1;
        go <= last;
        if (cnt == 10'd2) tgl <= ~tgl;
    end
    bbc_audio1 l (.clk(clk), .last(last), .go(go), .mute(mute), .a(a_l), .s(sl));
    bbc_audio1 r (.clk(clk), .last(last), .go(go), .mute(mute), .a(a_r), .s(sr));
    always @(posedge mclk) begin
        t_s <= {t_s[1:0], tgl};
        if (t_s[2] != t_s[1]) begin audio_l <= sl; audio_r <= sr; end
    end
endmodule
