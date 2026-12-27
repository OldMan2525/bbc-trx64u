// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the memories. Written for this project.
//   main RAM 32 KB and the second 32 KB (the Master's LYNNE, ANDY and HAZEL; the B+'s shadow and private RAM) in block RAM: port A the processor, port B the
//     CRTC's fetches and, one clock at a time, the application's window
//   the OS ROM 16 KB in block RAM, copied from the DDR2 while the machine is held in reset
//   sixteen paged banks of 16 KB in the DDR2 behind a 16 KB cache (direct mapped, 16 byte lines, the bank is the tag). A write to a RAM bank goes to the DDR2
//     and, when the line is there, to the cache. A miss asks the caller to hold the machine's clock (stall); the lost time is made up by the caller.
// No ROM image is in the bitstream.
`timescale 1ns / 1ps
module bbc_mem #(
    parameter [23:0] ROM_LINE = 24'h100000      // DDR2 0x01000000: banks 0-15, then the OS at + 0x40000
) (
    input  wire         clk,
    input  wire         boot,                   // the machine is in reset: copy the OS, drop the cache (a rising edge starts it)
    output wire         ready,                  // done
    // the processor's cycle: the address stands from the clock after ce until the next ce
    input  wire         ce,                     // the cycle ends in this clock
    input  wire [14:0]  a_ram,                  // address in either 32 KB
    input  wire [13:0]  a_rom,
    input  wire [3:0]   bank,
    input  wire         s_main, s_shad, s_os, s_sw,
    input  wire         we,
    input  wire         sw_ram,                 // the selected bank takes writes
    input  wire [7:0]   d,
    output wire [7:0]   q_main, q_shad, q_os, q_sw,
    output wire         stall,
    // video
    input  wire [14:0]  v_a,
    input  wire         v_shad,
    output reg  [7:0]   v_q = 8'd0,
    // window
    input  wire         w_req,                  // one clock
    input  wire         w_we,
    input  wire [15:0]  w_a,
    input  wire [7:0]   w_d,
    output reg          w_done = 1'b0,
    output reg  [7:0]   w_q = 8'd0,
    // DDR2 client
    output reg          m_req = 1'b0,
    output reg          m_we = 1'b0,
    output reg  [23:0]  m_line = 24'd0,
    output reg  [15:0]  m_mask = 16'd0,
    output reg  [127:0] m_wdata = 128'd0,
    input  wire         m_ack,
    input  wire [127:0] m_rdata
);
    // ------------------------------------------------------------ the two RAMs
    (* ram_style = "block" *) reg [7:0] ram0 [0:32767];
    (* ram_style = "block" *) reg [7:0] ram1 [0:32767];
    reg [7:0]  a0 = 8'd0, a1 = 8'd0, b0 = 8'd0, b1 = 8'd0;
    reg        wp = 1'b0, wp_we = 1'b0, wq = 1'b0, wq_s = 1'b0, wq_we = 1'b0, vs_q = 1'b0;
    reg [15:0] wp_a = 16'd0;
    reg [7:0]  wp_d = 8'd0;
    wire [14:0] b_a = wp ? wp_a[14:0] : v_a;
    always @(posedge clk) begin if (ce & we & s_main) ram0[a_ram] <= d; a0 <= ram0[a_ram]; end
    always @(posedge clk) begin if (wp & wp_we & ~wp_a[15]) ram0[b_a] <= wp_d; b0 <= ram0[b_a]; end
    always @(posedge clk) begin if (ce & we & s_shad) ram1[a_ram] <= d; a1 <= ram1[a_ram]; end
    always @(posedge clk) begin if (wp & wp_we & wp_a[15]) ram1[b_a] <= wp_d; b1 <= ram1[b_a]; end
    assign q_main = a0;
    assign q_shad = a1;
    always @(posedge clk) begin
        wp <= w_req;
        if (w_req) begin wp_a <= w_a; wp_we <= w_we; wp_d <= w_d; end
        wq <= wp; wq_s <= wp_a[15]; wq_we <= wp_we; vs_q <= v_shad;
        if (!wq) v_q <= vs_q ? b1 : b0;         // the window's clock leaves the last byte standing
        w_done <= wq;
        if (wq) w_q <= wq_we ? 8'd0 : wq_s ? b1 : b0;
    end

    // ------------------------------------------------------------ OS ROM and the paged banks' cache: four byte lanes each
    reg  [127:0] fl = 128'd0;                   // the line being put away
    reg  [1:0]   fw = 2'd0;
    reg          f_os = 1'b0, f_sw = 1'b0;      // write strobes, 32 bits a clock
    reg  [9:0]   fi = 10'd0;
    wire [31:0]  f_d = fl[31:0];
    wire [11:0]  f_a = {fi, fw};
    reg  [1:0]   al = 2'd0;
    reg  [31:0]  os_q = 32'd0, sw_q = 32'd0;
    wire         hit;
    wire         cw = ce & we & s_sw & sw_ram & hit;
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : lane
        (* ram_style = "block" *) reg [7:0] os [0:4095];
        (* ram_style = "block" *) reg [7:0] sw [0:4095];
        wire        swe = f_sw | (cw & (a_rom[1:0] == g));
        wire [11:0] swa = f_sw ? f_a : a_rom[13:2];
        always @(posedge clk) begin if (f_os) os[f_a] <= f_d[8*g +: 8]; os_q[8*g +: 8] <= os[a_rom[13:2]]; end
        always @(posedge clk) begin if (swe) sw[swa] <= f_sw ? f_d[8*g +: 8] : d; end
        always @(posedge clk) sw_q[8*g +: 8] <= sw[a_rom[13:2]];
    end endgenerate
    assign q_os = os_q[8*al +: 8];
    assign q_sw = sw_q[8*al +: 8];

    // ---- tags: {valid, bank}
    (* ram_style = "block" *) reg [4:0] tag [0:1023];
    integer t;
    initial for (t = 0; t < 1024; t = t + 1) tag[t] = 5'd0;
    reg  [4:0] tq = 5'd0;
    reg        t_we = 1'b0;
    reg  [9:0] t_a = 10'd0;
    reg  [4:0] t_d = 5'd0;
    always @(posedge clk) begin if (t_we) tag[t_a] <= t_d; tq <= tag[a_rom[13:4]]; end
    reg        fresh = 1'b0;                    // the RAMs have read this cycle's address (nothing written since)
    assign hit = fresh & tq[4] & (tq[3:0] == bank);

    localparam [2:0] I = 3'd0, RD = 3'd1, PUT = 3'd2, WAITR = 3'd3, BT = 3'd4, BP = 3'd5, CL = 3'd6;
    reg [2:0]  s = I;
    reg [10:0] n = 11'd0;
    reg        boot_d = 1'b1, up = 1'b0, bp = 1'b0;
    reg        wpend = 1'b0;                    // a write to the DDR2 is on its way
    assign ready = up;
    // a cycle on a paged bank may end when its line is there (reads) or the last write has left (writes to RAM banks)
    assign stall = s_sw & (we ? (sw_ram & (wpend | ~fresh)) : ~hit);

    always @(posedge clk) begin
        al <= a_rom[1:0];
        t_we <= 1'b0; f_sw <= 1'b0; f_os <= 1'b0;
        fresh <= ~ce & ~t_we & ~f_sw & (s == I);
        boot_d <= boot;
        if (boot) up <= 1'b0;
        if (~boot & boot_d) bp <= 1'b1;         // at the END of the reset: the application puts the ROMs into the DDR2 while it holds the machine
        if (f_sw | f_os) begin fl <= {32'd0, fl[127:32]}; fw <= fw + 2'd1; end
        if (m_ack) begin m_req <= 1'b0; wpend <= 1'b0; end
        if (ce & we & s_sw & sw_ram) begin
            m_req <= 1'b1; m_we <= 1'b1; m_line <= ROM_LINE + {10'd0, bank, a_rom[13:4]}; m_mask <= 16'd1 << a_rom[3:0]; m_wdata <= {16{d}}; wpend <= 1'b1;
        end
        case (s)
            I: begin
                if (bp) begin s <= CL; n <= 11'd0; bp <= 1'b0; end
                else if (!boot && s_sw && !we && fresh && !hit && !wpend && !m_req) begin
                    m_req <= 1'b1; m_we <= 1'b0; m_line <= ROM_LINE + {10'd0, bank, a_rom[13:4]}; fi <= a_rom[13:4]; s <= RD;
                end
            end
            RD: if (m_ack) begin fl <= m_rdata; s <= WAITR; end
            WAITR: begin fw <= 2'd0; f_sw <= 1'b1; n <= 11'd0; s <= PUT; end
            PUT: begin
                n <= n + 11'd1;
                if (n < 11'd3) f_sw <= 1'b1;
                else begin t_we <= 1'b1; t_a <= fi; t_d <= {1'b1, m_line[13:10]}; s <= I; end
            end
            CL: if (!m_req) begin               // no line of an earlier run is good
                t_we <= 1'b1; t_a <= n[9:0]; t_d <= 5'd0; n <= n + 11'd1;
                if (n == 11'd1023) begin s <= BT; n <= 11'd0; end
            end
            BT: if (n[10]) begin up <= ~boot & ~bp & ~boot_d; s <= I; end      // a reset that came meanwhile copies again
                else if (m_ack) begin fl <= m_rdata; fi <= n[9:0]; fw <= 2'd0; n <= n + 11'd1; s <= BP; end
                else if (!m_req) begin m_req <= 1'b1; m_we <= 1'b0; m_line <= ROM_LINE + 24'h4000 + {13'd0, n}; end
            default: begin                      // BP: four words into the OS ROM
                f_os <= 1'b1;
                if (f_os && fw == 2'd3) begin f_os <= 1'b0; s <= BT; end
            end
        endcase
    end
endmodule
