// SPDX-License-Identifier: GPL-3.0-or-later
// A value of another clock: it counts when two samples in a row agree.
`timescale 1ns / 1ps
module bbc_two #(
    parameter integer W = 32
) (
    input  wire         clk,
    input  wire [W-1:0] d,
    output reg  [W-1:0] q = 0
);
    (* ASYNC_REG = "TRUE" *) reg [W-1:0] a = 0;
    reg [W-1:0] b = 0;
    always @(posedge clk) begin a <= d; b <= a; if (a == b) q <= b; end
endmodule
