// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: two floppy drives on disk images in the DDR2, the part both controllers share: the heads, the turning disk, and sectors of 256 bytes that come
// and go at the pace of a real one. Written for this project.
//   geom of a drive: b0 a disk is in, b1 write protected, b2 double sided (the sides' tracks follow each other), b3 double density, b4 80 tracks,
//   b6:5 sectors a track: 0 = 10, 1 = 16, 2 = 18
// A controller moves the head with step, then: find (the next ID, or the one of `f_sec`; f_to after `f_revs` turns), and read or write on the sector found:
// rd_stb brings a byte each byte time; for a write wr_req asks for one and wr_stb takes the byte that stands on wr_d. fill writes a whole sector of wr_d (format).
`timescale 1ns / 1ps
module bbc_fdcore #(
    parameter [23:0] FD_LINE = 24'h1C0000,      // DDR2 0x01C00000, 1 MB a drive
    parameter [23:0] FD_STRIDE = 24'h010000
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         ce1,
    input  wire         fast,
    input  wire         fastb,                  // also single density bytes every 32 us (not for the 8271: its DFS needs 40 us a byte)
    input  wire [6:0]   geom0, geom1,
    input  wire         drv,
    input  wire         side,
    input  wire         mfm,
    input  wire         sel,                    // a drive is selected
    input  wire         step,                   // one clock
    input  wire         step_in,
    output wire         tr0,
    output wire         wp,
    output wire         ready,
    output reg          index = 1'b0,
    output reg          index_p = 1'b0,         // one clock at its start
    output wire [6:0]   head,
    // find
    input  wire         find,                   // one clock
    input  wire         f_any,
    input  wire [7:0]   f_sec,
    input  wire [7:0]   f_trk,
    input  wire         f_chk,                  // the ID has to carry f_trk
    input  wire [2:0]   f_revs,
    output reg          f_ok = 1'b0,
    output reg          f_to = 1'b0,
    output reg  [4:0]   id_sec = 5'd0,          // the sector found
    // transfer
    input  wire         rd,                     // one clock: read the sector found
    input  wire         wr,
    input  wire         fill,                   // one clock: write f_sec of this track full of wr_d
    input  wire         stop,                   // one clock: give up
    output reg          rd_stb = 1'b0,
    output wire [7:0]   rd_d,
    output reg          wr_req = 1'b0,
    output reg          wr_stb = 1'b0,
    input  wire [7:0]   wr_d,
    output reg          done = 1'b0,            // one clock: the sector is over (written: it is in the DDR2)
    output wire         busy,
    // dirty log: units of 4 KB
    output reg          dl_we = 1'b0,
    output reg  [8:0]   dl = 9'd0,              // {drive, unit}
    // DDR2 client
    output reg          m_req = 1'b0,
    output reg          m_we = 1'b0,
    output reg  [23:0]  m_line = 24'd0,
    output reg  [127:0] m_wdata = 128'd0,
    input  wire         m_ack,
    input  wire [127:0] m_rdata
);
    reg [6:0]  hd0 = 7'd0, hd1 = 7'd0;
    wire [6:0] g = drv ? geom1 : geom0;
    assign head = drv ? hd1 : hd0;
    assign tr0 = (head == 7'd0);
    assign wp = g[1];
    assign ready = sel & g[0];
    wire [4:0] spt = (g[6:5] == 2'd0) ? 5'd10 : (g[6:5] == 2'd1) ? 5'd16 : 5'd18;
    wire [14:0] slot = (g[6:5] == 2'd0) ? 15'd20000 : (g[6:5] == 2'd1) ? 15'd12500 : 15'd11111;
    wire       on_disk = ready & (mfm == g[3]) & (~side | g[2]) & (head < (g[4] ? 7'd80 : 7'd40));
    // ---- the disk turns: 200 ms, the slot of a sector
    reg [17:0] rot = 18'd0;
    reg [14:0] sl = 15'd0;
    reg [4:0]  sn = 5'd0;
    always @(posedge clk) begin
        index_p <= 1'b0;
        if (ce1) begin
            if (rot >= (fast ? 18'd49999 : 18'd199999)) begin rot <= 18'd0; sl <= 15'd0; sn <= 5'd0; index_p <= ready; end
            else begin
                rot <= rot + 18'd1;
                if (sl >= (fast ? {2'd0, slot[14:2]} : slot) - 15'd1) begin sl <= 15'd0; sn <= sn + 5'd1; end
                else sl <= sl + 15'd1;
            end
            index <= ready & (rot < 18'd4000);
        end
        if (step) begin
            if (step_in) begin if (head < 7'd84) begin if (drv) hd1 <= hd1 + 7'd1; else hd0 <= hd0 + 7'd1; end end
            else if (head != 7'd0) begin if (drv) hd1 <= hd1 - 7'd1; else hd0 <= hd0 - 7'd1; end
        end
    end
    wire id_now = ce1 & on_disk & (sl == 15'd400) & (sn < spt);

    // ---- where the sector lies in the image, in sectors of 256 bytes
    reg  [4:0]  tsec = 5'd0;
    wire [7:0]  trk = g[2] ? {head, side} : {1'b0, head};
    wire [12:0] lba = ((g[6:5] == 2'd0) ? {2'b00, trk, 3'b000} + {4'd0, trk, 1'b0} : (g[6:5] == 2'd1) ? {1'b0, trk, 4'b0000} : {1'b0, trk, 4'b0000} + {4'd0, trk, 1'b0})
                      + {8'd0, tsec};
    wire [23:0] base = FD_LINE + (drv ? FD_STRIDE : 24'd0) + {7'd0, lba, 4'd0};

    // ---- the sector buffer
    (* ram_style = "block" *) reg [7:0] ram [0:255];
    reg  [7:0]  ba = 8'd0, bq = 8'd0, bd = 8'd0;
    reg         bw = 1'b0;
    always @(posedge clk) begin if (bw) ram[ba] <= bd; bq <= ram[ba]; end
    assign rd_d = bq;

    localparam [3:0] I = 4'd0, FD = 4'd1, LR = 4'd2, LP = 4'd3, SR = 4'd4, SW = 4'd5, G0 = 4'd6, G1 = 4'd7, G2 = 4'd8, PW = 4'd9, FL = 4'd10, WE = 4'd11;
    reg [3:0]   s = I;
    reg [2:0]   rv = 3'd0;
    reg [4:0]   ln = 5'd0;
    reg [3:0]   k = 4'd0;
    reg [8:0]   n = 9'd0;
    reg [9:0]   bt = 10'd0;
    reg [127:0] acc = 128'd0;
    wire [9:0]  byt = (fastb | mfm) ? 10'd31 : 10'd63;
    assign busy = (s != I);
    always @(posedge clk) begin
        f_ok <= 1'b0; f_to <= 1'b0; rd_stb <= 1'b0; wr_req <= 1'b0; wr_stb <= 1'b0; done <= 1'b0; dl_we <= 1'b0; bw <= 1'b0;
        if (m_ack) m_req <= 1'b0;
        case (s)
            I: begin
                if (find) begin s <= FD; rv <= 3'd0; end
                else if (rd) begin s <= LR; ln <= 5'd0; tsec <= id_sec; end
                else if (wr) begin s <= SW; n <= 9'd0; bt <= 10'd0; tsec <= id_sec; wr_req <= 1'b1; end
                else if (fill && f_sec >= {3'd0, spt}) done <= 1'b1;               // more sectors than the image has
                else if (fill) begin s <= FL; ba <= 8'd0; tsec <= f_sec[4:0]; bd <= wr_d; bw <= 1'b1; end
            end
            FD: begin
                if (id_now && (!f_chk || f_trk == {1'b0, head}) && (f_any || f_sec == {3'd0, sn})) begin id_sec <= sn; f_ok <= 1'b1; s <= I; end
                else if (index_p) begin rv <= rv + 3'd1; if (rv == f_revs) begin f_to <= 1'b1; s <= I; end end
                else if (ce1 && !ready && !index_p && rot == 18'd0) begin rv <= rv + 3'd1; if (rv == f_revs) begin f_to <= 1'b1; s <= I; end end
            end
            // ---- DDR2 -> buffer
            LR: if (!m_req) begin m_req <= 1'b1; m_we <= 1'b0; m_line <= base + {19'd0, ln}; k <= 4'd0; s <= LP; end
            LP: if (!m_req) begin                                           // the line stands on m_rdata: 16 bytes
                bw <= 1'b1; bd <= m_rdata[8*k +: 8]; ba <= {ln[3:0], k}; k <= k + 4'd1;
                if (k == 4'd15) begin ln <= ln + 5'd1; s <= (ln == 5'd15) ? SR : LR; n <= 9'd0; bt <= 10'd0; end
            end
            // ---- buffer -> controller
            SR: begin
                ba <= n[7:0];
                if (ce1) begin
                    bt <= bt + 10'd1;
                    if (bt == byt) begin
                        bt <= 10'd0;
                        if (n[8]) begin done <= 1'b1; s <= I; end
                        else begin rd_stb <= 1'b1; n <= n + 9'd1; end
                    end
                end
            end
            // ---- controller -> buffer
            SW: if (ce1) begin
                bt <= bt + 10'd1;
                if (bt == byt) begin
                    bt <= 10'd0; wr_stb <= 1'b1; bw <= 1'b1; ba <= n[7:0]; bd <= wr_d; n <= n + 9'd1;
                    if (n[7:0] == 8'hFF) begin s <= WE; end else wr_req <= 1'b1;
                end
            end
            FL: begin bw <= 1'b1; ba <= ba + 8'd1; if (ba == 8'hFF) begin bw <= 1'b0; s <= WE; end end
            WE: begin ln <= 5'd0; k <= 4'd0; ba <= 8'd0; s <= G0; end
            // ---- buffer -> DDR2
            G0: s <= G1;                                                    // the address, the RAM's register
            G1: begin acc <= {bq, acc[127:8]}; k <= k + 4'd1; ba <= ba + 8'd1; s <= (k == 4'd15) ? G2 : G0; end
            G2: if (!m_req) begin m_req <= 1'b1; m_we <= 1'b1; m_line <= base + {19'd0, ln}; m_wdata <= acc; s <= PW; end
            PW: if (!m_req) begin
                ln <= ln + 5'd1;
                if (ln == 5'd15) begin s <= I; done <= 1'b1; dl_we <= 1'b1; dl <= {drv, lba[11:4]}; end
                else s <= G0;
            end
            default: s <= I;
        endcase
        if (stop | reset) begin if (s == FD || s == SR || s == SW) begin s <= I; done <= 1'b0; rd_stb <= 1'b0; wr_req <= 1'b0; end end
    end
endmodule
