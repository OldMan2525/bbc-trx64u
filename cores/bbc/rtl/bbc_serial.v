// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the 6850 ACIA with the serial ULA (&FE08-&FE17) and the cassette. Written for this project after the BBC Micro Advanced User Guide; how the
// carrier shows on DCD (one short pulse 0.17 s into a tone) follows jsbeeb's src/acia.js (GPL-3.0), measured on a Model B.
//
// The tape is a list of 16 bit words the application makes from a .uef file and puts into the DDR2 (app/lib/bbc_uef.cc):
//   0nbb   the byte bb, n bits long on the tape (start, data, parity and stop bits)
//   1nnn   nnn + 1 units of 8 bit times of high tone (the carrier)
//   2nnn   nnn + 1 units of 8 bit times of silence
//   Fxxx   the end of the tape
// A bit time is 1/1200 s of the machine's time. fast = six times that (the OS copies a byte and its CRC outside the interrupt,
// so a faster tape loses bytes), and a byte waits for the program to take the one before.
// RS423: nothing is plugged in; CTS is high, so the OS throws away what is sent.
`timescale 1ns / 1ps
module bbc_serial (
    input  wire        clk,
    input  wire        reset,
    input  wire        ce1,             // 1 MHz
    input  wire        cs_acia,         // an access, with ce1
    input  wire        cs_ula,
    input  wire        we,
    input  wire        a0,
    input  wire [7:0]  din,
    output reg  [7:0]  dout,
    output wire        irq,
    output wire        motor,
    output wire        tone,            // the sound of the tape
    // the tape
    input  wire        play,
    input  wire        fast,
    input  wire        seek,            // one clock: go to seek_pos
    input  wire [21:0] seek_pos,        // word position
    output reg  [21:0] pos = 22'd0,
    output reg         eot = 1'b0,
    output reg         t_req = 1'b0,    // a line of eight words
    output wire [18:0] t_line,
    input  wire        t_ack,
    input  wire [127:0] t_data
);
    reg [7:0] cr = 8'd0, dr = 8'd0, su = 8'd0;
    reg       rdrf = 0, tdre = 1, ovr = 0, dcd = 0, dcdh = 0, dirq = 0;
    wire      rs = su[6];
    assign motor = su[7];
    wire      cts = rs;
    wire      tx_irq = (cr[6:5] == 2'b01) & tdre & ~cts;
    wire      rx_irq = cr[7] & (rdrf | ovr | dirq);
    assign irq = tx_irq | rx_irq;
    always @* begin
        if (a0) dout = dr;
        else dout = {irq, 1'b0, ovr, 1'b0, cts, dcd | dcdh, tdre & ~cts, rdrf};
    end
    // ---- the length of a character: 10 or 11 bits at the rate of the serial ULA (transmit)
    wire [3:0] nbits = (cr[4:2] == 3'b010 || cr[4:2] == 3'b011 || cr[4:2] == 3'b101) ? 4'd10 : 4'd11;
    reg [13:0] bdiv;
    always @* case (su[2:0])                                                // us a bit
        3'd0: bdiv = 14'd52;
        3'd1: bdiv = 14'd833;
        3'd2: bdiv = 14'd208;
        3'd3: bdiv = 14'd6667;
        3'd4: bdiv = 14'd104;
        3'd5: bdiv = 14'd3333;
        3'd6: bdiv = 14'd417;
        default: bdiv = 14'd13333;
    endcase
    reg [13:0] tb = 14'd0;
    reg [3:0]  tn = 4'd0;

    // ---- the tape
    reg [127:0] buff = 128'd0;
    reg         have = 1'b0;
    wire [15:0] w = buff[16*pos[2:0] +: 16];
    assign t_line = pos[21:3];
    reg [9:0]  tk = 10'd0;                                                  // 1 us of a bit: 833 + 1/3
    reg [1:0]  third = 2'd0;
    reg [14:0] bits = 15'd0;                                                // bit times left of this word
    reg        run = 1'b0;                                                  // a word is being played
    reg [2:0]  kind = 3'd0;
    reg [7:0]  tc = 8'd0;                                                   // bit times of carrier so far
    reg [11:0] sh = 12'hFFF;
    reg [9:0]  hz = 10'd0;
    wire       go = play & motor & ~rs;
    wire       bit_end = (tk == 10'd832 + {9'd0, third == 2'd2});
    reg        rx;
    assign tone = go & run & (kind != 3'd2) & ((kind == 3'd1 || sh[0]) ? hz[7] ^ hz[8] : hz[8]);
    reg [8:0]  gap = 9'd0;

    always @(posedge clk) begin
        rx = 1'b0;
        if (t_ack) begin buff <= t_data; have <= 1'b1; t_req <= 1'b0; end
        else if (!have && !t_req && !eot && go) t_req <= 1'b1;
        if (ce1) begin
            // ---- transmit: only the time counts
            if (!tdre) begin
                if (tb == 14'd0) begin
                    tb <= bdiv - 14'd1;
                    if (tn == 4'd0) tdre <= 1'b1; else tn <= tn - 4'd1;
                end else tb <= tb - 14'd1;
            end
            // ---- the tape moves
            if (dcd) begin if (gap == 9'd210) begin dcd <= 1'b0; end gap <= gap + 9'd1; end
            if (!go) begin tc <= 8'd0; run <= 1'b0; tk <= 10'd0; dcd <= 1'b0; end
            else if (!run) begin
                if (have && !t_req) begin
                    tk <= 10'd0; run <= 1'b1; hz <= 10'd0;
                    if (w[15:12] == 4'd0) begin
                        kind <= 3'd0; bits <= {11'd0, w[11:8]}; sh <= {3'b111, w[7:0], 1'b0}; tc <= 8'd0; dcd <= 1'b0;
                        if (fast && rdrf) run <= 1'b0;                      // the program has not taken the last byte yet
                    end else if (w[15:12] == 4'd1 || w[15:12] == 4'd2) begin
                        kind <= {1'b0, w[13:12]}; bits <= {w[11:0] + 12'd1, 3'b000};
                        if (w[13]) tc <= 8'd0;
                    end else begin eot <= 1'b1; run <= 1'b0; end
                end
            end else begin
                hz <= (hz == 10'd832) ? 10'd0 : hz + 10'd1;
                if (bit_end || (fast && tk == 10'd138)) begin
                    tk <= 10'd0; third <= (third == 2'd2) ? 2'd0 : third + 2'd1;
                    bits <= bits - 15'd1; sh <= {1'b1, sh[11:1]};
                    if (kind == 3'd1 && tc != 8'hFF) begin
                        tc <= tc + 8'd1;
                        if (tc == 8'd208) begin dcd <= 1'b1; dcdh <= 1'b1; dirq <= 1'b1; gap <= 9'd0; end
                    end
                    if (bits <= 15'd1) begin
                        run <= 1'b0; pos <= pos + 22'd1;
                        if (pos[2:0] == 3'd7) have <= 1'b0;
                        rx = (kind == 3'd0);
                    end
                end else tk <= tk + 10'd1;
            end
            if (rx) begin
                if (rdrf) ovr <= 1'b1;
                else begin dr <= w[7:0] & {cr[4], 7'h7F}; rdrf <= 1'b1; end
            end
            // ---- the processor
            if (cs_acia) begin
                if (!we && a0) begin rdrf <= 1'b0; ovr <= 1'b0; dcdh <= 1'b0; dirq <= 1'b0; end
                if (we && a0) begin tdre <= 1'b0; tb <= bdiv - 14'd1; tn <= nbits - 4'd1; end
                if (we && !a0) begin
                    if (din[1:0] == 2'b11) begin rdrf <= 1'b0; ovr <= 1'b0; tdre <= 1'b1; dcdh <= 1'b0; dirq <= 1'b0; end
                    else cr <= din;
                end
            end
            if (cs_ula) su <= we ? din : 8'hFE;                             // a read writes what floats on the bus
        end
        if (seek) begin pos <= seek_pos; have <= 1'b0; eot <= 1'b0; run <= 1'b0; tc <= 8'd0; end
        if (reset) begin cr <= 8'd0; su <= 8'd0; rdrf <= 1'b0; tdre <= 1'b1; ovr <= 1'b0; dcd <= 1'b0; dcdh <= 1'b0; dirq <= 1'b0; run <= 1'b0; end
    end
endmodule
