// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the register block, the bytes at 0x101A0000 in the application's window cw_*. The offsets are the ones of app/gateware.toml (TOML A); change
// both together. Made from trx64-mc's core-example (cores/example/rtl/example_regs.v, GPL-3.0, see NOTICE), as the author's Archimedes core.
//   000-003 ID "BBCM", 004 CAPS 0xC0, 005 CAPS2 0x02, 006 CONTRACT 2, 008-00B BUILD, 00C FEATURES (b0 HDF_SIZE counts sectors)
//   010 IRQ_EN, 014 IRQ_CAUSE (write 1 clears): b7 page flip done, b6 video frame start       020-027 DDR_CAL
//   035-036 GEOM_LINES 540, 037-038 PIX_W 720
//   040 MODEL    RW  b1:0 Model B, B+, Master 128; b3:2 the B's disk controller: 0 none, 1 8271, 2 1770; b4 second processor. Taken in a power-on reset
//   041 OPTS     RW  b1:0 processor 2, 4, 8 MHz; b2 fast disks; b3 fast cassette; b4 cassette sound; b5 VideoNuLA; b6 Music 5000 (reset); b7 second processor 8 times as fast
//   042-043 SWRAM RW a paged bank that is RAM (16 bits)
//   044 LINKS    RW  the keyboard's start options, inverted (0 = FF): b2:0 7 - mode, b3 disk start without SHIFT, b5:4 disk timing
//   045 CMD      W   b0 BREAK, b1 with SHIFT (a disk's start), b2 with CTRL, b3 power-on
//   046 INPUT    RW  b0 the joystick ports swapped, b1 stick 1 analogue, b2 stick 2 analogue, b3 AMX mouse, b4 SCSI hard disks
//   048-04C JOYK1, 050-054 JOYK2 RW  a stick's keys: up, down, left, right, fire: b7 on, b6:0 BBC key {row, column}
//   058 POSX, 059 POSY RW  signed: moves the picture (pixels, lines)
//   070 TAPE_CTL RW  b0 play. 071 TAPE_STATUS R b0 at the end, b1 motor. 074-077 TAPE_SEEK W (the write of 077 moves), 078-07B TAPE_POS R (16 bit words)
//   0A0 CTRL b0 reset hold, b1 halt (Freeze). 0A4 STATUS b0 in reset, b1 held, b2 caps lock, b3 shift lock, b4 floppy, b5 hard disk, b6 DDR2 error. 0A8 FRAMES
//   0AC RUN b0 the machine runs (0 until the application has loaded the ROMs). 0AD VMODE b0 idle raster and A/V port at 60 Hz
//   0B0-0BF DBG  four words
//   0C0 FB_LATEST, 0C1 FRAME_SEQ, 0C2-3 FB_OVERRUNS, 0C4-7 FB_BASE (0x01800000), 0C8-B FB_STRIDE (0x00100000)
//   0E0 RAWKEY RW, 0E1 MOUSE_DX, 0E2 MOUSE_DY (sends the pair), 0E3 MOUSE_BTN
//   0E4 CMOS_ADDR, 0E5 CMOS_DATA (1 us after each write), 0E6 CMOS_CNT R changes when the machine changed a byte
//   0F4-0F5 PAD1, 0F6-0F7 PAD2: a USB pad's buttons, the high byte commits
//   100, 110 FLOPPY_MOUNT b0. 101, 111 FLOPPY_GEOM: rtl/bbc_fdcore.v's geom without b0
//   180, 188, 190 HDF_MOUNT b0, 184-187, 18C-18F, 194-197 HDF_SIZE (sectors): hard disks 0 and 1, the SD card
//   1A0 MBOX_STATUS b0 a sector is asked for, b1 write, b3:2 unit, b7:4 tag. 1A4-1A7 MBOX_LBA. 1A8 MBOX_DONE b7:4 the tag answered
//   1F0 DLOG_STATUS b0 not empty, b1 overflow (write clears), 1F1 DLOG_TRACK (4 KB unit), 1F2 DLOG_DRIVE, 1F3 DLOG_POP
//   page 6 (0x6000-0x6FFF) goes to the host's pixel layer; everything else reads 0 and is acknowledged.
`timescale 1ns / 1ps
module bbc_regs #(
    parameter [31:0] ID = 32'h4D434242,         // "BBCM", byte 0 first
    parameter [15:0] GEOM_LINES = 16'd540,
    parameter [15:0] PIX_W = 16'd720
) (
    input  wire        clk,                     // cpu_clk
    input  wire        we,
    input  wire        re,
    input  wire [16:0] addr,
    input  wire [7:0]  wdata,
    output wire [7:0]  rdata,
    output wire        ack,
    output wire        irq,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    output wire        px_we,
    output wire        px_re,
    input  wire [7:0]  px_rdata,
    input  wire        ev_vsync,
    input  wire        ev_flip,
    // settings, quasi static
    output reg  [7:0]  ctrl = 8'd0,
    output reg  [7:0]  run = 8'd0,
    output reg  [7:0]  vmode = 8'd0,
    output reg  [7:0]  model = 8'd0,
    output reg  [7:0]  opts = 8'd0,
    output reg  [7:0]  links = 8'd0,
    output reg  [7:0]  inp = 8'd0,
    output reg  [7:0]  posx = 8'd0,
    output reg  [7:0]  posy = 8'd0,
    output reg  [15:0] swram = 16'd0,
    output reg  [39:0] jk1 = 40'd0,
    output reg  [39:0] jk2 = 40'd0,
    output reg  [7:0]  cmd = 8'd0,
    output reg         cmd_tgl = 1'b0,
    output reg         t_play = 1'b0,
    output reg  [21:0] t_seek = 22'd0,
    output reg         t_seek_tgl = 1'b0,
    output reg  [15:0] pad1 = 16'd0,
    output reg  [15:0] pad2 = 16'd0,
    // other clocks: a value counts when two samples in a row agree
    input  wire [7:0]  status,
    input  wire [31:0] info,
    input  wire [127:0] dbg,
    input  wire [23:0] t_stat,                  // {motor, end, position}
    input  wire [7:0]  cm_rdata,
    input  wire [7:0]  cm_cnt,
    input  wire [7:0]  fb_latest,
    input  wire [7:0]  fb_seq,
    input  wire [15:0] fb_over,
    output reg  [31:0] fb_base = 32'h01800000,
    output reg  [31:0] fb_stride = 32'h00100000,
    output wire        rk_we,
    output wire [7:0]  rk_wdata,
    input  wire        rk_room,
    output reg  [7:0]  m_dx = 8'd0,
    output reg  [7:0]  m_dy = 8'd0,
    output reg         m_tgl = 1'b0,
    output reg  [2:0]  m_btn = 3'd0,
    output reg  [7:0]  cm_addr = 8'd0,
    output reg  [7:0]  cm_wdata = 8'd0,
    output reg         cm_tgl = 1'b0,
    output reg  [7:0]  geom0 = 8'd0,  // b0 = the mount bit
    output reg  [7:0]  geom1 = 8'd0,
    output reg  [2:0]  hd_present = 3'd0,
    output reg  [2:0]  hd_tgl = 3'd0,
    output reg  [31:0] hd_size0 = 32'd0,
    output reg  [31:0] hd_size1 = 32'd0,
    input  wire        mb_tgl,                  // a request; its words stand before the toggle
    input  wire        mb_we,
    input  wire [1:0]  mb_unit,
    input  wire [31:0] mb_lba,
    input  wire [3:0]  mb_tag,
    output reg         mb_done_tgl = 1'b0,
    output reg  [3:0]  mb_done_tag = 4'd0,
    input  wire        dl_empty,                // the dirty log's head, in clk
    input  wire [8:0]  dl_head,
    input  wire        dl_ovf,                  // any clock: a toggle per entry lost
    output reg         dl_pop = 1'b0
);
    reg [31:0] mbl = 32'd0;
    reg [7:0]  pl = 8'd0;                       // a pad's low byte
    (* ASYNC_REG = "TRUE" *) reg [2:0] mbt_s = 3'd0, dlo_s = 3'd0;
    reg        mbw = 1'b0, dlo = 1'b0;
    reg [1:0]  mbu = 2'd0;
    reg [3:0]  mtag = 4'd0;
    wire       mb_pend = mtag != mb_done_tag;
    reg [7:0]  irq_en = 8'd0, cause = 8'd0;
    reg [7:0]  q = 8'd0;
    reg        q_p6 = 1'b0, ack_r = 1'b0;
    wire       p0 = ~addr[16] & (addr[15:12] == 4'h0), p6 = ~addr[16] & (addr[15:12] == 4'h6);
    wire [11:0] off = addr[11:0];
    wire [7:0] ev = {ev_flip, ev_vsync, 6'b000000};
    assign px_we = we & p6;
    assign px_re = re & p6;
    assign rk_we = we & p0 & (off == 12'h0E0);
    assign rk_wdata = wdata;
    assign ack = ack_r;
    assign irq = |(irq_en & cause);
    assign rdata = q_p6 ? px_rdata : q;

    // everything that comes from other clocks: a value counts when two samples in a row agree
    wire [7:0]   s_q; wire [31:0] i_q; wire [127:0] d_q; wire [23:0] t_q; wire [7:0] cc_q, cr_q, l_q, n_q; wire [15:0] o_q;
    bbc_two #(.W(32)) t0 (.clk(clk), .d({fb_latest, fb_seq, fb_over}), .q({l_q, n_q, o_q}));
    bbc_two #(.W(40)) t1 (.clk(clk), .d({t_stat, cm_cnt, cm_rdata}), .q({t_q, cc_q, cr_q}));
    bbc_two #(.W(40)) t2 (.clk(clk), .d({status, info}), .q({s_q, i_q}));
    bbc_two #(.W(32)) t3 (.clk(clk), .d(dbg[31:0]), .q(d_q[31:0]));
    bbc_two #(.W(32)) t4 (.clk(clk), .d(dbg[63:32]), .q(d_q[63:32]));
    bbc_two #(.W(32)) t5 (.clk(clk), .d(dbg[95:64]), .q(d_q[95:64]));
    bbc_two #(.W(32)) t6 (.clk(clk), .d(dbg[127:96]), .q(d_q[127:96]));
    always @(posedge clk) begin
        mbt_s <= {mbt_s[1:0], mb_tgl};
        if (mbt_s[2] ^ mbt_s[1]) begin mbw <= mb_we; mbu <= mb_unit; mbl <= mb_lba; mtag <= mb_tag; end
        dlo_s <= {dlo_s[1:0], dl_ovf};
        if (dlo_s[2] ^ dlo_s[1]) dlo <= 1'b1;
        dl_pop <= 1'b0;
        cause <= cause | ev;
        ack_r <= re | we;
        q_p6 <= re & p6;
        if (we && p0) case (off)
            12'h010: irq_en <= wdata;
            12'h014: cause <= (cause & ~wdata) | ev;
            12'h040: model <= wdata;
            12'h041: opts <= wdata;
            12'h042: swram[7:0] <= wdata;
            12'h043: swram[15:8] <= wdata;
            12'h044: links <= wdata;
            12'h045: begin cmd <= wdata; cmd_tgl <= ~cmd_tgl; end
            12'h046: inp <= wdata;
            12'h048: jk1[7:0] <= wdata;
            12'h049: jk1[15:8] <= wdata;
            12'h04A: jk1[23:16] <= wdata;
            12'h04B: jk1[31:24] <= wdata;
            12'h04C: jk1[39:32] <= wdata;
            12'h050: jk2[7:0] <= wdata;
            12'h051: jk2[15:8] <= wdata;
            12'h052: jk2[23:16] <= wdata;
            12'h053: jk2[31:24] <= wdata;
            12'h054: jk2[39:32] <= wdata;
            12'h058: posx <= wdata;
            12'h059: posy <= wdata;
            12'h070: t_play <= wdata[0];
            12'h074: t_seek[7:0] <= wdata;
            12'h075: t_seek[15:8] <= wdata;
            12'h076: t_seek[21:16] <= wdata[5:0];
            12'h077: t_seek_tgl <= ~t_seek_tgl;
            12'h0A0: ctrl <= wdata;
            12'h0AC: run <= wdata;
            12'h0AD: vmode <= wdata;
            12'h0C4: fb_base[7:0] <= wdata;
            12'h0C5: fb_base[15:8] <= wdata;
            12'h0C6: fb_base[23:16] <= wdata;
            12'h0C7: fb_base[31:24] <= wdata;
            12'h0C8: fb_stride[7:0] <= wdata;
            12'h0C9: fb_stride[15:8] <= wdata;
            12'h0CA: fb_stride[23:16] <= wdata;
            12'h0CB: fb_stride[31:24] <= wdata;
            12'h0E1: m_dx <= wdata;
            12'h0E2: begin m_dy <= wdata; m_tgl <= ~m_tgl; end
            12'h0E3: m_btn <= wdata[2:0];
            12'h0E4: cm_addr <= wdata;
            12'h0E5: begin cm_wdata <= wdata; cm_tgl <= ~cm_tgl; end
            12'h0F4: pl <= wdata;
            12'h0F5: pad1 <= {wdata, pl};
            12'h0F6: pl <= wdata;
            12'h0F7: pad2 <= {wdata, pl};
            12'h100: geom0[0] <= wdata[0];
            12'h101: geom0[7:1] <= wdata[7:1];
            12'h110: geom1[0] <= wdata[0];
            12'h111: geom1[7:1] <= wdata[7:1];
            12'h180: begin hd_present[0] <= wdata[0]; hd_tgl[0] <= ~hd_tgl[0]; end
            12'h188: begin hd_present[1] <= wdata[0]; hd_tgl[1] <= ~hd_tgl[1]; end
            12'h190: begin hd_present[2] <= wdata[0]; hd_tgl[2] <= ~hd_tgl[2]; end
            12'h184: hd_size0[7:0] <= wdata;
            12'h185: hd_size0[15:8] <= wdata;
            12'h186: hd_size0[23:16] <= wdata;
            12'h187: hd_size0[31:24] <= wdata;
            12'h18C: hd_size1[7:0] <= wdata;
            12'h18D: hd_size1[15:8] <= wdata;
            12'h18E: hd_size1[23:16] <= wdata;
            12'h18F: hd_size1[31:24] <= wdata;
            12'h194, 12'h195, 12'h196, 12'h197: ;                               // the card's size: the MMFS reads its own table
            12'h1A8: if (mb_pend && wdata[7:4] == mtag) begin mb_done_tag <= wdata[7:4]; mb_done_tgl <= ~mb_done_tgl; end
            12'h1F0: if (wdata[1]) dlo <= 1'b0;
            12'h1F3: dl_pop <= 1'b1;
            default: ;
        endcase
        q <= 8'h00;
        if (p0) case (off)
            12'h000: q <= ID[7:0];
            12'h001: q <= ID[15:8];
            12'h002: q <= ID[23:16];
            12'h003: q <= ID[31:24];
            12'h004: q <= 8'hC0;
            12'h005: q <= 8'h02;
            12'h006: q <= 8'd2;
            12'h008: q <= build[7:0];
            12'h009: q <= build[15:8];
            12'h00A: q <= build[23:16];
            12'h00B: q <= build[31:24];
            12'h00C: q <= 8'h01;
            12'h010: q <= irq_en;
            12'h014: q <= cause;
            12'h020, 12'h021, 12'h022, 12'h023, 12'h024, 12'h025, 12'h026, 12'h027: q <= ddr_cal[8*off[2:0] +: 8];
            12'h035: q <= GEOM_LINES[7:0];
            12'h036: q <= GEOM_LINES[15:8];
            12'h037: q <= PIX_W[7:0];
            12'h038: q <= PIX_W[15:8];
            12'h040: q <= model;
            12'h041: q <= opts;
            12'h042: q <= swram[7:0];
            12'h043: q <= swram[15:8];
            12'h044: q <= links;
            12'h046: q <= inp;
            12'h048, 12'h049, 12'h04A, 12'h04B, 12'h04C: q <= jk1[8*off[2:0] +: 8];
            12'h050, 12'h051, 12'h052, 12'h053, 12'h054: q <= jk2[8*off[2:0] +: 8];
            12'h058: q <= posx;
            12'h059: q <= posy;
            12'h070: q <= {7'd0, t_play};
            12'h071: q <= {6'd0, t_q[23:22]};
            12'h078: q <= t_q[7:0];
            12'h079: q <= t_q[15:8];
            12'h07A: q <= {2'd0, t_q[21:16]};
            12'h07B: q <= 8'd0;
            12'h0A0: q <= ctrl;
            12'h0A4: q <= s_q;
            12'h0A8, 12'h0A9, 12'h0AA, 12'h0AB: q <= i_q[8*off[1:0] +: 8];
            12'h0AC: q <= run;
            12'h0AD: q <= vmode;
            12'h0C0: q <= l_q;
            12'h0C1: q <= n_q;
            12'h0C2: q <= o_q[7:0];
            12'h0C3: q <= o_q[15:8];
            12'h0C4, 12'h0C5, 12'h0C6, 12'h0C7: q <= fb_base[8*off[1:0] +: 8];
            12'h0C8, 12'h0C9, 12'h0CA, 12'h0CB: q <= fb_stride[8*off[1:0] +: 8];
            12'h0E0: q <= {7'd0, rk_room};
            12'h0E4: q <= cm_addr;
            12'h0E5: q <= cr_q;
            12'h0E6: q <= cc_q;
            12'h0F4: q <= pad1[7:0];
            12'h0F5: q <= pad1[15:8];
            12'h0F6: q <= pad2[7:0];
            12'h0F7: q <= pad2[15:8];
            12'h100: q <= {7'd0, geom0[0]};
            12'h101: q <= {geom0[7:1], 1'b0};
            12'h110: q <= {7'd0, geom1[0]};
            12'h111: q <= {geom1[7:1], 1'b0};
            12'h180: q <= {7'd0, hd_present[0]};
            12'h188: q <= {7'd0, hd_present[1]};
            12'h190: q <= {7'd0, hd_present[2]};
            12'h1A0: q <= {mtag, mbu, mbw, mb_pend};
            12'h1A4, 12'h1A5, 12'h1A6, 12'h1A7: q <= mbl[8*off[1:0] +: 8];
            12'h1F0: q <= {6'd0, dlo, ~dl_empty};
            12'h1F1: q <= dl_head[7:0];
            12'h1F2: q <= {7'd0, dl_head[8]};
            default: if (off[11:4] == 8'h0B) q <= d_q[8*off[3:0] +: 8];
        endcase
    end
endmodule
