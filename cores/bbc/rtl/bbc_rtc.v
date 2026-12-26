// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the Master's 146818 clock with its 50 bytes of CMOS RAM. Written for this project. The application writes the time (registers 0 to 9, BCD or
// binary as the machine wants is not needed: the MOS uses BCD) and loads and saves the RAM; `cnt` changes with every byte the machine writes to the RAM.
`timescale 1ns / 1ps
module bbc_rtc (
    input  wire       clk,
    input  wire       ce_chip,          // PB6
    input  wire       as,               // PB7: the address is taken when it falls
    input  wire       ds,               // IC32 b2
    input  wire       rd,               // IC32 b1: 1 = read
    input  wire [7:0] ad,
    output wire [7:0] q,
    output wire       drive,            // q is on the bus
    // application
    input  wire       h_we,             // one clock
    input  wire [5:0] h_a,
    input  wire [7:0] h_d,
    output reg  [7:0] h_q = 8'd0,
    output reg  [7:0] cnt = 8'd0
);
    (* ram_style = "distributed" *) reg [7:0] m [0:63];
    integer i;
    initial begin                           // the RAM as a sensible Master has it: BASIC, DFS, MODE 7, ... (jsbeeb's src/cmos.js); the person's own file replaces it
        for (i = 0; i < 64; i = i + 1) m[i] = 8'd0;
        m[15] = 8'hFE; m[17] = 8'hEB; m[19] = 8'hC9; m[20] = 8'hFF; m[21] = 8'hFF; m[22] = 8'h12; m[24] = 8'h17; m[25] = 8'hC8; m[26] = 8'h1E; m[27] = 8'h05;
        m[29] = 8'h35; m[30] = 8'hA6;
    end
    reg [5:0] a = 6'd0;
    reg       as_d = 1'b0, ds_d = 1'b0;
    assign drive = ce_chip & ds & rd;
    assign q = (a == 6'd10) ? 8'h20 : (a == 6'd12) ? 8'h00 : (a == 6'd13) ? 8'h80 : m[a];      // no update in progress, no interrupts, the battery is good
    wire      mw = ce_chip & ds_d & ~ds & ~rd;
    always @(posedge clk) begin
        as_d <= as; ds_d <= ds;
        if (ce_chip & as_d & ~as) a <= ad[5:0];
        if (mw) begin m[a] <= ad; if (a >= 6'd14) cnt <= cnt + 8'd1; end
        else if (h_we) m[h_a] <= h_d;
        h_q <= m[h_a];
    end
endmodule
