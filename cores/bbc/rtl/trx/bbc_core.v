// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the machine (rtl/bbc_machine.v) behind the host's layer-2 socket: registers, input, frame writer, sound, Freeze, the application's window.
// Everything of the machine runs on sys_clk (31.527778 MHz, the System Mode stays PAL); its 50 or 60 Hz are what its CRTC is programmed to.
// The raster the host's scaler and the A/V port lock to is a black one of its own (504 x 312 or, "Video system" NTSC, 501 x 263), it never stops; the BBC's
// picture goes to the host's pixel layer through three frame buffers in the DDR2.
`timescale 1ns / 1ps
module bbc_core #(
    parameter integer SIMFAST = 0               // rtl/bbc_machine.v
) (
    input  wire        sys_clk, sys_rst, cpu_clk, mclk, ui_clk, ui_rst,
    input  wire        reset_req,
    input  wire        halt_req,
    output wire        halted,
    output wire        running,
    output wire        led_disk,
    output wire        av_v60,
    output wire [30:0] av_map,               // bbc_avmap.v
    input  wire [63:0] keys,
    input  wire        restore,
    input  wire [4:0]  joy1, joy2,
    input  wire        dma_req_tgl,
    input  wire [15:0] dma_addr,
    input  wire        dma_we,
    input  wire [7:0]  dma_wdata,
    input  wire        dma_rom,
    output reg         dma_done_tgl = 1'b0,
    output reg  [7:0]  dma_rdata = 8'd0,
    output wire [3:0]  pix_color,
    output wire [9:0]  pix_x,
    output wire [8:0]  pix_y,
    output wire signed [23:0] audio_l, audio_r,
    input  wire        cw_we, cw_re,
    input  wire [16:0] cw_addr,
    input  wire [7:0]  cw_wdata,
    output wire [7:0]  cw_rdata,
    output wire        cw_ack, cw_irq,
    output wire        px_we, px_re,
    input  wire [7:0]  px_rdata,
    input  wire        px_ev_vsync, px_ev_flip,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    input  wire [11:0] dbg_addr,
    output reg  [31:0] j_rdata,
    // the host's general DDR2 port e_* (ui_clk): the frame writer
    output wire [26:0] e_addr,
    output wire [2:0]  e_cmd,
    output wire        e_en,
    input  wire        e_rdy,
    output wire [127:0] e_wdf_data,
    output wire [15:0] e_wdf_mask,
    output wire        e_wdf_wren,
    // the host's real-time DDR2 port c_* (ui_clk): ROMs, disks, tape
    output wire [26:0] c_addr,
    output wire [2:0]  c_cmd,
    output wire        c_en,
    input  wire        c_rdy,
    output wire [127:0] c_wdf_data,
    output wire [15:0] c_wdf_mask,
    output wire        c_wdf_wren,
    input  wire [127:0] c_rd_data,
    input  wire        c_rd_valid
);
    // ================================================================ the application's settings (cpu_clk) in sys_clk: quasi static, two flops
    wire [7:0]  r_ctrl, r_run, r_vmode, r_model, r_opts, r_links, r_inp, r_posx, r_posy, r_cmd, r_geom0, r_geom1;
    wire [15:0] r_swram, r_pad1, r_pad2;
    wire [39:0] r_jk1, r_jk2;
    wire        r_cmd_tgl, r_tplay, r_tseek_tgl;
    wire [21:0] r_tseek;
    wire [2:0]  r_hdp, r_hdt;
    wire [31:0] r_hs0, r_hs1, r_fbbase, r_fbstride;
    localparam integer NQ = 8*8 + 16*3 + 80 + 14 + 3 + 64 + 1 + 2;
    (* ASYNC_REG = "TRUE" *) reg [NQ-1:0] qa = 0;
    reg  [NQ-1:0] qb = 0;
    always @(posedge sys_clk) begin
        qa <= {r_ctrl, r_run, r_model, r_opts, r_links, r_inp, r_posx, r_posy, r_swram, r_pad1, r_pad2, r_jk2, r_jk1, r_geom1[7:1], r_geom0[7:1], r_hdp, r_hs1, r_hs0, r_tplay, r_vmode[1:0]};
        qb <= qa;
    end
    wire [7:0]  s_ctrl, s_run, s_model, s_opts, s_links, s_inp, s_posx, s_posy;
    wire [15:0] s_swram, s_pad1, s_pad2;
    wire [39:0] s_jk1, s_jk2;
    wire [6:0]  s_g0h, s_g1h;
    wire [2:0]  s_hdp;
    wire [31:0] s_hs0, s_hs1;
    wire        s_tplay, s_r60, s_fit;
    assign {s_ctrl, s_run, s_model, s_opts, s_links, s_inp, s_posx, s_posy, s_swram, s_pad1, s_pad2, s_jk2, s_jk1, s_g1h, s_g0h, s_hdp, s_hs1, s_hs0, s_tplay, s_fit, s_r60} = qb;
    (* ASYNC_REG = "TRUE" *) reg [2:0] cmd_s = 3'd0, tsk_s = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] hdt0 = 3'd0, hdt1 = 3'd0, hdt2 = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] gm0 = 3'd0, gm1 = 3'd0;                 // the mount bits: the geometry stands before
    (* ASYNC_REG = "TRUE" *) reg [2:0] hr_s = 3'd0, rr_s = 3'd0;
    always @(posedge sys_clk) begin
        cmd_s <= {cmd_s[1:0], r_cmd_tgl}; tsk_s <= {tsk_s[1:0], r_tseek_tgl};
        hdt0 <= {hdt0[1:0], r_hdt[0]}; hdt1 <= {hdt1[1:0], r_hdt[1]}; hdt2 <= {hdt2[1:0], r_hdt[2]};
        gm0 <= {gm0[1:0], r_geom0[0]}; gm1 <= {gm1[1:0], r_geom1[0]};
        hr_s <= {hr_s[1:0], halt_req}; rr_s <= {rr_s[1:0], reset_req};
    end
    wire        cmd_ev = cmd_s[2] ^ cmd_s[1];

    // ================================================================ resets: power-on and BREAK, with SHIFT or CTRL held for a while
    reg  [7:0]  pcnt = 8'd255;
    wire        por = sys_rst | rr_s[2] | s_ctrl[0] | ~s_run[0] | (pcnt != 8'd0);
    reg  [16:0] bcnt = 17'd0;                       // BREAK: 4 ms
    reg  [25:0] scnt = 26'd0;                       // SHIFT, CTRL: about 1.6 s
    reg         sh_on = 1'b0, ct_on = 1'b0;
    reg  [7:0]  model = 8'd0;
    reg  [5:0]  links = 6'd0;
    reg         m5 = 1'b0;
    wire        kbrk, mrun;
    always @(posedge sys_clk) begin
        if (pcnt != 8'd0) pcnt <= pcnt - 8'd1;
        if (bcnt != 17'd0) bcnt <= bcnt - 17'd1;
        if (scnt != 26'd0 && mrun) scnt <= scnt - 26'd1;
        if (scnt == 26'd0) begin sh_on <= 1'b0; ct_on <= 1'b0; end
        if (cmd_ev) begin
            if (r_cmd[3]) pcnt <= 8'd255; else if (r_cmd[2:0] != 3'd0) bcnt <= 17'h1FFFF;
            sh_on <= r_cmd[1]; ct_on <= r_cmd[2];
            scnt <= 26'd50000000;
        end
        if (por) begin model <= s_model; links <= s_links[5:0]; m5 <= s_opts[6]; end
    end

    // ================================================================ input
    wire        hold = hr_s[2] | s_ctrl[1];
    wire [127:0] mat;
    wire [15:0] adc0, adc1, adc2, adc3;
    wire [1:0]  fire, user_cb;
    wire [7:0]  user, m_dx, m_dy, rk_wdata;
    wire [2:0]  m_btn;
    wire        m_tgl, rk_we, rk_room;
    bbc_input input_i (.clk(sys_clk), .hold(hold), .keys(keys), .restore(restore), .joy1(joy1), .joy2(joy2), .pad1(s_pad1), .pad2(s_pad2), .swap(s_inp[0]), .jk1(s_jk1), .jk2(s_jk2),
        .ana(s_inp[2:1]), .inj_shift(sh_on), .inj_ctrl(ct_on), .cpu_clk(cpu_clk), .rk_we(rk_we), .rk_wdata(rk_wdata), .rk_room(rk_room), .m_dx(m_dx), .m_dy(m_dy), .m_tgl(m_tgl),
        .m_btn(m_btn), .m_on(s_inp[3]), .mat(mat), .brk(kbrk), .adc0(adc0), .adc1(adc1), .adc2(adc2), .adc3(adc3), .fire(fire), .user(user), .user_cb(user_cb));

    // ================================================================ the application's window into the RAM: 0000-7FFF main, 8000-FFFF the second 32 KB
    (* ASYNC_REG = "TRUE" *) reg [2:0] dr_s = 3'd0;
    reg         w_req = 1'b0, w_we = 1'b0, w_rom = 1'b0, w_busy = 1'b0;
    reg  [15:0] w_a = 16'd0;
    reg  [7:0]  w_d = 8'd0;
    wire        w_done;
    wire [7:0]  w_q;
    always @(posedge sys_clk) begin
        dr_s <= {dr_s[1:0], dma_req_tgl};
        if (dr_s[2] ^ dr_s[1]) begin
            w_a <= dma_addr; w_we <= dma_we; w_d <= dma_wdata; w_rom <= dma_rom; w_busy <= 1'b1; w_req <= ~dma_rom;
        end else if (w_busy && (w_rom | w_done)) begin
            w_busy <= 1'b0; w_req <= 1'b0; dma_rdata <= w_rom ? 8'h00 : w_q; dma_done_tgl <= ~dma_done_tgl;
        end
    end

    // ================================================================ the machine
    reg         rtc_we = 1'b0;
    wire [7:0]  cm_addr, cm_wdata, cm_q, cm_cnt;
    wire        cm_tgl, px, hs, vs, half, caps, shl, led_hd, dl_we, mb_tgl, mb_we, mb_done_tgl, t_eot, t_motor, ddr_err, mhalted;
    wire        v_vis, v_rs, v_tt;
    (* ASYNC_REG = "TRUE" *) reg [2:0] cmt = 3'd0;
    always @(posedge sys_clk) begin cmt <= {cmt[1:0], cm_tgl}; rtc_we <= cmt[2] ^ cmt[1]; end
    wire [15:0] rgb0, rgb1, dbg_pc, dbg_ppc;
    wire signed [15:0] snd_l, snd_r;
    wire [8:0]  dl;
    wire [1:0]  mb_unit;
    wire [31:0] mb_lba;
    wire [3:0]  mb_tag, mb_done_tag;
    wire [21:0] t_pos;
    bbc_machine #(.SIMFAST(SIMFAST)) machine (
        .clk(sys_clk), .halt(hold), .halted(mhalted), .por(por), .brk(kbrk | bcnt != 17'd0),
        .model(model[1:0]), .fdc(model[3:2]), .speed(s_opts[1:0]), .swram(s_swram), .links(~{2'b00, links}), .nula(s_opts[5]), .m5_on(m5), .tube_on(model[4]), .tube_fast(s_opts[7]),
        .fd_fast(s_opts[2]), .tape_fast(s_opts[3]), .tape_snd(s_opts[4]), .scsi_on(s_inp[4]), .geom0({s_g0h[5:0], gm0[2]}), .geom1({s_g1h[5:0], gm1[2]}),
        .hd_present(s_hdp), .hd_size0(s_hs0), .hd_size1(s_hs1), .hd_drop({hdt2[2] ^ hdt2[1], hdt1[2] ^ hdt1[1], hdt0[2] ^ hdt0[1]}),
        .keys(mat), .adc0(adc0), .adc1(adc1), .adc2(adc2), .adc3(adc3), .fire(fire), .user_in(user), .user_cb(user_cb),
        .tape_play(s_tplay), .tape_seek(tsk_s[2] ^ tsk_s[1]), .tape_seek_pos(r_tseek), .tape_pos(t_pos), .tape_eot(t_eot), .tape_motor(t_motor),
        .rtc_we(rtc_we), .rtc_a(cm_addr[5:0]), .rtc_d(cm_wdata), .rtc_q(cm_q), .rtc_cnt(cm_cnt),
        .w_req(w_req), .w_we(w_we), .w_a(w_a), .w_d(w_d), .w_done(w_done), .w_q(w_q),
        .px(px), .rgb0(rgb0), .rgb1(rgb1), .hs(hs), .vs(vs), .half(half), .v_vis(v_vis), .v_rs(v_rs), .v_tt(v_tt), .snd_l(snd_l), .snd_r(snd_r),
        .led_caps(caps), .led_shift(shl), .led_disk(led_disk), .led_hd(led_hd), .dl_we(dl_we), .dl(dl),
        .mb_tgl(mb_tgl), .mb_we(mb_we), .mb_unit(mb_unit), .mb_lba(mb_lba), .mb_tag(mb_tag), .mb_done_tgl(mb_done_tgl), .mb_done_tag(mb_done_tag),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid), .ddr_err(ddr_err), .dbg_pc(dbg_pc), .dbg_ppc(dbg_ppc), .running(mrun)
    );
    assign running = mrun;

    // ---- the log of written floppy blocks: 512 entries, sys_clk -> cpu_clk, Gray pointers (a RAMB18)
    (* ram_style = "distributed" *) reg [8:0] lq [0:63];
    reg  [6:0]  lw = 7'd0, lwg = 7'd0, lr = 7'd0, lrg = 7'd0;
    (* ASYNC_REG = "TRUE" *) reg [6:0] lr1 = 7'd0, lr2 = 7'd0, lw1 = 7'd0, lw2 = 7'd0;
    wire [6:0]  lrb = {lr2[6], ^lr2[6:5], ^lr2[6:4], ^lr2[6:3], ^lr2[6:2], ^lr2[6:1], ^lr2[6:0]};
    wire [6:0]  lf = lw - lrb, lw_n = lw + 7'd1, lr_n = lr + 7'd1;
    reg         lov = 1'b0, l_any = 1'b0;
    reg  [8:0]  l_last = 9'd0;
    wire        dl_pop;
    always @(posedge sys_clk) begin
        lr1 <= lrg; lr2 <= lr1;
        if (lf == 7'd0) l_any <= 1'b0;                                          // the same block again counts once while its entry waits
        if (dl_we && !(l_any && l_last == dl)) begin
            if (lf[6]) lov <= ~lov;
            else begin lq[lw[5:0]] <= dl; lw <= lw_n; lwg <= lw_n ^ (lw_n >> 1); l_last <= dl; l_any <= 1'b1; end
        end
    end
    wire        dl_empty = (lrg == lw2);
    reg  [8:0]  dl_head = 9'd0;
    always @(posedge cpu_clk) begin
        lw1 <= lwg; lw2 <= lw1; dl_head <= lq[lr[5:0]];
        if (dl_pop && !dl_empty) begin lr <= lr_n; lrg <= lr_n ^ (lr_n >> 1); end
    end

    // ================================================================ picture
    // The first pixel after the horizontal sync: MODE 0-6 (sync 98-106 of 128 characters) end 176 pixels before the display, whose 640 pixels stand in the middle of
    // 720; the first line after the vertical sync: 38 lines before the display in MODE 0-6 (274 of 312).
    reg  [9:0]  x0 = 10'd144, y0 = 10'd25;
    always @(posedge sys_clk) begin
        x0 <= 10'd144 - {{2{s_posx[7]}}, s_posx};
        y0 <= 10'd25 - {{2{s_posy[7]}}, s_posy};
    end
    wire        pw_quiet, frame_tgl, line_end;
    wire [8:0]  line_row;
    wire [7:0]  fb_latest, fb_seq;
    wire [15:0] fb_over;
    bbc_pixw pixw (.sys_clk(sys_clk), .sys_rst(sys_rst), .dotst(px), .x0(x0), .y0(y0), .lower(half), .rgb0(rgb0), .rgb1(rgb1), .hblank(hs), .vblank(vs), .line_end(line_end), .line_row(line_row), .quiet(pw_quiet), .frame_tgl(frame_tgl),
        .latest(fb_latest), .seq(fb_seq), .overruns(fb_over), .fb_base(r_fbbase), .fb_stride(r_fbstride), .ui_clk(ui_clk), .ui_rst(ui_rst), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en),
        .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren));

    // ---- the raster the host's scaler and the A/V port lock to: 4 clocks a dot, colour 0; 504 x 312 (50.14 Hz) or 501 x 263 (59.82 Hz)
    reg  [1:0]  dph = 2'd0;
    reg  [9:0]  dx = 10'd0;
    reg  [8:0]  dy = 9'd0;
    reg         r60 = 1'b0;
    wire        dlast = (dx >= (r60 ? 10'd500 : 10'd503)), llast = (dy >= (r60 ? 9'd262 : 9'd311));
    always @(posedge sys_clk) begin
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            dx <= dlast ? 10'd0 : dx + 10'd1;
            if (dlast) begin
                dy <= llast ? 9'd0 : dy + 9'd1;
                if (llast) r60 <= s_r60;                                        // a new system starts with a new frame
            end
        end
    end
    assign pix_color = 4'd0;
    assign pix_x = dx;
    assign pix_y = dy;
    assign av_v60 = r60;
    bbc_avmap avmap (.clk(sys_clk), .le(line_end), .row(line_row), .vis(v_vis), .rs(v_rs), .tt(v_tt), .on(r60 | s_fit), .map(av_map));

    // ================================================================ sound
    bbc_audio audio (.clk(sys_clk), .a_l(snd_l), .a_r(snd_r), .mute(hold | por), .mclk(mclk), .audio_l(audio_l), .audio_r(audio_r));

    // ================================================================ status
    assign halted = hold & mhalted & pw_quiet & ~w_busy;
    reg  [31:0] frames = 32'd0;
    reg         vs_d = 1'b0, hs_d = 1'b0;
    reg  [9:0]  lc = 10'd0, lines = 10'd0;
    always @(posedge sys_clk) begin
        vs_d <= vs; hs_d <= hs;
        if (vs & ~vs_d) begin frames <= frames + 32'd1; lines <= lc; lc <= 10'd0; end
        else if (hs & ~hs_d) lc <= lc + 10'd1;
    end
    wire [7:0]  status = {1'b0, ddr_err, led_hd, led_disk, shl, caps, hold, ~mrun};
    wire [127:0] dbg = {32'd0, 22'd0, lines, 16'd0, dbg_ppc, 16'd0, dbg_pc};
    bbc_regs regs (
        .clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(cw_ack), .irq(cw_irq), .build(build), .ddr_cal(ddr_cal),
        .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata), .ev_vsync(px_ev_vsync), .ev_flip(px_ev_flip),
        .ctrl(r_ctrl), .run(r_run), .vmode(r_vmode), .model(r_model), .opts(r_opts), .links(r_links), .inp(r_inp), .posx(r_posx), .posy(r_posy), .swram(r_swram), .jk1(r_jk1), .jk2(r_jk2),
        .cmd(r_cmd), .cmd_tgl(r_cmd_tgl), .t_play(r_tplay), .t_seek(r_tseek), .t_seek_tgl(r_tseek_tgl), .pad1(r_pad1), .pad2(r_pad2),
        .status(status), .info(frames), .dbg(dbg), .t_stat({t_motor, t_eot, t_pos}), .cm_rdata(cm_q), .cm_cnt(cm_cnt), .fb_latest(fb_latest), .fb_seq(fb_seq), .fb_over(fb_over),
        .fb_base(r_fbbase), .fb_stride(r_fbstride), .rk_we(rk_we), .rk_wdata(rk_wdata), .rk_room(rk_room), .m_dx(m_dx), .m_dy(m_dy), .m_tgl(m_tgl), .m_btn(m_btn),
        .cm_addr(cm_addr), .cm_wdata(cm_wdata), .cm_tgl(cm_tgl), .geom0(r_geom0), .geom1(r_geom1), .hd_present(r_hdp), .hd_tgl(r_hdt), .hd_size0(r_hs0), .hd_size1(r_hs1),
        .mb_tgl(mb_tgl), .mb_we(mb_we), .mb_unit(mb_unit), .mb_lba(mb_lba), .mb_tag(mb_tag), .mb_done_tgl(mb_done_tgl), .mb_done_tag(mb_done_tag),
        .dl_empty(dl_empty), .dl_head(dl_head), .dl_ovf(lov), .dl_pop(dl_pop)
    );
    // ---- JTAG words: 0 "BBCM", 1 status, 2 frames, 3 the processor's PC, 4 the second processor's, 5 lines a frame
    always @* case (dbg_addr[3:0])
        4'h0: j_rdata = 32'h4D434242;
        4'h1: j_rdata = {24'd0, status};
        4'h2: j_rdata = frames;
        4'h3: j_rdata = {16'd0, dbg_pc};
        4'h4: j_rdata = {16'd0, dbg_ppc};
        4'h5: j_rdata = {22'd0, lines};
        default: j_rdata = 32'd0;
    endcase
endmodule
