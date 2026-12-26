// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: 512 byte blocks of the application's files (hard disks 0 and 1, the SD card = unit 2): one buffer, the DDR2's staging sector and the mailbox of the
// base's [sector_media] engine (a request stands until its tag is answered; the scheme is MultiCore's cores/amiga/rtl/trx/amiga_sdc.v). Written for this project.
// A client raises get (the block is read into the buffer unless it is there) or put (the buffer is written to the block it holds) and waits for ack.
`timescale 1ns / 1ps
module bbc_blk #(
    parameter [23:0] STAGE_LINE = 24'h1E0000        // DDR2 0x01E00000
) (
    input  wire         clk,
    input  wire         reset,                      // the machine's reset: the buffer is forgotten, a running request runs to its end
    input  wire         get,                        // one clock
    input  wire         put,                        // one clock
    input  wire         claim,                      // one clock: the client fills the whole buffer itself; it is block {unit, lba} from now on
    input  wire [1:0]   unit,
    input  wire [31:0]  lba,
    output reg          ack = 1'b0,
    output wire         busy,
    input  wire [2:0]   drop,                       // one clock: a unit got another file
    // the buffer: address, one clock, data
    input  wire [8:0]   b_a,
    input  wire         b_we,
    input  wire [7:0]   b_d,
    output wire [7:0]   b_q,
    // mailbox
    output reg          mb_tgl = 1'b0,
    output reg          mb_we = 1'b0,
    output reg  [1:0]   mb_unit = 2'd0,
    output reg  [31:0]  mb_lba = 32'd0,
    output reg  [3:0]   mb_tag = 4'd0,
    input  wire         mb_done_tgl,
    input  wire [3:0]   mb_done_tag,
    // DDR2 client
    output reg          m_req = 1'b0,
    output reg          m_we = 1'b0,
    output reg  [23:0]  m_line = 24'd0,
    output reg  [127:0] m_wdata = 128'd0,
    input  wire         m_ack,
    input  wire [127:0] m_rdata
);
    (* ram_style = "block" *) reg [7:0] ram [0:511];
    reg  [8:0] ia = 9'd0;
    reg        iw = 1'b0;
    reg  [7:0] id = 8'd0, q = 8'd0;
    wire [8:0] ra = busy ? ia : b_a;
    wire       rw = busy ? iw : b_we;
    always @(posedge clk) begin if (rw) ram[ra] <= busy ? id : b_d; q <= ram[ra]; end
    assign b_q = q;
    localparam [3:0] I = 4'd0, MB = 4'd1, MW = 4'd2, LR = 4'd3, LP = 4'd4, G0 = 4'd5, G1 = 4'd6, G2 = 4'd7, PW = 4'd8, OK = 4'd9, M2 = 4'd10;
    reg [3:0]   s = I;
    reg         wr = 1'b0, val = 1'b0;
    reg [5:0]   ln = 6'd0;
    reg [3:0]   k = 4'd0;
    reg [127:0] acc = 128'd0;
    reg [1:0]   u = 2'd0;
    reg [31:0]  l = 32'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] md = 3'd0;
    reg [3:0]   ans = 4'd0;
    assign busy = (s != I);
    always @(posedge clk) begin
        ack <= 1'b0; iw <= 1'b0;
        md <= {md[1:0], mb_done_tgl};
        if (md[2] ^ md[1]) ans <= mb_done_tag;
        if (m_ack) m_req <= 1'b0;
        case (s)
            I: begin
                ln <= 6'd0; k <= 4'd0; ia <= 9'd0;
                if (get) begin
                    if (val && u == unit && l == lba) ack <= 1'b1;
                    else begin u <= unit; l <= lba; val <= 1'b0; wr <= 1'b0; s <= MB; end
                end else if (claim) begin u <= unit; l <= lba; val <= 1'b0; end
                else if (put) begin wr <= 1'b1; s <= G0; end
            end
            MB: begin mb_we <= wr; mb_unit <= u; mb_lba <= l; mb_tag <= mb_tag + 4'd1; s <= MW; end
            MW: begin mb_tgl <= ~mb_tgl; s <= M2; end
            M2: if (ans == mb_tag) s <= wr ? OK : LR;
            LR: if (!m_req) begin m_req <= 1'b1; m_we <= 1'b0; m_line <= STAGE_LINE + {18'd0, ln}; k <= 4'd0; s <= LP; end
            LP: if (!m_req) begin
                iw <= 1'b1; id <= m_rdata[8*k +: 8]; ia <= {ln[4:0], k}; k <= k + 4'd1;
                if (k == 4'd15) begin ln <= ln + 6'd1; s <= (ln == 6'd31) ? OK : LR; end
            end
            G0: s <= G1;
            G1: begin acc <= {q, acc[127:8]}; k <= k + 4'd1; ia <= ia + 9'd1; s <= (k == 4'd15) ? G2 : G0; end
            G2: if (!m_req) begin m_req <= 1'b1; m_we <= 1'b1; m_line <= STAGE_LINE + {18'd0, ln}; m_wdata <= acc; s <= PW; end
            PW: if (!m_req) begin ln <= ln + 6'd1; s <= (ln == 6'd31) ? MB : G0; end
            default: begin ack <= 1'b1; val <= 1'b1; s <= I; end            // OK (iw of the last byte is out)
        endcase
        if (reset || (drop[0] && u == 2'd0) || (drop[1] && u == 2'd1) || (drop[2] && u == 2'd2)) val <= 1'b0;
    end
endmodule
