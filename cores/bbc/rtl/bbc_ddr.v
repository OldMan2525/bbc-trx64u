// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the clients of the machine on the host's real-time DDR2 port c_* (ui_clk), one 16 byte line at a time. Client 0 (the paged ROM cache) goes first.
// A client holds req, its line address, write flag, mask and data until ack (one clock); a read's line is on rdata from then on until the next ack.
// The ui_clk side is the scheme of MultiCore's cpc_fdc.v (GPL-3.0): a toggle each way, and a time limit so that a missing answer ends the request (with zeros).
`timescale 1ns / 1ps
module bbc_ddr #(
    parameter integer N = 4
) (
    input  wire            clk,
    input  wire            rst,
    input  wire [N-1:0]    req,
    input  wire [N-1:0]    we,
    input  wire [N*24-1:0] line,        // DDR2 byte address / 16
    input  wire [N*16-1:0] mask,        // 1 = the byte is written
    input  wire [N*128-1:0] wdata,
    output reg  [N-1:0]    ack = 0,
    output reg  [127:0]    rdata = 128'd0,
    output reg             err = 1'b0,  // sticky: a request was not answered
    output wire            idle,
    input  wire            ui_clk,
    input  wire            ui_rst,
    output reg  [26:0]     c_addr = 27'd0,
    output reg  [2:0]      c_cmd = 3'd0,
    output reg             c_en = 1'b0,
    input  wire            c_rdy,
    output reg  [127:0]    c_wdf_data = 128'd0,
    output reg  [15:0]     c_wdf_mask = 16'd0,
    output reg             c_wdf_wren = 1'b0,
    input  wire [127:0]    c_rd_data,
    input  wire            c_rd_valid
);
    reg          rq_tgl = 1'b0, rq_we = 1'b0, wait_q = 1'b0;
    reg  [23:0]  rq_line = 24'd0;
    reg  [15:0]  rq_mask = 16'd0;
    reg  [127:0] rq_data = 128'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] dn_s = 3'b000;
    reg          dn_tgl = 1'b0, ui_err = 1'b0;
    reg  [127:0] ui_line = 128'd0;
    integer      i;
    reg  [N-1:0] sel, sel_q = 0;
    always @* begin
        sel = 0;
        for (i = N - 1; i >= 0; i = i - 1) if (req[i] && !ack[i]) begin sel = 0; sel[i] = 1'b1; end
    end
    assign idle = ~wait_q & (req == 0);
    always @(posedge clk) begin
        dn_s <= {dn_s[1:0], dn_tgl};
        ack <= 0;
        if (!wait_q) begin
            if (sel != 0) begin
                for (i = 0; i < N; i = i + 1) if (sel[i]) begin
                    rq_line <= line[i*24 +: 24]; rq_we <= we[i]; rq_mask <= mask[i*16 +: 16]; rq_data <= wdata[i*128 +: 128];
                end
                sel_q <= sel; rq_tgl <= ~rq_tgl; wait_q <= 1'b1;
            end
        end else if (dn_s[2] == rq_tgl) begin
            wait_q <= 1'b0; ack <= sel_q;
            if (!rq_we) rdata <= ui_err ? 128'd0 : ui_line;
            if (ui_err) err <= 1'b1;
        end
        if (rst) err <= 1'b0;
    end
    // ------------------------------------------------------------ ui_clk
    (* ASYNC_REG = "TRUE" *) reg [2:0] rq_s = 3'b000;
    reg  [1:0]   us = 2'd0;
    reg  [15:0]  tmr = 16'd0;
    always @(posedge ui_clk) begin
        rq_s <= {rq_s[1:0], rq_tgl};
        tmr <= (us == 2'd0) ? 16'd0 : tmr + 16'd1;
        if (ui_rst) begin
            us <= 2'd0; c_en <= 1'b0; c_wdf_wren <= 1'b0;
            if (dn_tgl != rq_s[2]) begin ui_err <= 1'b1; dn_tgl <= rq_s[2]; end
        end else case (us)
            2'd0: if (rq_s[2] != dn_tgl) begin
                c_addr <= {rq_line, 3'b000}; c_cmd <= rq_we ? 3'b000 : 3'b001; c_wdf_data <= rq_data; c_wdf_mask <= ~rq_mask;
                c_en <= 1'b1; c_wdf_wren <= rq_we; us <= 2'd1;
            end
            2'd1: if (c_rdy) begin
                c_en <= 1'b0; c_wdf_wren <= 1'b0; ui_err <= 1'b0;
                if (c_wdf_wren) begin dn_tgl <= ~dn_tgl; us <= 2'd0; end else us <= 2'd2;
            end else if (tmr == 16'hFFFF) begin c_en <= 1'b0; c_wdf_wren <= 1'b0; ui_err <= 1'b1; dn_tgl <= ~dn_tgl; us <= 2'd0; end
            default: if (c_rd_valid) begin ui_line <= c_rd_data; dn_tgl <= ~dn_tgl; us <= 2'd0; end
                else if (tmr == 16'hFFFF) begin ui_err <= 1'b1; dn_tgl <= ~dn_tgl; us <= 2'd0; end
        endcase
    end
endmodule
