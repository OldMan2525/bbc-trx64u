// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the WD1770 on bbc_fdcore's drives. Written for this project after the WD177x data sheet.
`timescale 1ns / 1ps
module bbc_wd1770 (
    input  wire       clk,
    input  wire       reset,                    // the board's reset or b5 / b2 of the drive control register
    input  wire       ce1,
    input  wire       fast,
    input  wire       cs,                       // an access, one clock
    input  wire       we,
    input  wire [1:0] a,
    input  wire [7:0] din,
    output reg  [7:0] dout,
    output wire       nmi,
    output reg        motor = 1'b0,
    // drives
    output reg        step = 1'b0,
    output reg        step_in = 1'b0,
    input  wire       tr0, wp, ready, index, index_p,
    output reg        find = 1'b0,
    output reg        f_any = 1'b0,
    output wire [7:0] f_sec,
    output wire [7:0] f_trk,
    output reg        f_chk = 1'b0,
    input  wire       f_ok, f_to,
    input  wire [4:0] id_sec,
    input  wire [6:0] head,
    input  wire       side,
    output reg        rd = 1'b0,
    output reg        wr = 1'b0,
    output reg        fill = 1'b0,
    output reg        stop = 1'b0,
    input  wire       rd_stb,
    input  wire [7:0] rd_d,
    input  wire       wr_req, wr_stb,
    output wire [7:0] wr_d,
    input  wire       done, fbusy,
    input  wire       mfm                           // double density: 32 us a byte, 6250 bytes a track; else 64 us and 3125
);
    reg [7:0] cmd = 8'd0, tr = 8'd0, sr = 8'd1, dr = 8'd0;
    reg       busy = 0, intrq = 0, drq = 0, rnf = 0, crc = 0, lost = 0, wpe = 0, spun = 0, typ1 = 1, iidx = 0;
    reg       fmt = 0;
    reg [7:0] fsec = 8'd0;
    assign nmi = drq | intrq;
    assign f_sec = fmt ? fsec : sr;
    assign f_trk = tr;
    assign wr_d = fmt ? 8'hE5 : dr;
    always @* case (a)
        2'd0: dout = typ1 ? {motor, wp, spun, rnf, crc, tr0, index, busy} : {motor, wpe, 1'b0, rnf, crc, lost, drq, busy};
        2'd1: dout = tr;
        2'd2: dout = sr;
        default: dout = dr;
    endcase
    reg  [12:0]     wn = 13'd0;                     // bytes of a track write
    reg             fdn = 1'b0;                     // the sector of a format is written
    localparam [3:0] I = 4'd0, SP = 4'd1, T1 = 4'd2, ST = 4'd3, VF = 4'd4, SE = 4'd5, FD = 4'd6, RD = 4'd7, WR = 4'd8, RA = 4'd9, WT = 4'd10, EN = 4'd11, RT = 4'd12, W2 = 4'd13;
    reg [3:0]  s = I;
    reg [3:0]  revs = 4'd0;
    reg [16:0] t = 17'd0;
    wire       wbyt = (t[4:0] == 5'd31) & (t[5] | mfm | fast);
    reg [2:0]  ra = 3'd0;
    reg        dir = 1'b0;
    // write track: the bytes the program sends
    reg [2:0]  ft = 3'd0;
    reg [7:0]  fcnt = 8'd0;
    reg [16:0] stt;
    always @* case (cmd[1:0])
        2'd0: stt = 17'd6000;
        2'd1: stt = 17'd12000;
        2'd2: stt = 17'd20000;
        default: stt = 17'd30000;
    endcase
    wire [7:0] ab = (ra == 3'd0) ? {1'b0, head} : (ra == 3'd1) ? {7'd0, side} : (ra == 3'd2) ? {3'd0, id_sec} : (ra == 3'd3) ? 8'd1 : 8'd0;
    always @(posedge clk) begin
        step <= 1'b0; find <= 1'b0; rd <= 1'b0; wr <= 1'b0; fill <= 1'b0; stop <= 1'b0;
        // ---- the processor
        if (cs && !we) begin
            if (a == 2'd0) intrq <= 1'b0;
            if (a == 2'd3) drq <= 1'b0;
        end
        if (cs && we) case (a)
            2'd1: tr <= din;
            2'd2: sr <= din;
            2'd3: begin dr <= din; drq <= 1'b0; end
            default: ;
        endcase
        // ---- the motor stops ten turns after the last command
        if (index_p | (ce1 & ~ready & t == 17'd1)) begin
            if (s == I && motor) begin revs <= revs + 4'd1; if (revs == 4'd9) begin motor <= 1'b0; spun <= 1'b0; end end
            if (iidx) begin intrq <= 1'b1; end
        end
        case (s)
            I: ;
            SP: if (cmd[3] || spun || fast || !ready) begin spun <= 1'b1; s <= cmd[7] ? SE : T1; t <= (cmd[2] && !fast) ? 17'd30000 : 17'd1; if (!cmd[7] && cmd[6:4] == 3'd0) begin tr <= 8'hFF; dr <= 8'h00; end end
                else if (index_p) begin revs <= revs + 4'd1; if (revs == 4'd5) spun <= 1'b1; end
            // ---- type I: restore, seek, step
            T1: begin
                if (cmd[6:5] == 2'd0) begin                                 // to the track in the data register
                    if (tr == dr) begin s <= VF; t <= fast ? 17'd1 : 17'd30000; end
                    else begin
                        dir <= (dr > tr); step_in <= (dr > tr);
                        if (dr < tr && tr0) begin tr <= dr; if (!cmd[4]) tr <= 8'd0; s <= VF; t <= fast ? 17'd1 : 17'd30000; end
                        else begin tr <= (dr > tr) ? tr + 8'd1 : tr - 8'd1; step <= 1'b1; s <= ST; t <= fast ? 17'd300 : stt; end
                    end
                end else begin                                              // one step
                    if (cmd[6]) begin dir <= ~cmd[5]; end
                    step_in <= cmd[6] ? ~cmd[5] : dir;
                    if (cmd[4]) tr <= (cmd[6] ? ~cmd[5] : dir) ? tr + 8'd1 : tr - 8'd1;
                    step <= ~((cmd[6] ? cmd[5] : ~dir) & tr0); s <= ST; t <= fast ? 17'd300 : stt;
                end
            end
            ST: if (ce1) begin t <= t - 17'd1; if (t <= 17'd1) begin if (cmd[6:5] == 2'd0) s <= T1; else begin s <= VF; t <= fast ? 17'd1 : 17'd30000; end end end
            VF: if (!cmd[2]) s <= EN;
                else if (t != 17'd0) begin if (ce1) begin t <= t - 17'd1; if (t == 17'd1) begin find <= 1'b1; f_any <= 1'b1; f_chk <= 1'b1; end end end
                else if (f_ok) s <= EN;
                else if (f_to) begin rnf <= 1'b1; s <= EN; end
            // ---- type II, III
            SE: if (ce1) begin
                if (t != 17'd0) t <= t - 17'd1;
                if (t <= 17'd1) begin
                    if (cmd[6:5] == 2'b01 && wp || cmd[7:4] == 4'hF && wp) begin wpe <= 1'b1; s <= EN; end
                    else if (cmd[7:4] == 4'hF) begin s <= WT; fdn <= 1'b0; wn <= 13'd0; revs <= 4'd0; ft <= 3'd0; drq <= 1'b1; t <= 17'd0; end
                    else if (cmd[7:4] == 4'hE) begin s <= RT; revs <= 4'd0; end
                    else begin find <= 1'b1; f_any <= cmd[6]; f_chk <= ~cmd[6]; s <= FD; end
                end
            end
            FD: if (f_to) begin rnf <= 1'b1; s <= EN; end
                else if (f_ok) begin
                    if (cmd[6]) begin s <= RA; ra <= 3'd0; t <= 17'd63; sr <= {1'b0, head}; end
                    else if (cmd[5]) begin wr <= 1'b1; s <= WR; end
                    else begin rd <= 1'b1; s <= RD; end
                end
            RD: begin
                if (rd_stb) begin dr <= rd_d; if (drq) lost <= 1'b1; drq <= 1'b1; end
                if (done) begin if (cmd[4]) begin sr <= sr + 8'd1; s <= SE; t <= 17'd1; end else s <= EN; end
            end
            WR: begin
                if (wr_req) drq <= 1'b1;
                if (wr_stb && drq) begin lost <= 1'b1; end
                if (done) begin if (cmd[4]) begin sr <= sr + 8'd1; s <= SE; t <= 17'd1; end else s <= EN; end
            end
            RA: if (ce1) begin
                t <= t - 17'd1;
                if (t == 17'd0) begin
                    t <= 17'd63;
                    if (ra == 3'd6) s <= EN;
                    else begin dr <= ab; if (drq) lost <= 1'b1; drq <= 1'b1; ra <= ra + 3'd1; end
                end
            end
            RT: if (index_p) begin revs <= revs + 4'd1; if (revs != 4'd0 || !ready) s <= EN; end          // read track: nothing to show
            // ---- write track: a byte each byte time; FE starts an ID (track, side, sector, length), FB its data; the disk keeps the sectors, not the gaps
            WT: if (ce1) begin
                t <= t + 17'd1;
                if (wbyt) begin
                    if (drq) lost <= 1'b1;
                    drq <= 1'b1; wn <= wn + 13'd1;
                    case (ft)
                        3'd0: if (dr == 8'hFE) begin ft <= 3'd1; fcnt <= 8'd0; end
                        3'd1: begin fcnt <= fcnt + 8'd1; if (fcnt == 8'd2) fsec <= dr; if (fcnt == 8'd3) ft <= 3'd2; end
                        3'd2: if (dr == 8'hFB || dr == 8'hF8) begin ft <= 3'd3; fmt <= 1'b1; end
                        3'd3: begin fill <= 1'b1; ft <= 3'd4; end           // the first data byte fills the sector
                        default: ;
                    endcase
                end
                if (ft == 3'd4 && (done || fdn)) begin ft <= 3'd0; fmt <= 1'b0; fdn <= 1'b0; end
                if (wn == (mfm ? 13'd6250 : 13'd3125)) begin s <= W2; drq <= 1'b0; end      // the length of a track, whatever the pace
            end else if (ft == 3'd4 && done) fdn <= 1'b1;
            W2: if (!fbusy) begin fmt <= 1'b0; s <= EN; end
            default: begin busy <= 1'b0; intrq <= 1'b1; s <= I; revs <= 4'd0; end      // EN
        endcase
        // ---- a new command
        if (cs && we && a == 2'd0) begin
            if (din[7:4] == 4'hD) begin
                if (busy) stop <= 1'b1;
                s <= I; busy <= 1'b0; drq <= 1'b0; fmt <= 1'b0; revs <= 4'd0; iidx <= din[2];
                if (din[3]) intrq <= 1'b1; else if (!busy) typ1 <= 1'b1;
            end else if (!busy) begin
                cmd <= din; busy <= 1'b1; intrq <= 1'b0; iidx <= 1'b0; drq <= 1'b0; rnf <= 1'b0; crc <= 1'b0; lost <= 1'b0; wpe <= 1'b0; motor <= 1'b1; revs <= 4'd0;
                typ1 <= ~din[7]; s <= SP; ra <= 3'd0; fmt <= 1'b0;
            end
        end
        if (reset) begin s <= I; busy <= 1'b0; intrq <= 1'b0; drq <= 1'b0; motor <= 1'b0; spun <= 1'b0; sr <= 8'd1; iidx <= 1'b0; fmt <= 1'b0; stop <= 1'b1; typ1 <= 1'b1; rnf <= 0; crc <= 0; lost <= 0; end
    end
endmodule
