// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the Tube with a 65C102 second processor: 64 KB of block RAM, 4 MHz or as fast as the RAM is (a cycle every second clock). Written for this
// project; the interrupt rules of register 3 follow jsbeeb's src/tube.js (GPL-3.0).
// The client ROM (the person's own file) lies in the DDR2; it is copied into the RAM's top 4 KB at each reset of the second processor, which is what the ROM's own
// code does on the real one.
`timescale 1ns / 1ps
module bbc_tube #(
    parameter [23:0] ROM_LINE = 24'h104400          // DDR2 0x01044000: 4 KB, F000-FFFF
) (
    input  wire         clk,
    input  wire         on,
    input  wire         reset,
    input  wire         ce_p,                       // the second processor's cycle ends (at least every second clock)
    // host
    input  wire         h_cs,                       // an access, one clock at its end
    input  wire         h_we,
    input  wire [2:0]   h_a,
    input  wire [7:0]   h_d,
    output reg  [7:0]   h_q,
    output wire         h_irq,
    // DDR2 client (reads)
    output reg          m_req = 1'b0,
    output wire [23:0]  m_line,
    input  wire         m_ack,
    input  wire [127:0] m_rdata,
    output wire [15:0]  pc
);
    // ------------------------------------------------------------ the processor and its RAM
    wire [15:0] a;
    wire [7:0]  d_o;
    wire        we;
    reg         pres = 1'b1;                        // the processor's reset
    reg  [7:0]  rq = 8'd0;
    (* ram_style = "block" *) reg [7:0] ram [0:65535];
    reg         ld = 1'b0;
    reg  [12:0] ln = 13'd0;                         // byte of the ROM being copied
    reg  [127:0] lb = 128'd0;
    reg         lv = 1'b0;
    wire        io = (a[15:3] == 13'b1111111011111);                        // FEF8-FEFF
    wire [15:0] ra = ld ? {4'hF, ln[11:0]} : a;
    wire        rw = ld ? lv : (ce_p & we & ~io);
    always @(posedge clk) begin if (rw) ram[ra] <= ld ? lb[7:0] : d_o; rq <= ram[ra]; end
    wire        p_nmi, p_irq;
    reg  [7:0]  p_q;
    bbc_cpu cpu (.clk(clk), .ce(ce_p & ~pres), .reset(pres), .c02(1'b1), .irq_n(~p_irq), .nmi_n(~p_nmi), .din(io ? p_q : rq), .addr(a), .dout(d_o), .we(we),
                 .sync(), .vpull(), .pc_o(pc), .load(1'b0), .load_r(56'd0), .regs());
    assign m_line = ROM_LINE + {16'd0, ln[11:4]};

    // ------------------------------------------------------------ the registers
    reg [5:0] ctl = 6'd0;                           // P V M J I Q
    reg [7:0] h1 = 0, h2 = 0, h4 = 0, p2 = 0, p4 = 0;
    reg       h1v = 0, h2v = 0, h4v = 0, p2v = 0, p4v = 0;
    reg [7:0] h3a = 0, h3b = 0, p3a = 0, p3b = 0;
    reg [1:0] h3n = 0, p3n = 2'd1;
    reg       h3v = 0, p3v = 1;
    reg [7:0] f [0:31];
    reg [4:0] fw = 0, fr = 0, fn = 0;
    reg [7:0] fq;
    reg       nmi = 0;
    wire hr = h_cs & ~h_we & on, hw = h_cs & h_we & on;
    wire pa = ce_p & ~pres & io;
    wire pr = pa & ~we, pw = pa & we;
    wire [2:0] pad = a[2:0];
    always @* begin
        fq = f[fr];
        case (h_a)
            3'd0: h_q = {fn != 5'd0, ~h1v, ctl};
            3'd1: h_q = fq;
            3'd2: h_q = {p2v, ~h2v, 6'h3F};
            3'd3: h_q = p2;
            3'd4: h_q = {p3v, ~h3v, 6'h3F};
            3'd5: h_q = p3a;
            3'd6: h_q = {p4v, ~h4v, 6'h3F};
            default: h_q = p4;
        endcase
        case (pad)
            3'd0: p_q = {h1v, fn != 5'd24, ctl};
            3'd1: p_q = h1;
            3'd2: p_q = {h2v, ~p2v, 6'h3F};
            3'd3: p_q = h2;
            3'd4: p_q = {h3v, ~p3v, 6'h3F};
            3'd5: p_q = h3a;
            3'd6: p_q = {h4v, ~p4v, 6'h3F};
            default: p_q = h4;
        endcase
        if (!on) h_q = 8'hFE;
    end
    assign h_irq = on & p4v & ctl[0];
    assign p_irq = (h1v & ctl[1]) | (h4v & ctl[2]);
    assign p_nmi = nmi & ctl[3];
    wire f_push = pw & (pad == 3'd1) & (fn != 5'd24), f_pop = hr & (h_a == 3'd1) & (fn != 5'd0);
    wire two = ctl[4];
    wire cw = hw & (h_a == 3'd0);
    wire clr = cw & h_d[6];
    wire [5:0] ctl_n = !cw ? ctl : h_d[7] ? (ctl | h_d[5:0]) : (ctl & ~h_d[5:0]);
    reg  [1:0] h3n_n, p3n_n;
    reg        nmi_c, set_n;
    always @(posedge clk) begin
        set_n = 1'b0;
        ctl <= ctl_n;
        // ---- register 1: a FIFO of 24 bytes to the host, one byte to the second processor
        if (f_push) begin f[fw] <= d_o; fw <= fw + 5'd1; end
        if (f_pop) fr <= fr + 5'd1;
        fn <= fn + {4'd0, f_push} - {4'd0, f_pop};
        if (hw && h_a == 3'd1 && !h1v) begin h1 <= h_d; h1v <= 1'b1; end
        else if (pr && pad == 3'd1) h1v <= 1'b0;
        // ---- 2 and 4: one byte each way
        if (hw && h_a == 3'd3 && !h2v) begin h2 <= h_d; h2v <= 1'b1; end else if (pr && pad == 3'd3) h2v <= 1'b0;
        if (pw && pad == 3'd3 && !p2v) begin p2 <= d_o; p2v <= 1'b1; end else if (hr && h_a == 3'd3) p2v <= 1'b0;
        if (hw && h_a == 3'd7 && !h4v) begin h4 <= h_d; h4v <= 1'b1; end else if (pr && pad == 3'd7) h4v <= 1'b0;
        if (pw && pad == 3'd7 && !p4v) begin p4 <= d_o; p4v <= 1'b1; end else if (hr && h_a == 3'd7) p4v <= 1'b0;
        // ---- 3: one or two bytes, with the second processor's NMI
        h3n_n = h3n; p3n_n = p3n;
        if (hw && h_a == 3'd5 && !h3v) begin
            if (two && h3n == 2'd1) h3b <= h_d; else h3a <= h_d;
            h3n_n = (two && h3n == 2'd1) ? 2'd2 : 2'd1;
            if (!two || h3n == 2'd1) begin h3v <= 1'b1; set_n = 1'b1; end
        end else if (pr && pad == 3'd5 && h3v) begin
            h3a <= h3b; h3n_n = h3n - 2'd1;
            if (h3n <= 2'd1) h3v <= 1'b0;
        end
        if (pw && pad == 3'd5 && !p3v) begin
            if (two && p3n == 2'd1) p3b <= d_o; else p3a <= d_o;
            p3n_n = (two && p3n == 2'd1) ? 2'd2 : 2'd1;
            if (!two || p3n == 2'd1) p3v <= 1'b1;
        end else if (hr && h_a == 3'd5 && p3v) begin
            p3a <= p3b; p3n_n = p3n - 2'd1;
            if (p3n <= 2'd1) begin p3v <= 1'b0; set_n = 1'b1; end
        end
        h3n <= h3n_n; p3n <= p3n_n;
        nmi_c = (h3n_n >= (ctl_n[4] ? 2'd2 : 2'd1)) | (p3n_n == 2'd0);
        if (set_n) nmi <= 1'b1;
        else if (cw) nmi <= ctl_n[3] & nmi_c & (nmi | ~(ctl[3]));
        else if (pa && pad == 3'd5 && !nmi_c) nmi <= 1'b0;
        if (clr || pres) begin
            h1v <= 0; h2v <= 0; h4v <= 0; p2v <= 0; p4v <= 0; h3v <= 0; h3n <= 0; p3v <= 1; p3n <= 2'd1; p3a <= 8'd0; fw <= 0; fr <= 0; fn <= 0; nmi <= 0;
        end
        // ---- the second processor's reset: with the machine's, or the host's P bit; the ROM first
        if (reset | ~on) begin ctl <= 6'd0; pres <= 1'b1; ld <= 1'b1; ln <= 13'd0; lv <= 1'b0; end
        else if (ctl[5]) begin pres <= 1'b1; ld <= 1'b1; ln <= 13'd0; lv <= 1'b0; end
        else if (ld) begin
            if (lv) begin
                ln <= ln + 13'd1; lb <= {8'd0, lb[127:8]};
                if (ln[3:0] == 4'd15) lv <= 1'b0;
            end else if (ln[12]) begin ld <= 1'b0; pres <= 1'b0; end
            else if (m_ack && m_req) begin lb <= m_rdata; lv <= 1'b1; end
            else if (!m_req) m_req <= 1'b1;
        end
        if (m_ack) m_req <= 1'b0;
    end
endmodule
