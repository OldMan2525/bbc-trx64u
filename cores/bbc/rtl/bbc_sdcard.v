// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: an SD card for MMFS, block for block a file of the stick (a BEEB.MMB as it is, or a card image). Written for this project.
// Two ways to it, as the ROMs of MMFS want: bit by bit on the user port (PB0 = MOSI, PB1 = CB1 = SCLK, CB2 = MISO), and byte by byte at &FE18 (Model B)
// or &FEDC (Master): a write shifts eight bits out and in, a read gives what came in. The card is an SDHC card (block addresses).
// hold: the application has not answered yet and the program polls: the machine's clock stands, so no time-out of MMFS runs down.
`timescale 1ns / 1ps
module bbc_sdcard (
    input  wire         clk,
    input  wire         reset,
    input  wire         present,
    input  wire         sclk,
    input  wire         mosi,
    output wire         miso,
    input  wire         mm_wr,                      // one clock: a byte through the memory mapped port
    input  wire [7:0]   mm_d,
    output reg  [7:0]   mm_q = 8'hFF,
    output wire         hold,
    output wire         active,
    output reg          get = 1'b0,
    output reg          put = 1'b0,
    output reg          claim = 1'b0,
    output reg  [31:0]  lba = 32'd0,
    input  wire         ack,
    output reg  [8:0]   b_a = 9'd0,
    output reg          b_we = 1'b0,
    output reg  [7:0]   b_d = 8'd0,
    input  wire [7:0]   b_q
);
    // ---- bytes: from the user port's bits or the memory mapped register
    reg        ck_d = 1'b0;
    reg [2:0]  bc = 3'd0;
    reg [7:0]  rx = 8'hFF, tx = 8'hFF;
    reg        ev = 1'b0;
    reg [7:0]  in = 8'hFF, nx = 8'hFF;              // the byte that came in, the byte that goes out next
    assign miso = present ? tx[7] : 1'b1;
    localparam [3:0] IDLE = 4'd0, ARG = 4'd1, R1 = 4'd2, EX = 4'd3, RW = 4'd4, RD = 4'd5, C1 = 4'd6, C2 = 4'd7, WT = 4'd8, WD = 4'd9, W1 = 4'd10, W2 = 4'd11, WB = 4'd12, RG = 4'd13;
    reg [3:0]  s = IDLE;
    reg [5:0]  cmd = 6'd0;
    reg [31:0] arg = 32'd0, ex = 32'd0;
    reg [2:0]  n = 3'd0, exn = 3'd0;
    reg        app = 1'b0, idl = 1'b1, rdy = 1'b0;
    reg [7:0]  r1 = 8'd0;
    reg [3:0]  poll = 4'd0;
    reg [27:0] lim = 28'd0;
    wire       waiting = (s == RW | s == WB) & ~rdy;
    assign hold = waiting & poll[3] & ~(&lim) & present;
    assign active = (s != IDLE);
    always @(posedge clk) begin
        ck_d <= sclk; ev <= 1'b0; get <= 1'b0; put <= 1'b0; claim <= 1'b0; b_we <= 1'b0;
        lim <= waiting ? lim + {27'd0, ~(&lim)} : 28'd0;
        if (ack) rdy <= 1'b1;
        if (mm_wr) begin in <= mm_d; mm_q <= present ? tx : 8'hFF; ev <= 1'b1; bc <= 3'd0; end
        else begin
            if (sclk & ~ck_d) begin
                rx <= {rx[6:0], mosi}; bc <= bc + 3'd1;
                if (bc == 3'd7) begin in <= {rx[6:0], mosi}; ev <= 1'b1; end
            end
            if (~sclk & ck_d && bc != 3'd0) tx <= {tx[6:0], 1'b1};
        end
        if (ev) begin
            tx <= 8'hFF;
            case (s)
                IDLE: if (in[7:6] == 2'b01) begin cmd <= in[5:0]; n <= 3'd0; s <= ARG; end
                ARG: begin
                    n <= n + 3'd1;
                    if (n < 3'd4) arg <= {arg[23:0], in};
                    else begin
                        s <= R1; app <= 1'b0; exn <= 3'd0; r1 <= {7'd0, idl};
                        case (cmd)
                            6'd0: begin idl <= 1'b1; r1 <= 8'h01; end
                            6'd1: begin idl <= 1'b0; r1 <= 8'h00; end
                            6'd41: if (app) begin idl <= 1'b0; r1 <= 8'h00; end else r1 <= 8'h04;
                            6'd55: app <= 1'b1;
                            6'd8: begin ex <= {20'd0, arg[11:0]}; exn <= 3'd4; end
                            6'd13: begin ex <= 32'd0; exn <= 3'd1; end
                            6'd58: begin ex <= 32'hC0FF8000; exn <= 3'd4; end
                            6'd9, 6'd10, 6'd12, 6'd16, 6'd17, 6'd24, 6'd59: ;
                            default: r1 <= {7'b0000010, idl};
                        endcase
                    end
                end
                R1: begin tx <= r1; s <= EX; end
                EX: if (exn != 3'd0) begin tx <= ex[31:24]; ex <= {ex[23:0], 8'h00}; exn <= exn - 3'd1; end
                    else begin
                        s <= IDLE; poll <= 4'd0; rdy <= 1'b0;
                        if (r1[2]) ;
                        else if (cmd == 6'd17) begin s <= RW; lba <= arg; get <= 1'b1; b_a <= 9'd0; end
                        else if (cmd == 6'd24) begin s <= WT; lba <= arg; end
                        else if (cmd == 6'd9 || cmd == 6'd10) begin s <= RG; tx <= 8'hFE; b_a <= 9'd0; end
                    end
                RW: if (rdy) begin tx <= 8'hFE; s <= RD; b_a <= 9'd0; end else if (!poll[3]) poll <= poll + 4'd1;
                RD: begin tx <= b_q; b_a <= b_a + 9'd1; if (b_a == 9'd511) s <= C1; end
                RG: begin tx <= (b_a == 9'd0) ? 8'h40 : (b_a == 9'd8) ? 8'h1F : 8'h00; b_a <= b_a + 9'd1; if (b_a == 9'd15) s <= C1; end      // CSD / CID: enough to be seen
                C1: begin tx <= 8'h00; s <= C2; end
                C2: begin tx <= 8'h00; s <= IDLE; end
                WT: if (in == 8'hFE) begin s <= WD; b_a <= 9'h1FF; claim <= 1'b1; end      // the buffer is this block's now
                WD: begin b_a <= b_a + 9'd1; b_d <= in; b_we <= 1'b1; if (b_a == 9'd510) s <= W1; end
                W1: s <= W2;
                W2: begin tx <= 8'h05; s <= WB; put <= 1'b1; rdy <= 1'b0; poll <= 4'd0; end
                default: begin                                              // WB: busy until it is written
                    if (rdy) s <= IDLE; else begin tx <= 8'h00; if (!poll[3]) poll <= poll + 4'd1; end
                end
            endcase
        end
        if (reset | ~present) begin s <= IDLE; idl <= 1'b1; app <= 1'b0; tx <= 8'hFF; bc <= 3'd0; end
    end
endmodule
