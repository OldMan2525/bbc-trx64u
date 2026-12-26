// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the Intel 8271 (single density) on bbc_fdcore's drives. Written for this project after Intel's data sheet; register numbers and result codes
// checked against jsbeeb's src/intel-fdc.js (GPL-3.0). Scan commands and 128 byte records of a 256 byte disk are not there.
`timescale 1ns / 1ps
module bbc_i8271 (
    input  wire       clk,
    input  wire       reset,
    input  wire       ce1,
    input  wire       fast,
    input  wire       cs,
    input  wire       we,
    input  wire [2:0] a,
    input  wire [7:0] din,
    output reg  [7:0] dout,
    output wire       nmi,
    output reg        drv = 1'b0,
    output reg        sel = 1'b0,
    output wire       side,
    output wire       motor,
    output reg        step = 1'b0,
    output reg        step_in = 1'b0,
    input  wire       tr0, wp, ready, rdy0, rdy1, index, index_p,
    output reg        find = 1'b0,
    output reg        f_any = 1'b0,
    output wire [7:0] f_sec,
    output wire [7:0] f_trk,
    output reg        f_chk = 1'b0,
    input  wire       f_ok, f_to,
    input  wire [4:0] id_sec,
    input  wire [6:0] head,
    output reg        rd = 1'b0,
    output reg        wr = 1'b0,
    output reg        fill = 1'b0,
    output reg        stop = 1'b0,
    input  wire       rd_stb,
    input  wire [7:0] rd_d,
    input  wire       wr_req, wr_stb,
    output wire [7:0] wr_d,
    input  wire       done, fbusy
);
    reg [5:0] cmd = 6'd0;
    reg [7:0] p0 = 0, p1 = 0, p2 = 0, p3 = 0, p4 = 0;
    reg [2:0] pn = 0, pw = 0;                   // parameters taken, wanted
    reg       busy = 0, irq = 0, drq = 0, rfull = 0;
    reg [7:0] res = 0, dat = 0, mode = 8'hC1, dout_r = 0;
    reg [7:0] ct0 = 0, ct1 = 0;                 // the track the chip believes each drive is on
    reg [7:0] srate = 8'd3, stl = 8'd3;
    reg [7:0] sec = 0, fs = 0;
    reg [4:0] cnt = 0;
    reg       fmt = 0;
    assign nmi = irq;
    assign side = dout_r[5];
    assign motor = dout_r[3] | busy;
    assign f_sec = fmt ? fs : sec;
    assign f_trk = p0;
    assign wr_d = fmt ? 8'hE5 : dat;
    wire [7:0] ct = drv ? ct1 : ct0;
    wire [7:0] din_port = {1'b1, rdy1, 1'b0, index & 1'b0, ~wp, rdy0, tr0, 1'b0};
    always @* begin
        casez (a)
            3'd0: dout = {busy, 1'b0, 1'b0, rfull, irq, drq, 2'b00};
            3'd1: dout = res;
            3'b1??: dout = dat;
            default: dout = 8'd0;
        endcase
    end
    function [2:0] want(input [5:0] c);
        if (c == 6'h35) want = 3'd4;
        else if (c[4:3] == 2'b00) want = 3'd5;
        else want = {1'b0, c[1:0]};
    endfunction
    localparam [3:0] I = 4'd0, GO = 4'd1, SK = 4'd2, SW = 4'd3, FD = 4'd4, FW = 4'd5, XR = 4'd6, XW = 4'd7, ID = 4'd8, IS = 4'd9, FM = 4'd10, FI = 4'd11, FE = 4'd12, RS = 4'd13;
    reg [3:0]  s = I;
    reg [17:0] t = 18'd0;
    reg [2:0]  k = 3'd0;
    reg [7:0]  code = 8'd0;
    reg        rcl = 1'b0;
    wire       is_rd = (cmd[5:3] == 3'b010), is_vf = (cmd[5:2] == 4'b0111), is_wr = (cmd[5:3] == 3'b001), is_id = (cmd[5:2] == 4'b0110);
    always @(posedge clk) begin
        step <= 1'b0; find <= 1'b0; rd <= 1'b0; wr <= 1'b0; fill <= 1'b0; stop <= 1'b0;
        if (cs && !we && a == 3'd1) begin irq <= 1'b0; rfull <= 1'b0; end
        if (cs && a[2]) begin irq <= 1'b0; drq <= 1'b0; if (we) dat <= din; end
        case (s)
            I: ;
            GO: begin                                                       // the parameters are there
                s <= I;
                case (cmd)
                    6'h2C: begin res <= din_port; rfull <= 1'b1; busy <= 1'b0; end
                    6'h35: begin
                        if (p0 == 8'h0D) begin srate <= p1; stl <= p2; end
                        else if (p0 == 8'h10) ct0 <= p3;
                        else if (p0 == 8'h18) ct1 <= p3;
                        busy <= 1'b0;
                    end
                    6'h3A: begin
                        case (p0)
                            8'h12: ct0 <= p1;
                            8'h1A: ct1 <= p1;
                            8'h17: mode <= p1;
                            8'h23: dout_r <= p1;
                            8'h06: sec <= p1;
                            default: ;
                        endcase
                        busy <= 1'b0;
                    end
                    6'h3D: begin
                        case (p0)
                            8'h06: res <= sec;
                            8'h12: res <= ct0;
                            8'h1A: res <= ct1;
                            8'h17: res <= mode;
                            8'h22: res <= din_port;
                            8'h23: res <= dout_r;
                            default: res <= 8'd0;
                        endcase
                        rfull <= 1'b1; busy <= 1'b0;
                    end
                    default: begin
                        dout_r[7:6] <= {drv, ~drv}; dout_r[3] <= 1'b1;
                        sec <= p1; cnt <= p2[4:0]; code <= 8'd0;
                        if (cmd[4:3] == 2'b00 && cmd != 6'h23 && cmd != 6'h29) begin code <= 8'h18; s <= RS; end
                        else if (!ready) begin code <= 8'h10; s <= RS; end
                        else if ((is_wr || cmd == 6'h23) && wp) begin code <= 8'h12; s <= RS; end
                        else begin s <= SK; rcl <= (p0 == 8'd0); end
                    end
                endcase
            end
            SK: begin                                                       // the head to the track p0
                if (rcl ? tr0 : (ct == p0)) begin
                    if (rcl) begin if (drv) ct1 <= 8'd0; else ct0 <= 8'd0; end
                    if (cmd == 6'h29) s <= RS;
                    else begin s <= SW; t <= (fast || k == 3'd0) ? 18'd1 : {stl[6:0], 11'd0}; k <= 3'd0; end
                end else begin
                    step <= 1'b1; step_in <= ~rcl & (p0 > ct); k <= 3'd1;
                    if (!rcl) begin if (drv) ct1 <= (p0 > ct) ? ct + 8'd1 : ct - 8'd1; else ct0 <= (p0 > ct) ? ct + 8'd1 : ct - 8'd1; end
                    s <= FW; t <= fast ? 18'd300 : (srate == 8'd0) ? 18'd10000 : {srate[6:0], 11'd0};
                end
            end
            FW: if (ce1) begin t <= t - 18'd1; if (t <= 18'd1) s <= SK; end
            SW: if (ce1) begin
                t <= t - 18'd1;
                if (t <= 18'd1) begin
                    if (cmd == 6'h23) begin s <= FM; k <= 3'd0; end
                    else begin find <= 1'b1; f_any <= is_id; f_chk <= ~is_id; s <= FD; end
                end
            end
            FD: if (f_to) begin code <= 8'h18; s <= RS; end
                else if (f_ok) begin
                    if (is_id) begin s <= ID; k <= 3'd0; t <= 18'd63; end
                    else if (is_wr) begin wr <= 1'b1; s <= XW; end
                    else begin rd <= 1'b1; s <= XR; end
                end
            XR: begin
                if (rd_stb && !is_vf) begin
                    if (drq) begin code <= 8'h0A; stop <= 1'b1; s <= RS; end
                    else begin dat <= rd_d; drq <= 1'b1; irq <= 1'b1; end
                end
                if (done) begin
                    sec <= sec + 8'd1; cnt <= cnt - 5'd1;
                    if (cnt <= 5'd1) s <= RS; else begin s <= SW; t <= 18'd1; end
                end
            end
            XW: begin
                if (wr_req) begin drq <= 1'b1; irq <= 1'b1; end
                if (wr_stb && drq) begin code <= 8'h0A; stop <= 1'b1; s <= RS; end
                if (done) begin
                    sec <= sec + 8'd1; cnt <= cnt - 5'd1;
                    if (cnt <= 5'd1) s <= RS; else begin s <= SW; t <= 18'd1; end
                end
            end
            ID: if (ce1) begin                                              // read ID: four bytes a header
                t <= t - 18'd1;
                if (t == 18'd0) begin
                    t <= 18'd63;
                    if (k == 3'd4) begin cnt <= cnt - 5'd1; k <= 3'd0; if (cnt <= 5'd1) s <= RS; else begin s <= SW; t <= 18'd1; end end
                    else begin
                        dat <= (k == 3'd0) ? {1'b0, head} : (k == 3'd1) ? 8'd0 : (k == 3'd2) ? {3'd0, id_sec} : 8'd1;
                        drq <= 1'b1; irq <= 1'b1; k <= k + 3'd1;
                    end
                end
            end
            FM: if (index_p) begin s <= FI; t <= 18'd400; end               // format starts at the index hole
            FI: if (ce1) begin                                              // four ID bytes for each sector
                t <= t - 18'd1;
                if (t == 18'd0) begin
                    t <= 18'd63;
                    if (k == 3'd2 + 3'd1) fs <= dat;                        // track, head, sector
                    if (k == 3'd4) begin fmt <= 1'b1; s <= FE; k <= 3'd0; end
                    else begin drq <= 1'b1; irq <= 1'b1; k <= k + 3'd1; end
                end
            end
            FE: if (k == 3'd0) begin fill <= 1'b1; k <= 3'd1; end
                else if (done) begin
                    fmt <= 1'b0; cnt <= cnt - 5'd1; k <= 3'd0;
                    if (cnt <= 5'd1) s <= RS; else begin s <= FI; t <= fast ? 18'd500 : 18'd18000; end
                end
            default: if (!fbusy) begin res <= code; rfull <= 1'b1; irq <= 1'b1; drq <= 1'b0; busy <= 1'b0; s <= I; end     // RS
        endcase
        // ---- the processor writes a command, a parameter
        if (cs && we && a == 3'd0 && !busy) begin
            cmd <= din[5:0]; pn <= 3'd0; pw <= want(din[5:0]); busy <= 1'b1; rfull <= 1'b0; irq <= 1'b0; drq <= 1'b0;
            if (din[7:6] != 2'b00) begin drv <= din[7]; end
            sel <= |din[7:6];
            if (want(din[5:0]) == 3'd0) s <= GO;
        end
        if (cs && we && a == 3'd1 && busy && pn < pw) begin
            case (pn)
                3'd0: p0 <= din;
                3'd1: p1 <= din;
                3'd2: p2 <= din;
                3'd3: p3 <= din;
                default: p4 <= din;
            endcase
            pn <= pn + 3'd1;
            if (pn + 3'd1 == pw) s <= GO;
        end
        if (reset || (cs && we && a == 3'd2 && din[0])) begin
            s <= I; busy <= 1'b0; irq <= 1'b0; drq <= 1'b0; rfull <= 1'b0; fmt <= 1'b0; stop <= 1'b1; dout_r <= 8'd0;
        end
    end
endmodule
