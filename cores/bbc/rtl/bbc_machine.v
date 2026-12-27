// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the machine: Model B, Model B+ and Master 128 with their processor, memory map, chips, disks, second processor and sound. Written for this project
// after the Advanced User Guides and the Master Reference Manual; the 1 MHz bus rules and the paging corner cases follow jsbeeb's src/6502.js (GPL-3.0).
//
// One clock, clk (the host's sys_clk, 31.5278 MHz). The machine's 16 MHz comes as ce16 from an accumulator (32/63 of clk, + 0.09 %); a cycle that waits for the
// DDR2 (a paged ROM line that is not in the cache) or for the SD card's file keeps ce16 back, and the lost pulses follow as soon as it goes on: the machine runs
// cycle for cycle as the real one, only its clock wobbles.
`timescale 1ns / 1ps
module bbc_machine #(
    parameter integer SIMFAST = 0                   // 1: a 16 MHz pulse every clock (simulation only: twice as fast)
) (
    input  wire         clk,
    input  wire         halt,                       // Freeze: no ce16
    output wire         halted,
    input  wire         por,                        // power on reset (also: ROMs or the model changed)
    input  wire         brk,                        // BREAK
    // settings (quasi static)
    input  wire [1:0]   model,                      // 0 B, 1 B+, 2 Master 128
    input  wire [1:0]   fdc,                        // Model B: 0 none, 1 8271, 2 1770 (B+ and Master: always a 1770)
    input  wire [1:0]   speed,                      // processor 2, 4, 8 MHz
    input  wire [15:0]  swram,                      // paged banks that are RAM
    input  wire [7:0]   links,                      // the keyboard's start options (as *FX 255)
    input  wire         nula, m5_on, tube_on, tube_fast, fd_fast, tape_fast, tape_snd, scsi_on,
    input  wire [6:0]   geom0, geom1,
    input  wire [2:0]   hd_present,
    input  wire [31:0]  hd_size0, hd_size1,
    input  wire [2:0]   hd_drop,
    // input
    input  wire [127:0] keys,
    input  wire [15:0]  adc0, adc1, adc2, adc3,
    input  wire [1:0]   fire,                       // 1 = down
    input  wire [7:0]   user_in,                    // user port levels (mouse), 1 = high
    input  wire [1:0]   user_cb,
    // tape
    input  wire         tape_play, tape_seek,
    input  wire [21:0]  tape_seek_pos,
    output wire [21:0]  tape_pos,
    output wire         tape_eot, tape_motor,
    // clock chip, application side
    input  wire         rtc_we,
    input  wire [5:0]   rtc_a,
    input  wire [7:0]   rtc_d,
    output wire [7:0]   rtc_q, rtc_cnt,
    // the application's window into the two RAMs
    input  wire         w_req, w_we,
    input  wire [15:0]  w_a,
    input  wire [7:0]   w_d,
    output wire         w_done,
    output wire [7:0]   w_q,
    // picture
    output reg          px = 1'b0,                  // one clock a pixel (16 MHz)
    output wire [15:0]  rgb0, rgb1,
    output wire         hs, vs, half,
    output wire         v_vis, v_rs, v_tt,           // this line is one of the display's; the first of a character row; teletext
    // sound, signed
    output reg  signed [15:0] snd_l = 16'sd0,
    output reg  signed [15:0] snd_r = 16'sd0,
    // lights
    output wire         led_caps, led_shift, led_disk, led_hd,
    // disks
    output wire         dl_we,
    output wire [8:0]   dl,
    output wire         mb_tgl, mb_we,
    output wire [1:0]   mb_unit,
    output wire [31:0]  mb_lba,
    output wire [3:0]   mb_tag,
    input  wire         mb_done_tgl,
    input  wire [3:0]   mb_done_tag,
    // DDR2
    input  wire         ui_clk, ui_rst,
    output wire [26:0]  c_addr,
    output wire [2:0]   c_cmd,
    output wire         c_en,
    input  wire         c_rdy,
    output wire [127:0] c_wdf_data,
    output wire [15:0]  c_wdf_mask,
    output wire         c_wdf_wren,
    input  wire [127:0] c_rd_data,
    input  wire         c_rd_valid,
    output wire         ddr_err,
    output wire [15:0]  dbg_pc, dbg_ppc,
    output wire         running
);
    wire m_b = (model == 2'd0), m_bp = (model == 2'd1), m_ma = model[1];
    // ================================================================ clock
    reg  [6:0] acc = 7'd0;
    wire       mem_ready;
    wire       wait_boot = ~mem_ready;               // the OS is on its way from the DDR2 into its block RAM
    reg  [7:0] owe = 8'd0;                          // pulses to give
    wire       stall_mem, sd_hold;
    reg  [3:0] ph = 4'd0;                           // 16 MHz ticks of a 1 MHz cycle
    wire       cpu_end;                             // the processor's cycle would end with the next tick
    wire       ce16 = (owe != 8'd0) & ~halt & ~(cpu_end & stall_mem) & ~(sd_hold & ph == 4'd15) & ~wait_boot;
    reg        halt_q = 1'b0;
    assign halted = halt_q;
    wire       add = (acc >= 7'd31) | (SIMFAST != 0);                       // 32 of 63
    always @(posedge clk) begin
        halt_q <= halt;
        acc <= add ? acc - 7'd31 : acc + 7'd32;
        if (halt | wait_boot | sd_hold) begin if (ce16) owe <= owe - 8'd1; end      // no debt for a wait that was asked for
        else if (add & ~ce16) owe <= (owe == 8'd255) ? owe : owe + 8'd1;
        else if (~add & ce16) owe <= owe - 8'd1;
        if (ce16) ph <= ph + 4'd1;
        px <= ce16;
    end
    wire ce1 = ce16 & (ph == 4'd15);
    wire ce1m = ce16 & (ph == 4'd7);

    // ================================================================ reset
    reg  [15:0] rc = 16'd0;
    reg         prst = 1'b1, brst = 1'b1;           // power on, and any reset
    always @(posedge clk) begin
        if (por) begin rc <= 16'd0; prst <= 1'b1; brst <= 1'b1; end
        else if (brk) begin rc <= 16'd0; brst <= 1'b1; end
        else if (mem_ready) begin
            if (!rc[15]) rc <= rc + {15'd0, ce16};
            else begin prst <= 1'b0; brst <= 1'b0; end
        end
    end
    assign running = ~brst;

    // ================================================================ processor
    wire [15:0] a, cpc;
    wire [7:0]  cdo;
    wire        cwe, csync;
    reg  [7:0]  cdi;
    wire        cpu_ce, irq, nmi;
    bbc_cpu cpu (.clk(clk), .ce(cpu_ce), .reset(brst), .c02(m_ma), .irq_n(~irq), .nmi_n(~nmi), .din(cdi), .addr(a), .dout(cdo), .we(cwe), .sync(csync), .vpull(),
                 .pc_o(cpc), .load(1'b0), .load_r(56'd0), .regs());
    assign dbg_pc = cpc;

    // ---- paging
    reg  [7:0] romsel = 8'd0, acccon = 8'd0;        // acccon: IRR TST IFJ ITU Y X E D (Master); the B+'s &FE34 b7 = shadow in b0's place
    reg        shen = 1'b0;                         // B+: shadow RAM on
    reg        vdu = 1'b0;                          // the running instruction was fetched from the VDU drivers
    wire       tst = m_ma & acccon[6];
    wire       a_io = (a[15:8] == 8'hFC) | (a[15:8] == 8'hFD) | (a[15:8] == 8'hFE);
    wire       io = a_io & ~(tst & ~cwe);
    wire       lo = ~a[15];
    wire       sh_win = lo & (a[14:12] >= 3'd3);                            // 3000-7FFF
    wire       sh_sel = m_ma ? (vdu ? (acccon[3] ? acccon[2] : acccon[1]) : acccon[2]) : m_bp ? (shen & vdu) : 1'b0;
    wire       hazel = m_ma & acccon[3] & (a[15:13] == 3'b110);             // C000-DFFF
    wire       andy = (a[15:12] == 4'h8 & romsel[7] & (m_ma | m_bp)) | (m_bp & romsel[7] & (a[15:12] == 4'h9 | a[15:12] == 4'hA));      // the B+'s 12 KB go up to AFFF
    wire       s_main = lo & ~(sh_win & sh_sel);
    wire       s_shad = (sh_win & sh_sel) | hazel | andy;
    wire       s_sw = (a[15:14] == 2'b10) & ~andy;
    wire       s_os = (a[15:14] == 2'b11) & ~hazel & ~io;
    // the second 32 KB: 3000-7FFF shadow, 0000-0FFF ANDY, 1000-2FFF HAZEL (B+: 0000-2FFF the 12 KB)
    wire [14:0] a_ram = hazel ? {2'b00, 1'b0, a[11:0]} + {2'b00, a[12], 12'd0} + 15'h1000 : andy ? {1'b0, a[13:12], a[11:0]} : a[14:0];
    wire [3:0] bank = romsel[3:0];

    // ---- the bus: cycles on the 1 MHz devices last until the end of a whole 1 MHz cycle
    wire [2:0] pgf = a[7:5];
    wire       slow = io & ((a[15:9] == 7'b1111110) |                       // FC00-FDFF
                     (m_ma ? (a[7:0] < 8'h20 | a[7:2] == 6'b001010 | (a[7:0] >= 8'h40 & a[7:0] < 8'hA0))
                           : (pgf == 3'd0 | pgf == 3'd2 | pgf == 3'd3 | pgf == 3'd6)));
    reg        whole = 1'b0;                        // the cycle has seen the start of a 1 MHz cycle
    wire       tick = (speed == 2'd0) ? (ph[2:0] == 3'd7) : (speed == 2'd1) ? (ph[1:0] == 2'd3) : ph[0];
    reg        settled = 1'b0;                      // a clock after the address changed, the RAMs have not read yet
    assign cpu_end = settled & (slow ? (ph == 4'd15 & whole) : tick);
    assign cpu_ce = ce16 & cpu_end;
    reg        startp = 1'b0;                       // the cycle began at the start of a 1 MHz cycle
    always @(posedge clk) begin
        settled <= ~cpu_ce;
        if (cpu_ce) whole <= (ph == 4'd15);
        else if (ce16 && ph == 4'd15) whole <= 1'b1;
        if (cpu_ce & csync) vdu <= m_ma ? (a[15:13] == 3'b110) : (a[15:13] == 3'b110) | (a[15:12] == 4'hA & romsel[7]);
        if (cpu_ce & cwe & io & a[15:8] == 8'hFE) begin
            if (a[7:2] == 6'b001100 || (m_b && a[7:4] == 4'h3)) romsel <= m_ma ? {cdo[7], 3'd0, cdo[3:0]} : {cdo[7] & m_bp, 3'd0, cdo[3:0]};
            if (a[7:2] == 6'b001101) begin if (m_ma) acccon <= cdo; else shen <= cdo[7]; end
        end
        if (brst) begin romsel <= 8'd0; acccon <= 8'd0; shen <= 1'b0; vdu <= 1'b0; end
    end
    // ---- chip selects
    wire fe = io & (a[15:8] == 8'hFE);
    wire c_crtc = fe & (a[7:3] == 5'b00000);
    wire c_acia = fe & (a[7:3] == 5'b00001);
    wire c_sula = fe & (a[7:3] == 5'b00010);
    wire c_fe18 = fe & (a[7:3] == 5'b00011);
    wire c_vula = fe & cwe & (m_ma ? (a[7:2] == 6'b001000) : (a[7:4] == 4'h2));
    wire c_sys  = fe & (a[7:5] == 3'b010);
    wire c_usr  = fe & (a[7:5] == 3'b011);
    wire c_fdc  = m_ma ? fe & (a[7:3] == 5'b00100 & a[2] | a[7:2] == 6'b001010) : fe & (a[7:5] == 3'b100);      // Master FE24-FE2B, B FE80-FE9F
    wire c_adc  = m_ma ? c_fe18 : fe & (a[7:5] == 3'b110);
    wire c_tube = fe & (a[7:5] == 3'b111);
    wire c_mmc  = fe & (m_ma ? (a[7:0] == 8'hDC) : (a[7:0] == 8'h18));
    wire c_scsi = scsi_on & io & (a[15:4] == 12'hFC4) & (a[3:2] == 2'b00);
    wire c_m5   = m5_on & io & ((a[15:0] == 16'hFCFF) | (a[15:8] == 8'hFD));

    // ================================================================ memory
    localparam integer NC = 5;                      // DDR2 clients: ROM cache, blocks, floppies, tape, second processor
    wire [NC-1:0] d_req, d_we, d_ack;
    wire [NC*24-1:0] d_line;
    wire [NC*16-1:0] d_mask;
    wire [NC*128-1:0] d_wd;
    wire [127:0] d_rd;
    wire [7:0] q_main, q_shad, q_os, q_sw, v_d;
    wire [14:0] v_a;
    wire       v_sh;
    bbc_mem mem (
        .clk(clk), .boot(por), .ready(mem_ready), .ce(cpu_ce), .a_ram(a_ram), .a_rom(a[13:0]), .bank(bank), .s_main(s_main), .s_shad(s_shad), .s_os(s_os), .s_sw(s_sw),
        .we(cwe), .sw_ram(swram[bank]), .d(cdo), .q_main(q_main), .q_shad(q_shad), .q_os(q_os), .q_sw(q_sw), .stall(stall_mem),
        .v_a(v_a), .v_shad(v_sh), .v_q(v_d), .w_req(w_req), .w_we(w_we), .w_a(w_a), .w_d(w_d), .w_done(w_done), .w_q(w_q),
        .m_req(d_req[0]), .m_we(d_we[0]), .m_line(d_line[0*24 +: 24]), .m_mask(d_mask[0*16 +: 16]), .m_wdata(d_wd[0*128 +: 128]), .m_ack(d_ack[0]), .m_rdata(d_rd)
    );
    bbc_ddr #(.N(NC)) ddr (
        .clk(clk), .rst(1'b0), .req(d_req), .we(d_we), .line(d_line), .mask(d_mask), .wdata(d_wd), .ack(d_ack), .rdata(d_rd), .err(ddr_err), .idle(),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask),
        .c_wdf_wren(c_wdf_wren), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid)
    );
    assign d_mask[NC*16-1:16] = {(NC-1)*16{1'b1}};

    // ================================================================ video
    wire        fast, tt, de, de_tt, de_v, cur, isv, field;
    wire [13:0] ma;
    wire [4:0]  ra;
    wire [1:0]  cskew;
    wire [7:0]  crtc_q;
    reg  [7:0]  ic32 = 8'hFF;
    wire        ce_ch = ce16 & (fast ? (ph[2:0] == 3'd7) : (ph == 4'd15));
    wire        lpstb;
    bbc_crtc crtc (.clk(clk), .reset(prst), .ce(ce_ch), .tt(tt), .wr(cpu_ce & c_crtc & cwe), .a0(a[0]), .din(cdo), .dout(crtc_q), .lpstb(lpstb),
        .ma(ma), .ra(ra), .de(de), .de_tt(de_tt), .de_v(de_v), .hs(hs), .vs(vs), .cur(cur), .cskew(cskew), .ilace_sv(isv), .field(field), .half(half));
    assign v_vis = de_v;
    assign v_rs = (ra[4:1] == 4'd0) & (isv | ~ra[0]);
    assign v_tt = tt;
    // IC39: hardware scrolling wraps at the start of the screen the system VIA's latch gives
    reg  [3:0]  sub;
    always @* case (ic32[5:4]) 2'd0: sub = 4'd8; 2'd1: sub = 4'd4; 2'd2: sub = 4'd10; default: sub = 4'd5; endcase
    wire [3:0]  mhi = ma[12] ? ma[11:8] - sub : ma[11:8];
    assign v_a = ma[13] ? {(ma[11] | m_ma), 4'b1111, ma[9:0]} : {mhi, ma[7:0], ra[2:0]};
    assign v_sh = m_ma ? acccon[0] : (m_bp & shen);
    wire [2:0]  t_fg, t_bg;
    wire [1:0]  t_w0, t_w1;
    wire        t_ok;
    bbc_saa5050 txt (.clk(clk), .reset(prst), .ce16(ce16), .ce_ch(ce_ch), .slow(~fast), .d(v_d), .ma13(ma[13]), .de_tt(de_tt), .de_v(de_v), .vs(vs),
        .fg(t_fg), .bg(t_bg), .w0(t_w0), .w1(t_w1), .ok(t_ok));
    bbc_ula ula (.clk(clk), .reset(prst), .ce16(ce16), .ce_ch(ce_ch), .nula(nula), .wr(cpu_ce & c_vula), .a(a[1:0]), .din(cdo), .fast(fast), .tt(tt),
        .d(v_d), .de(de), .cur(cur), .cskew(cskew), .t_fg(t_fg), .t_bg(t_bg), .t_w0(t_w0), .t_w1(t_w1), .t_ok(t_ok), .rgb0(rgb0), .rgb1(rgb1));

    // ================================================================ system VIA: keyboard, sound, latch, clock chip
    wire [7:0]  sv_q, sv_pa, sv_paoe, sv_pb, sv_pboe;
    wire        sv_irq, key7, key2, eoc_n, sv_cb2, sv_cb2oe;
    wire [7:0]  rtc_do;
    wire        rtc_drv;
    wire [7:0]  pbl = (sv_pb & sv_pboe) | (~sv_pboe & {2'b11, ~fire[1], ~fire[0], 4'hF});
    wire [7:0]  slow_o = (sv_pa & sv_paoe) | ~sv_paoe;
    wire        kbe = ~ic32[3];                     // the keyboard drives PA7
    wire [7:0]  slowb = slow_o & (rtc_drv ? rtc_do : 8'hFF);
    wire [7:0]  pal = {kbe ? (key7 & (slowb[7] | ~sv_paoe[7])) : slowb[7], slowb[6:0]};
    bbc_via sysvia (.clk(clk), .reset(prst), .ce1(ce1), .ce1m(ce1m), .cs(c_sys & cpu_ce), .we(cwe), .rs(a[3:0]), .din(cdo), .dout(sv_q),
        .pa_i(pal), .pa_o(sv_pa), .pa_oe(sv_paoe), .ca1(vs), .ca2_i(key2), .ca2_o(), .ca2_oe(),
        .pb_i(pbl), .pb_o(sv_pb), .pb_oe(sv_pboe), .cb1_i(eoc_n), .cb1_o(), .cb1_oe(), .cb2_i(1'b1), .cb2_o(sv_cb2), .cb2_oe(sv_cb2oe), .irq(sv_irq));
    assign lpstb = sv_cb2oe & sv_cb2;
    // the addressable latch: bit PB2:0 follows PB3
    reg         snw_d = 1'b1;
    always @(posedge clk) begin
        ic32[pbl[2:0]] <= pbl[3];
        snw_d <= ic32[0];
        if (prst) ic32 <= 8'hFF;
    end
    bbc_kbd kbd (.clk(clk), .ce1(ce1), .k(keys), .auto_scan(ic32[3]), .pa(slow_o[6:0]), .pa7(key7), .ca2(key2));
    assign led_caps = ~ic32[6]; assign led_shift = ~ic32[7];
    wire [12:0] sn_o;
    reg  [1:0]  d250 = 2'd0;
    always @(posedge clk) if (ce1) d250 <= d250 + 2'd1;
    bbc_sn76489 sn (.clk(clk), .reset(prst), .ce250k(ce1 & d250 == 2'd3), .wr(snw_d & ~ic32[0]), .d(slow_o), .out(sn_o));
    bbc_rtc rtc (.clk(clk), .ce_chip(m_ma & pbl[6]), .as(pbl[7]), .ds(ic32[2]), .rd(ic32[1]), .ad(slow_o), .q(rtc_do), .drive(rtc_drv),
        .h_we(rtc_we), .h_a(rtc_a), .h_d(rtc_d), .h_q(rtc_q), .cnt(rtc_cnt));

    // ================================================================ user VIA: printer (nothing there), user port (mouse, SD card)
    wire [7:0]  uv_q, uv_pb, uv_pboe;
    wire        uv_irq, uv_ca2, uv_ca2oe, sd_miso;
    wire        sd_on = hd_present[2];
    wire [7:0]  upb = (uv_pb & uv_pboe) | (~uv_pboe & user_in);
    // the card's clock is PB1 and CB1 on one wire: the program drives it by PB1, or the VIA's shift register by CB1
    wire        uv_cb1, uv_cb1oe;
    wire        sd_ck = uv_cb1oe ? uv_cb1 : (uv_pb[1] | ~uv_pboe[1]);
    reg  [7:0]  ack_t = 8'd0;                       // a printer that takes everything: ACK after the strobe
    always @(posedge clk) if (ce1) ack_t <= (uv_ca2oe & ~uv_ca2) ? 8'd20 : (ack_t != 8'd0) ? ack_t - 8'd1 : ack_t;
    bbc_via usrvia (.clk(clk), .reset(brst), .ce1(ce1), .ce1m(ce1m), .cs(c_usr & cpu_ce), .we(cwe), .rs(a[3:0]), .din(cdo), .dout(uv_q),
        .pa_i(8'hFF), .pa_o(), .pa_oe(), .ca1(~(ack_t != 8'd0 & ack_t < 8'd10)), .ca2_i(1'b1), .ca2_o(uv_ca2), .ca2_oe(uv_ca2oe),
        .pb_i(upb), .pb_o(uv_pb), .pb_oe(uv_pboe), .cb1_i(sd_on ? sd_ck : user_cb[0]), .cb1_o(uv_cb1), .cb1_oe(uv_cb1oe), .cb2_i(sd_on ? sd_miso : user_cb[1]), .cb2_o(), .cb2_oe(), .irq(uv_irq));

    // ================================================================ analogue port, serial and tape
    wire [7:0]  adc_q, ser_q;
    wire        ser_irq, tone;
    bbc_adc adc (.clk(clk), .reset(brst), .ce1(ce1), .cs(c_adc & cpu_ce), .we(cwe), .a(a[1:0]), .din(cdo), .dout(adc_q), .ch0(adc0), .ch1(adc1), .ch2(adc2), .ch3(adc3), .eoc_n(eoc_n));
    wire [18:0] t_line;
    bbc_serial ser (.clk(clk), .reset(brst), .ce1(ce1), .cs_acia(c_acia & cpu_ce), .cs_ula(c_sula & cpu_ce), .we(cwe), .a0(a[0]), .din(cdo), .dout(ser_q), .irq(ser_irq),
        .motor(tape_motor), .tone(tone), .play(tape_play), .fast(tape_fast), .seek(tape_seek), .seek_pos(tape_seek_pos), .pos(tape_pos), .eot(tape_eot),
        .t_req(d_req[3]), .t_line(t_line), .t_ack(d_ack[3]), .t_data(d_rd));
    assign d_we[3] = 1'b0; assign d_line[3*24 +: 24] = 24'h110000 + {5'd0, t_line}; assign d_wd[3*128 +: 128] = 128'd0;

    // ================================================================ floppies
    reg  [7:0]  fctl = 8'd0;                        // the 1770's drive control register as the Model B has it: b0 drive 0, b1 drive 1, b2 side, b3 single density, b5 no reset
    wire        has8271 = m_b & (fdc == 2'd1);
    wire        has1770 = ~m_b | (fdc == 2'd2);
    wire        wsel = has1770 & c_fdc & (m_ma ? (a[7:2] == 6'b001010) : (a[2] == 1'b1));
    wire        fcs = has1770 & c_fdc & ~wsel;
    always @(posedge clk) begin
        if (cpu_ce & fcs & cwe) fctl <= m_ma ? {2'b00, cdo[2], 1'b0, cdo[5], cdo[4], cdo[1], cdo[0]} : cdo;
        if (brst) fctl <= 8'd0;
    end
    wire [7:0]  wd_q, i8_q;
    wire        wd_nmi, i8_nmi, wd_mot, i8_mot, wd_step, wd_sin, i8_step, i8_sin, i8_drv, i8_sel, i8_side;
    wire        wd_find, wd_any, wd_chk, wd_rd, wd_wr, wd_fill, wd_stop, i8_find, i8_any, i8_chk, i8_rd, i8_wr, i8_fill, i8_stop;
    wire [7:0]  wd_fs, wd_ft, wd_wd, i8_fs, i8_ft, i8_wd;
    wire        f_tr0, f_wp, f_rdy, f_ix, f_ixp, f_ok, f_to, f_rds, f_wrq, f_wst, f_done, f_busy;
    wire [6:0]  f_head;
    wire [4:0]  f_ids;
    wire [7:0]  f_rd;
    wire        f_drv = has8271 ? i8_drv : ~fctl[0];
    wire        f_side = has8271 ? i8_side : fctl[2];
    bbc_fdcore fd (.clk(clk), .reset(prst), .ce1(ce1), .fast(fd_fast), .fastb(fd_fast & ~has8271), .geom0(geom0), .geom1(geom1), .drv(f_drv), .side(f_side), .mfm(has8271 ? 1'b0 : ~fctl[3]),
        .sel(has8271 ? i8_sel : |fctl[1:0]), .step(has8271 ? i8_step : wd_step), .step_in(has8271 ? i8_sin : wd_sin), .tr0(f_tr0), .wp(f_wp), .ready(f_rdy), .index(f_ix), .index_p(f_ixp),
        .head(f_head), .find(has8271 ? i8_find : wd_find), .f_any(has8271 ? i8_any : wd_any), .f_sec(has8271 ? i8_fs : wd_fs), .f_trk(has8271 ? i8_ft : wd_ft), .f_chk(has8271 ? i8_chk : wd_chk),
        .f_revs(has8271 ? 3'd3 : 3'd5), .f_ok(f_ok), .f_to(f_to), .id_sec(f_ids), .rd(has8271 ? i8_rd : wd_rd), .wr(has8271 ? i8_wr : wd_wr), .fill(has8271 ? i8_fill : wd_fill),
        .stop(has8271 ? i8_stop : wd_stop), .rd_stb(f_rds), .rd_d(f_rd), .wr_req(f_wrq), .wr_stb(f_wst), .wr_d(has8271 ? i8_wd : wd_wd), .done(f_done), .busy(f_busy), .dl_we(dl_we), .dl(dl),
        .m_req(d_req[2]), .m_we(d_we[2]), .m_line(d_line[2*24 +: 24]), .m_wdata(d_wd[2*128 +: 128]), .m_ack(d_ack[2]), .m_rdata(d_rd));
    bbc_wd1770 wd (.clk(clk), .reset(brst | ~has1770 | ~fctl[5]), .ce1(ce1), .fast(fd_fast), .cs(cpu_ce & wsel), .we(cwe), .a(a[1:0]), .din(cdo), .dout(wd_q), .nmi(wd_nmi), .motor(wd_mot),
        .step(wd_step), .step_in(wd_sin), .tr0(f_tr0), .wp(f_wp), .ready(f_rdy), .index(f_ix), .index_p(f_ixp), .find(wd_find), .f_any(wd_any), .f_sec(wd_fs), .f_trk(wd_ft), .f_chk(wd_chk),
        .f_ok(f_ok), .f_to(f_to), .id_sec(f_ids), .head(f_head), .side(f_side), .rd(wd_rd), .wr(wd_wr), .fill(wd_fill), .stop(wd_stop), .rd_stb(f_rds), .rd_d(f_rd), .wr_req(f_wrq),
        .wr_stb(f_wst), .wr_d(wd_wd), .done(f_done), .fbusy(f_busy), .mfm(~fctl[3]));
    bbc_i8271 i8 (.clk(clk), .reset(brst | ~has8271), .ce1(ce1), .fast(fd_fast), .cs(cpu_ce & c_fdc & has8271), .we(cwe), .a(a[2:0]), .din(cdo), .dout(i8_q), .nmi(i8_nmi),
        .drv(i8_drv), .sel(i8_sel), .side(i8_side), .motor(i8_mot), .step(i8_step), .step_in(i8_sin), .tr0(f_tr0), .wp(f_wp), .ready(f_rdy), .rdy0(geom0[0]), .rdy1(geom1[0]), .index(f_ix),
        .index_p(f_ixp), .find(i8_find), .f_any(i8_any), .f_sec(i8_fs), .f_trk(i8_ft), .f_chk(i8_chk), .f_ok(f_ok), .f_to(f_to), .id_sec(f_ids), .head(f_head), .rd(i8_rd), .wr(i8_wr),
        .fill(i8_fill), .stop(i8_stop), .rd_stb(f_rds), .rd_d(f_rd), .wr_req(f_wrq), .wr_stb(f_wst), .wr_d(i8_wd), .done(f_done), .fbusy(f_busy));
    assign led_disk = has8271 ? i8_mot : wd_mot;

    // ================================================================ hard disks and the SD card
    wire [7:0]  sc_q, sd_q, bq;
    wire        sc_irq, sc_act, sc_get, sc_put, sc_bwe, sd_get, sd_put, sd_claim, sd_bwe, sd_act, b_ack, b_busy;
    wire [1:0]  sc_unit;
    wire [31:0] sc_lba, sd_lba;
    wire [8:0]  sc_ba, sd_ba;
    wire [7:0]  sc_bd, sd_bd;
    reg         b_sd = 1'b0;                        // the last request was the card's
    always @(posedge clk) if (sd_get | sd_put | sd_claim) b_sd <= 1'b1; else if (sc_get | sc_put) b_sd <= 1'b0;
    wire        own_sd = sd_act;
    bbc_scsi scsi (.clk(clk), .reset(brst), .cs(cpu_ce & c_scsi), .we(cwe), .a(a[1:0]), .din(cdo), .dout(sc_q), .irq(sc_irq), .present(hd_present[1:0]), .size0(hd_size0), .size1(hd_size1),
        .active(sc_act), .get(sc_get), .put(sc_put), .unit(sc_unit), .lba(sc_lba), .ack(b_ack & ~b_sd), .b_a(sc_ba), .b_we(sc_bwe), .b_d(sc_bd), .b_q(bq));
    bbc_sdcard sdc (.clk(clk), .reset(prst), .present(sd_on), .sclk(sd_ck), .mosi(upb[0]), .miso(sd_miso), .mm_wr(cpu_ce & c_mmc & cwe), .mm_d(cdo), .mm_q(sd_q), .hold(sd_hold),
        .active(sd_act), .get(sd_get), .put(sd_put), .claim(sd_claim), .lba(sd_lba), .ack(b_ack & b_sd), .b_a(sd_ba), .b_we(sd_bwe), .b_d(sd_bd), .b_q(bq));
    bbc_blk blk (.clk(clk), .reset(prst), .get(sc_get | sd_get), .put(sc_put | sd_put), .claim(sd_claim), .unit((sd_get | sd_put | sd_claim) ? 2'd2 : sc_unit),
        .lba((sd_get | sd_put | sd_claim) ? sd_lba : sc_lba), .ack(b_ack), .busy(b_busy), .drop(hd_drop), .b_a(own_sd ? sd_ba : sc_ba), .b_we(own_sd ? sd_bwe : sc_bwe), .b_d(own_sd ? sd_bd : sc_bd), .b_q(bq),
        .mb_tgl(mb_tgl), .mb_we(mb_we), .mb_unit(mb_unit), .mb_lba(mb_lba), .mb_tag(mb_tag), .mb_done_tgl(mb_done_tgl), .mb_done_tag(mb_done_tag),
        .m_req(d_req[1]), .m_we(d_we[1]), .m_line(d_line[1*24 +: 24]), .m_wdata(d_wd[1*128 +: 128]), .m_ack(d_ack[1]), .m_rdata(d_rd));
    assign led_hd = sc_act | sd_act;

    // ================================================================ second processor
    wire [7:0]  tu_q;
    wire        tu_irq;
    reg         pt = 1'b0;
    always @(posedge clk) pt <= ~pt;
    wire        ce_p = tube_fast ? (pt & ~halt) : (ce16 & (ph[1:0] == 2'd3));
    // two cycles of the second processor are at least two clocks apart: the RAM has read (4 MHz pulses can come close after a wait)
    reg         p_ok = 1'b0;
    wire        ce_pp = ce_p & p_ok;
    always @(posedge clk) p_ok <= ~ce_pp;
    bbc_tube tube (.clk(clk), .on(tube_on), .reset(brst), .ce_p(ce_pp), .h_cs(cpu_ce & c_tube), .h_we(cwe), .h_a(a[2:0]), .h_d(cdo), .h_q(tu_q), .h_irq(tu_irq),
        .m_req(d_req[4]), .m_line(d_line[4*24 +: 24]), .m_ack(d_ack[4]), .m_rdata(d_rd), .pc(dbg_ppc));
    assign d_we[4] = 1'b0; assign d_wd[4*128 +: 128] = 128'd0;

    // ================================================================ Music 5000
    wire [7:0]  m5_q;
    wire signed [15:0] m5_l, m5_r;
    assign m5_q = 8'hFF;                            // the card drives nothing onto the bus
    bbc_music5000 m5 (.clk(clk), .on(m5_on), .reset(brst), .ce16(ce16), .wr(cpu_ce & c_m5 & cwe), .a_fd(a[8]), .a(a[7:0]), .d(cdo), .l(m5_l), .r(m5_r));

    // ================================================================ interrupts, the processor's data
    assign irq = sv_irq | uv_irq | ser_irq | tu_irq | sc_irq | (m_ma & acccon[7]);
    assign nmi = wd_nmi | i8_nmi;
    always @* begin
        cdi = 8'hFF;
        if (io) begin
            cdi = (a[15:8] == 8'hFE) ? 8'hFE : 8'hFF;                        // nothing there: FE00-FEFF gives the high byte of the address
            if (c_crtc) cdi = crtc_q;
            else if (c_acia) cdi = ser_q;
            else if (c_sula) cdi = 8'h00;
            else if (c_adc) cdi = adc_q;
            else if (c_mmc) cdi = sd_on ? sd_q : 8'hFE;
            else if (c_sys) cdi = sv_q;
            else if (c_usr) cdi = uv_q;
            else if (wsel) cdi = wd_q;
            else if (c_fdc & has8271) cdi = i8_q;
            else if (m_ma & a[15:2] == 14'h3F8C) cdi = romsel;                // FE30
            else if (m_ma & a[15:2] == 14'h3F8D) cdi = acccon;                // FE34
            else if (c_tube) cdi = tu_q;
            else if (c_scsi) cdi = sc_q;
            else if (c_m5) cdi = m5_q;
        end
        else if (s_main) cdi = q_main;
        else if (s_shad) cdi = q_shad;
        else if (s_sw) cdi = q_sw;
        else cdi = q_os;
    end

    // ================================================================ sound: the SN76489's 13 bits, the tape, the Music 5000
    reg signed [17:0] mxl = 18'sd0, mxr = 18'sd0;
    function signed [15:0] clip(input signed [17:0] v);
        clip = (v > 18'sd32767) ? 16'sd32767 : (v < -18'sd32768) ? -16'sd32768 : v[15:0];
    endfunction
    always @(posedge clk) begin
        mxl <= $signed({3'b000, sn_o, 2'b00}) + $signed({7'd0, tone & tape_snd, 10'd0}) + $signed({{2{m5_l[15]}}, m5_l});
        mxr <= $signed({3'b000, sn_o, 2'b00}) + $signed({7'd0, tone & tape_snd, 10'd0}) + $signed({{2{m5_r[15]}}, m5_r});
        snd_l <= clip(mxl); snd_r <= clip(mxr);
    end
endmodule
