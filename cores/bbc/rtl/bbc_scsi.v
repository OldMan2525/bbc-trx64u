// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the Winchester interface of the 1 MHz bus (&FC40-&FC43) with an ACB-4000 class controller and two disks (ADFS drives 0 / 1, logical units 0 and 1)
// of 256 byte sectors. Written for this project after the SASI command set and Acorn's register use.
//   &FC40 data, &FC41 status (b0 MSG, b1 BSY, b4 IRQ, b5 REQ, b6 I/O, b7 C/D), &FC42 write: select, &FC43 write b0: interrupt enable
`timescale 1ns / 1ps
module bbc_scsi (
    input  wire         clk,
    input  wire         reset,
    input  wire         cs,                         // an access, one clock at its end
    input  wire         we,
    input  wire [1:0]   a,
    input  wire [7:0]   din,
    output reg  [7:0]   dout,
    output wire         irq,
    input  wire [1:0]   present,
    input  wire [31:0]  size0, size1,               // 512 byte blocks
    output wire         active,
    // the block service
    output reg          get = 1'b0,
    output reg          put = 1'b0,
    output wire [1:0]   unit,
    output wire [31:0]  lba,
    input  wire         ack,
    output wire [8:0]   b_a,
    output reg          b_we = 1'b0,
    output reg  [7:0]   b_d = 8'd0,
    input  wire [7:0]   b_q
);
    localparam [3:0] FREE = 4'd0, CMD = 4'd1, EXE = 4'd2, LD = 4'd3, DIN = 4'd4, DOUT = 4'd5, SV = 4'd6, STAT = 4'd7, MSG = 4'd8, SMALL = 4'd9, SINK = 4'd10, NXT = 4'd11;
    reg [3:0]  s = FREE;
    reg [7:0]  c0 = 0, c1 = 0, c2 = 0, c3 = 0, c4 = 0, c5 = 0;
    reg [2:0]  n = 3'd0;
    reg [20:0] blk = 21'd0;
    reg [8:0]  left = 9'd0;
    reg [7:0]  p = 8'd0;
    reg        bad = 1'b0, ien = 1'b0, lu = 1'b0;
    reg [7:0]  sense = 8'd0;
    reg [7:0]  sel = 8'd0;
    reg [4:0]  small_n = 5'd0;
    reg [1:0]  dly = 2'd0;
    wire       req = (s == CMD) | (s == DIN & dly == 2'd0) | (s == DOUT) | (s == STAT) | (s == MSG) | (s == SMALL) | (s == SINK);
    wire       io = (s == DIN) | (s == LD) | (s == STAT) | (s == MSG) | (s == SMALL);
    wire       cd = (s == CMD) | (s == STAT) | (s == MSG);
    wire       bsy = (s != FREE);
    assign active = bsy;
    assign irq = ien & req & 1'b0;                  // ADFS polls; its interrupt handler is for a file left open on a removed disk
    assign unit = {1'b0, lu};
    assign lba = {12'd0, blk[20:1]};
    assign b_a = {blk[0], p};
    wire [31:0] sz = lu ? size1 : size0;
    wire [32:0] blocks = {sz, 1'b0};
    // what the small answers hold
    reg [7:0]  sm;
    wire [15:0] cyl = (sz[31:6] == 26'd0) ? 16'd1 : sz[21:6];               // 4 heads of 32 or 33 sectors: 64 blocks of 512 bytes a cylinder at the least
    always @* begin
        sm = 8'd0;
        if (c0 == 8'h03) case (small_n)             // request sense
            5'd0: sm = sense;
            5'd1: sm = {3'd0, blk[20:16]};
            5'd2: sm = blk[15:8];
            5'd3: sm = blk[7:0];
            default: sm = 8'd0;
        endcase
        else case (small_n)                         // mode sense: header, block descriptor, geometry
            5'd3: sm = 8'd8;
            5'd10: sm = 8'd1;                       // 256 bytes a sector
            5'd12: sm = 8'd1;
            5'd13: sm = cyl[15:8];
            5'd14: sm = cyl[7:0];
            5'd15: sm = 8'd4;
            5'd17: sm = 8'h80;
            5'd19: sm = 8'h80;
            5'd21: sm = 8'd1;
            default: sm = 8'd0;
        endcase
    end
    always @* case (a)
        2'd0: dout = (s == DIN) ? b_q : (s == STAT) ? {bad ? 8'h02 : 8'h00} | {2'b00, lu, 5'd0} : (s == SMALL) ? sm : (s == MSG) ? 8'd0 : sel;       // else the byte written last: ADFS looks for the adapter with it
        2'd1: dout = {cd, io, req, irq, 2'b00, bsy, (s == MSG)};
        default: dout = 8'hFF;
    endcase
    wire       taken = cs & (a == 2'd0) & req;
    always @(posedge clk) begin
        get <= 1'b0; put <= 1'b0; b_we <= 1'b0;
        if (dly != 2'd0) dly <= dly - 2'd1;
        if (cs && we && a == 2'd3) ien <= din[0];
        if (cs && we && a == 2'd0) sel <= din;
        if (b_we) p <= p + 8'd1;
        case (s)
            FREE: begin
                if (cs && we && a == 2'd2 && sel != 8'd0) begin s <= CMD; n <= 3'd0; bad <= 1'b0; end
            end
            CMD: if (taken && we) begin
                case (n)
                    3'd0: c0 <= din;
                    3'd1: c1 <= din;
                    3'd2: c2 <= din;
                    3'd3: c3 <= din;
                    3'd4: c4 <= din;
                    default: c5 <= din;
                endcase
                n <= n + 3'd1;
                if (n == 3'd5) s <= EXE;
            end
            EXE: begin
                lu <= c1[5]; p <= 8'd0; small_n <= 5'd0;
                s <= STAT;
                if (c0 == 8'h03) s <= SMALL;
                else begin
                    sense <= 8'd0;
                    if (c1[7:6] != 2'd0 || !present[c1[5]]) begin bad <= 1'b1; sense <= 8'h04; end     // drive not ready
                    else case (c0)
                        8'h08, 8'h0A, 8'h2F: begin
                            blk <= {c1[4:0], c2, c3}; left <= (c4 == 8'd0) ? 9'd256 : {1'b0, c4};
                            s <= NXT;
                        end
                        8'h1A: s <= SMALL;
                        8'h15: begin s <= SINK; left <= {1'b0, c4}; end
                        8'h00, 8'h01, 8'h04, 8'h0B, 8'h1B: ;                 // ready, rezero, format, seek, park
                        default: begin bad <= 1'b1; sense <= 8'h20; end     // no such command
                    endcase
                end
            end
            NXT: begin                              // the next sector: its block into the buffer
                p <= 8'd0;
                if (left == 9'd0) s <= STAT;
                else if ({12'd0, blk} >= blocks) begin bad <= 1'b1; sense <= 8'h21; s <= STAT; end
                else if (c0 == 8'h2F) begin left <= left - 9'd1; blk <= blk + 21'd1; end
                else begin get <= 1'b1; s <= LD; end
            end
            LD: if (ack) begin s <= (c0 == 8'h08) ? DIN : DOUT; dly <= 2'd3; end
            DIN: if (taken && !we) begin
                p <= p + 8'd1; dly <= 2'd3;
                if (p == 8'hFF) begin left <= left - 9'd1; blk <= blk + 21'd1; s <= NXT; end
            end
            DOUT: if (taken && we) begin
                b_we <= 1'b1; b_d <= din;
                if (p == 8'hFF) begin s <= SV; dly <= 2'd3; end
            end
            SV: begin                               // written back at the block's second half, or at the end
                if (dly == 2'd1) begin if (blk[0] || left == 9'd1) put <= 1'b1; end
                if (dly == 2'd0 && (ack || !(blk[0] || left == 9'd1))) begin left <= left - 9'd1; blk <= blk + 21'd1; s <= NXT; end
            end
            SMALL: if (taken && !we) begin
                small_n <= small_n + 5'd1;
                if (small_n == ((c0 == 8'h03) ? 5'd3 : 5'd21) || {3'd0, small_n} + 8'd1 == c4) s <= STAT;
            end
            SINK: if (left == 9'd0) s <= STAT; else if (taken && we) left <= left - 9'd1;
            STAT: if (taken && !we) s <= MSG;
            MSG: if (taken && !we) s <= FREE;
            default: s <= FREE;
        endcase
        if (reset) begin s <= FREE; ien <= 1'b0; sense <= 8'd0; end
    end
endmodule
