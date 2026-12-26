// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the keyboard's scan circuit: 16 columns of 8 rows (the Master's keypad stands in columns 10-14). Written for this project.
// k[{column, row}]: the internal key number is {row, column}.
`timescale 1ns / 1ps
module bbc_kbd (
    input  wire         clk,
    input  wire         ce1,
    input  wire [127:0] k,
    input  wire         auto_scan,      // IC32 b3
    input  wire [6:0]   pa,             // {row, column} on the slow data bus
    output wire         pa7,            // the key looked at is down
    output wire         ca2
);
    reg  [3:0] c = 4'd0;
    always @(posedge clk) if (ce1) c <= c + 4'd1;
    wire [3:0] col = auto_scan ? c : pa[3:0];
    wire [7:0] r = k[{col, 3'b000} +: 8];
    assign ca2 = |r[7:1];
    assign pa7 = k[{pa[3:0], pa[6:4]}];
endmodule
