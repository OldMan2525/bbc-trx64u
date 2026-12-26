// SPDX-License-Identifier: GPL-3.0-or-later
// rtl/trx/bbc_input.v: sticks (analogue, keys, swapped), pads, C64 SHIFT rules, GUI key, keys of a frozen machine, the mouse's quadrature. iverilog -g2012 tb_input.v ../../rtl/trx/bbc_input.v
`timescale 1ns / 1ps
module tb;
    reg clk = 0, hold = 0, restore = 0, swap = 0, rk_we = 0, m_tgl = 0, m_on = 0; always #5 clk = ~clk;
    reg [63:0] keys = 0; reg [4:0] j1 = 0, j2 = 0; reg [15:0] p1 = 0, p2 = 0; reg [39:0] k1 = 0, k2 = 0; reg [1:0] ana = 0; reg [7:0] rk = 0, dx = 0, dy = 0; reg [2:0] mb = 0;
    wire [127:0] mat; wire brk; wire [15:0] a0, a1, a2, a3; wire [1:0] fire, cb; wire [7:0] user; integer bad = 0;
    bbc_input dut (.clk(clk), .hold(hold), .keys(keys), .restore(restore), .joy1(j1), .joy2(j2), .pad1(p1), .pad2(p2), .swap(swap), .jk1(k1), .jk2(k2), .ana(ana), .inj_shift(1'b0), .inj_ctrl(1'b0),
        .cpu_clk(clk), .rk_we(rk_we), .rk_wdata(rk), .rk_room(), .m_dx(dx), .m_dy(dy), .m_tgl(m_tgl), .m_btn(mb), .m_on(m_on), .mat(mat), .brk(brk), .adc0(a0), .adc1(a1), .adc2(a2), .adc3(a3), .fire(fire), .user(user), .user_cb(cb));
    function k(input [6:0] c); k = mat[{c[3:0], c[6:4]}]; endfunction
    task ck(input ok, input [8*40-1:0] w); if (!ok) begin bad = bad + 1; $display("FAIL %0s (%0d %0d %0d %0d)", w, nx, xr, ny, yu); end endtask
    task w; repeat (13000) @(posedge clk); endtask
    task r(input [7:0] c); begin @(posedge clk) #1 rk = c; rk_we = 1; @(posedge clk) #1 rk_we = 0; w; end endtask
    integer nx = 0, ny = 0, xr = 0, yu = 0; reg [1:0] cq = 2'b11;
    always @(posedge clk) begin cq <= cb; if (cq[0] & ~cb[0]) begin nx = nx + 1; if (user[0]) xr = xr + 1; end if (cq[1] & ~cb[1]) begin ny = ny + 1; if (user[2]) yu = yu + 1; end end
    initial begin
        w; ck(mat == 0 && a0 == 16'h8000 && user == 8'hFF && cb == 2'b11, "idle");
        ana = 2'b01; k1 = {8'hC9, 8'hC2, 8'hE1, 8'hE8, 8'hC8}; j2 = 5'b10101; w; ck(a0 == 16'hFFF0 && a1 == 16'hFFF0 && fire == 2'b01 && k(7'h48) && k(7'h61) && k(7'h49) && !k(7'h42), "port 2 is stick 1: up, left, fire");
        swap = 1; w; ck(a0 == 16'h8000 && fire == 2'b10 && !k(7'h48), "swapped"); swap = 0; j2 = 0;
        p1 = 16'h0008; w; ck(a0 == 16'h0000 && k(7'h42), "pad right"); p1 = 16'h0040; w; ck(k(7'h62) && a0 == 16'h8000, "pad SPACE"); p1 = 16'h0020; w; ck(fire == 2'b10, "pad fire 2"); p1 = 16'h0200; w; ck(k(7'h00), "pad SHIFT"); p2 = 16'h8000; p1 = 0; w; ck(brk, "pad BREAK"); p2 = 0; w; ck(!brk && mat == 0, "all up");
        keys[59] = 1; keys[15] = 1; w; ck(k(7'h31) && k(7'h00), "C64 quote"); keys = 0; keys[49] = 1; w; ck(k(7'h48) && k(7'h00), "C64 *"); keys = 0; keys[45] = 1; keys[52] = 1; w; ck(k(7'h38) && !k(7'h00), "C64 ["); keys = 0; keys[61] = 1; keys[35] = 1; w; ck(k(7'h20) && !k(7'h27), "C= 0 is f0"); keys = 0; keys[61] = 1; keys[17] = 1; w; ck(mat == 0, "C= R is the menu's"); keys = 0;
        restore = 1; w; ck(brk, "RESTORE"); restore = 0; keys[61] = 1; w; restore = 1; w; ck(!brk, "C= RESTORE is the menu's"); restore = 0; keys = 0; w;
        hold = 1; w; keys[10] = 1; w; hold = 0; w; ck(!k(7'h41), "a key of the menu"); keys = 0; w; keys[10] = 1; w; ck(k(7'h41), "pressed again"); keys = 0; w;
        r(8'h41); ck(k(7'h41), "USB A"); r(8'hC1); ck(mat == 0, "USB A up"); r(8'h7F); r(8'h0F); ck(!brk, "WIN F12"); r(8'h8F); r(8'hFF); r(8'h0F); ck(brk, "USB BREAK"); r(8'h8F); ck(!brk, "USB BREAK up");
        m_on = 1; w; nx = 0; ny = 0; xr = 0; yu = 0; dx = 8'd5; dy = -8'd3; m_tgl = 1; repeat (200000) @(posedge clk); ck(nx == 5 && xr == 5 && ny == 3 && yu == 3, "mouse right and up"); nx = 0; ny = 0; xr = 0; yu = 0;
        dx = -8'd4; dy = 8'd2; m_tgl = 0; repeat (200000) @(posedge clk); ck(nx == 4 && xr == 0 && ny == 2 && yu == 0, "mouse left and down"); mb = 3'b011; w; ck(user[7:5] == 3'b010, "mouse buttons left, right");
        if (bad != 0) $display("input: %0d FAILED", bad); else $display("input: all passed"); $finish;
    end
endmodule
