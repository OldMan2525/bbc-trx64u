// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the 6522 VIA. Written for this project; the timer corner cases (a flag set in the clock of an access that would clear it, the reload in the
// clock after the underflow, T2's extra clocks around a change of mode) follow jsbeeb's src/via.js (Matt Godbolt, GPL-3.0), which is tested against real machines.
//
// ce1 ends a 1 MHz cycle (the falling edge of phi 2), ce1m is its middle. An access is one ce1 with cs = 1 (the caller stretches the processor's cycle to it).
// dout is combinational. The timers' interrupts reach irq in the middle of the cycle in which the counter reads FFFF, as on the chip.
`timescale 1ns / 1ps
module bbc_via (
    input  wire       clk,
    input  wire       reset,
    input  wire       ce1,
    input  wire       ce1m,
    input  wire       cs,
    input  wire       we,
    input  wire [3:0] rs,
    input  wire [7:0] din,
    output reg  [7:0] dout,
    input  wire [7:0] pa_i,             // the levels at the pins (the caller mixes pa_o / pa_oe in)
    output wire [7:0] pa_o,
    output wire [7:0] pa_oe,
    input  wire       ca1,
    input  wire       ca2_i,
    output wire       ca2_o,
    output wire       ca2_oe,
    input  wire [7:0] pb_i,
    output wire [7:0] pb_o,
    output wire [7:0] pb_oe,
    input  wire       cb1_i,
    output reg        cb1_o = 1'b1,
    output wire       cb1_oe,
    input  wire       cb2_i,
    output wire       cb2_o,
    output wire       cb2_oe,
    output wire       irq               // active high
);
    reg [7:0]  ora = 0, orb = 0, ddra = 0, ddrb = 0, ira = 0, irb = 0, sr = 0, acr = 0, pcr = 0;
    reg [6:0]  ifr = 0, ier = 0;                                            // CA2 CA1 SR CB2 CB1 T2 T1
    reg [15:0] t1c = 16'hFFFF, t1l = 16'hFFFF, t2c = 16'hFFFF;
    reg [7:0]  t2ll = 8'hFF;
    reg        t1_run = 0, t1_rl = 0, t1_pb7 = 1, t2_run = 0, t2_rl = 0, t2_fz = 0;
    reg        t1_v = 0, t2_v = 0;
    reg        ca1_d = 1, ca2_d = 1, cb1_d = 1, cb2_d = 1, pb6_d = 1;
    reg        ca2_r = 1, cb2_r = 1, ca2_p = 0, cb2_p = 0;
    // shift register
    reg [3:0]  sh_n = 0;
    reg        sh_on = 0, sh_cb2 = 1;
    wire [2:0] sm = acr[4:2];
    wire       t2sh = (sm == 3'd1) | (sm == 3'd4) | (sm == 3'd5);           // T2 clocks the shifter
    wire       t2pc = acr[5] & ~t2sh;                                       // T2 counts pulses on PB6
    assign cb1_oe = (sm != 3'd0) & (sm[1:0] != 2'd3);
    assign cb2_oe = sm[2] | pcr[7];
    assign cb2_o = sm[2] ? sh_cb2 : cb2_r;
    assign ca2_oe = pcr[3];
    assign ca2_o = ca2_r;
    assign pa_o = ora; assign pa_oe = ddra;
    assign pb_o = {acr[7] ? t1_pb7 : orb[7], orb[6:0]};
    assign pb_oe = {ddrb[7] | acr[7], ddrb[6:0]};
    wire       cb2_pin = cb2_oe ? cb2_o : cb2_i;
    wire       cb1_pin = cb1_oe ? cb1_o : cb1_i;
    wire       ca2_pin = ca2_oe ? ca2_o : ca2_i;

    wire acc = ce1 & cs, wr = acc & we, rd = acc & ~we;
    wire t1_uf = (t1c == 16'd0) & ~t1_rl;                                   // the count goes to FFFF at this ce1
    wire t2_en = t2sh | ~t2pc | (pb6_d & ~pb_i[6]);
    wire t2_uf = t2sh ? (t2c == 16'd0) : (t2c == 16'd0) & t2_en;
    wire t2_lo = t2sh & (t2c[7:0] == 8'd0) & ~t2_rl;                        // T2 low underflows: half a shift clock
    wire sh_tick = sh_on & (t2sh ? t2_lo : (sm == 3'd2 || sm == 3'd6));
    wire ext_r = cb1_i & ~cb1_d, ext_f = ~cb1_i & cb1_d;
    reg  t1_just = 0, t2_just = 0;                                          // the running cycle is the one in which the flag came up
    reg  [6:0] set, clr;
    wire sr_acc = acc & (rs == 4'hA);

    always @* begin
        case (rs)
            4'h0: dout = {acr[7] ? t1_pb7 : (ddrb[7] ? orb[7] : (acr[1] ? irb[7] : pb_i[7])), (orb[6:0] & ddrb[6:0]) | ((acr[1] ? irb[6:0] : pb_i[6:0]) & ~ddrb[6:0])};
            4'h1, 4'hF: dout = acr[0] ? ira : pa_i;
            4'h2: dout = ddrb;
            4'h3: dout = ddra;
            4'h4: dout = t1c[7:0];
            4'h5: dout = t1c[15:8];
            4'h6: dout = t1l[7:0];
            4'h7: dout = t1l[15:8];
            4'h8: dout = t2c[7:0];
            4'h9: dout = t2c[15:8];
            4'hA: dout = sr;
            4'hB: dout = acr;
            4'hC: dout = pcr;
            4'hD: dout = {|(ifr & ier), ifr};
            default: dout = {1'b1, ier};
        endcase
    end
    assign irq = |(ifr & ier & {~{1'b1, 1'b1}, 5'h1F}) | (ifr[6] & ier[6] & t1_v) | (ifr[5] & ier[5] & t2_v);

    always @(posedge clk) begin
        set = 7'd0; clr = 7'd0;
        if (ce1m) begin t1_v <= ifr[6]; t2_v <= ifr[5]; end
        // ---- the control lines, at every clock
        ca1_d <= ca1; ca2_d <= ca2_pin; cb1_d <= cb1_pin; cb2_d <= cb2_pin;
        if (ca1 != ca1_d && ca1 == pcr[0]) begin
            set[1] = 1'b1;
            if (acr[0]) ira <= pa_i;
            if (pcr[3:1] == 3'b100) ca2_r <= 1'b1;
        end
        if (!pcr[3] && ca2_pin != ca2_d && ca2_pin == pcr[2]) set[0] = 1'b1;
        if (cb1_pin != cb1_d && cb1_pin == pcr[4]) begin
            set[4] = 1'b1;
            if (acr[1]) irb <= pb_i;
            if (pcr[7:5] == 3'b100) cb2_r <= 1'b1;
        end
        if (!pcr[7] && cb2_pin != cb2_d && cb2_pin == pcr[6]) set[3] = 1'b1;
        if (sm == 3'd0 && ext_r && !sr_acc) sr <= {sr[6:0], cb2_i};         // "disabled" it still shifts in with CB1, without an interrupt: MMFS reads the card so
        if (sm == 3'd3 && ext_r || sm == 3'd7 && ext_f) begin               // the shift clock comes from outside
            sr <= {sr[6:0], sm[2] ? sr[7] : cb2_i};
            if (sm[2]) sh_cb2 <= sr[7];
            sh_n <= sh_n + 4'd1;
            if (sh_n[2:0] == 3'd7) begin sh_n <= 4'd0; set[2] = 1'b1; end
        end

        if (ce1) begin
            pb6_d <= pb_i[6];
            t1_just <= 1'b0; t2_just <= 1'b0;
            if (ca2_p) begin ca2_p <= 1'b0; ca2_r <= 1'b1; end
            if (cb2_p) begin cb2_p <= 1'b0; cb2_r <= 1'b1; end
            // ---- timer 1
            t1_rl <= 1'b0;
            if (t1_rl) t1c <= t1l;
            else t1c <= t1c - 16'd1;
            if (t1_uf) begin
                t1_rl <= 1'b1;
                if (t1_run) begin set[6] = 1'b1; t1_just <= 1'b1; t1_pb7 <= ~t1_pb7; if (!acr[6]) t1_run <= 1'b0; end
            end
            // ---- timer 2
            t2_rl <= 1'b0;
            if (t2sh) begin
                t2_rl <= t2_lo;
                if (t2_rl) t2c[7:0] <= t2ll;
                else t2c <= t2c - 16'd1;
            end else if (t2_en | t2_fz) t2c <= t2c - 16'd1;
            t2_fz <= 1'b0;
            if (t2_uf && t2_run) begin set[5] = 1'b1; t2_just <= 1'b1; t2_run <= 1'b0; end
            // ---- shift register on the internal clocks
            if (sh_tick) begin
                cb1_o <= ~cb1_o;
                if (cb1_o) begin                                            // falling: out
                    if (sm[2]) begin sr <= {sr[6:0], sr[7]}; sh_cb2 <= sr[7]; end
                end else begin                                              // rising: in, and the eighth one ends it
                    if (!sm[2]) sr <= {sr[6:0], cb2_i};
                    if (sm != 3'd4) begin
                        sh_n <= sh_n + 4'd1;
                        if (sh_n[2:0] == 3'd7) begin sh_n <= 4'd0; sh_on <= 1'b0; set[2] = 1'b1; end
                    end
                end
            end
            // ---- the processor
            if (acc) case (rs)
                4'h0: begin clr[4] = 1'b1; if (pcr[7:5] != 3'b001 && pcr[7:5] != 3'b011) clr[3] = 1'b1; end
                4'h1: begin clr[1] = 1'b1; if (pcr[3:1] != 3'b001 && pcr[3:1] != 3'b011) clr[0] = 1'b1;
                    if (pcr[3:1] == 3'b100 || pcr[3:1] == 3'b101) begin ca2_r <= 1'b0; ca2_p <= pcr[1]; end end
                default: ;
            endcase
            if (rd && rs == 4'h4 && !t1_just) clr[6] = 1'b1;
            if (rd && rs == 4'h8 && !t2_just) clr[5] = 1'b1;
            if (sr_acc) begin
                clr[2] = 1'b1;
                if (sm != 3'd0 && (we || !sh_on)) begin sh_n <= 4'd0; if (sm[1:0] != 2'd3) begin sh_on <= 1'b1; if (!sh_on) cb1_o <= 1'b1; end end
            end
            if (wr) case (rs)
                4'h0: begin orb <= din; if (pcr[7:6] == 2'b10 && !pcr[5] || pcr[7:5] == 3'b101) begin cb2_r <= 1'b0; cb2_p <= pcr[5]; end end
                4'h1, 4'hF: ora <= din;
                4'h2: ddrb <= din;
                4'h3: ddra <= din;
                4'h4, 4'h6: t1l[7:0] <= din;
                4'h5: begin
                    t1l[15:8] <= din; t1c <= {din, t1l[7:0]}; t1_rl <= 1'b0; t1_run <= 1'b1; t1_pb7 <= 1'b0;
                    if (!t1_just) clr[6] = 1'b1;
                    set[6] = 1'b0; t1_just <= 1'b0;
                end
                4'h7: begin t1l[15:8] <= din; if (!t1_just) clr[6] = 1'b1; end
                4'h8: t2ll <= din;
                4'h9: begin
                    t2c <= {din, t2ll}; t2_rl <= 1'b0; t2_run <= 1'b1;
                    if (!t2_just) clr[5] = 1'b1;
                    set[5] = 1'b0; t2_just <= 1'b0;
                end
                4'hA: sr <= din;
                4'hB: begin
                    acr <= din;
                    if (t1_just && !din[6]) t1_run <= 1'b0;
                    if (acr[4:2] != din[4:2]) begin sh_on <= (din[4:2] == 3'd4); sh_n <= 4'd0; cb1_o <= 1'b1; end
                    if (!t2pc && din[5]) t2_fz <= 1'b1;                     // T2 counts once more before it waits for pulses
                end
                4'hC: begin
                    pcr <= din;
                    if (din[3:1] == 3'b110) ca2_r <= 1'b0; else if (din[3]) ca2_r <= 1'b1;
                    if (din[7:5] == 3'b110) cb2_r <= 1'b0; else if (din[7]) cb2_r <= 1'b1;
                end
                4'hD: clr = clr | (din[6:0] & ~{t1_just, t2_just, 5'd0});
                4'hE: ier <= din[7] ? (ier | din[6:0]) : (ier & ~din[6:0]);
                default: ;
            endcase
        end
        ifr <= (ifr & ~clr) | set;
        if (clr[6]) t1_v <= 1'b0;
        if (clr[5]) t2_v <= 1'b0;
        if (reset) begin
            ora <= 0; orb <= 0; ddra <= 0; ddrb <= 0; acr <= 0; pcr <= 0; ifr <= 0; ier <= 0; t1_run <= 0; t2_run <= 0; t1_pb7 <= 1; sh_on <= 0; sh_n <= 0; cb1_o <= 1;
            ca2_r <= 1; cb2_r <= 1; ca2_p <= 0; cb2_p <= 0; t1_v <= 0; t2_v <= 0; t2_fz <= 0;
        end
    end
endmodule
