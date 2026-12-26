// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: everything the person touches -> the BBC's key matrix, the analogue port and the user port. Written for this project; the event FIFO of the
// USB keyboard is the one of the author's Archimedes core.
//
//   - the C64 keyboard (keys[col * 8 + row], 1 = down), mapped by what is PRINTED on the keycap (m64 below); C= is a layer for the keys the C64 has not got, a
//     symbol that needs the other SHIFT state on the BBC moves SHIFT for as long as it is down. RESTORE is BREAK (with SHIFT or CTRL as on the BBC).
//   - the USB keyboard: the application's raw key events {release, BBC key number} through a 16 entry FIFO; 0F is BREAK, 7F a GUI key (WIN / CMD): while it is
//     down new presses are dropped, so the menu's hotkeys do not reach the machine.
//   - joysticks (the C64's ports and USB pads): the analogue port's two sticks with their fire buttons, and / or five keys each (jk1, jk2: {on, key} for
//     up, down, left, right, fire)
//   - the USB mouse: signed deltas (HID: y down) -> an AMX mouse on the user port
// A C64 key that went down while the machine is frozen (menu) counts only after it was up again.
`timescale 1ns / 1ps
module bbc_input (
    input  wire         clk,                    // sys_clk
    input  wire         hold,                   // frozen
    input  wire [63:0]  keys,                   // any clock
    input  wire         restore,                // any clock, 1 = down
    input  wire [4:0]   joy1, joy2,             // any clock: up, down, left, right, fire, 1 = pressed
    input  wire [15:0]  pad1, pad2,             // clk: 0-3 up down left right, 4 fire, 5 fire 2, 6 SPACE, 7 RETURN, 8 ESCAPE, 9 SHIFT, 10 CTRL, 11 TAB, 12 COPY, 13 DELETE, 14 f0, 15 BREAK
    input  wire         swap,                   // port 1 is stick 1 (else port 2)
    input  wire [39:0]  jk1, jk2,
    input  wire [1:0]   ana,                    // stick n moves the analogue port
    input  wire         inj_shift, inj_ctrl,    // SHIFT / CTRL of a BREAK from the menu
    // the application's side
    input  wire         cpu_clk,
    input  wire         rk_we,
    input  wire [7:0]   rk_wdata,
    output wire         rk_room,
    input  wire [7:0]   m_dx, m_dy,             // quasi static; the toggle says a new pair is there
    input  wire         m_tgl,
    input  wire [2:0]   m_btn,
    input  wire         m_on,                   // the mouse is plugged in
    // the machine
    output reg  [127:0] mat = 128'd0,           // [{column, row}]
    output reg          brk = 1'b0,
    output wire [15:0]  adc0, adc1, adc2, adc3,
    output reg  [1:0]   fire = 2'd0,
    output wire [7:0]   user,
    output wire [1:0]   user_cb
);
    // ------------------------------------------------------------ C64 key -> {send, SHIFT forced, SHIFT value, BBC key {row, column}}
    localparam [1:0] AS = 2'b00, UP = 2'b10, SH = 2'b11;        // SHIFT as it is, forced up, forced down
    localparam [9:0] NONE = 10'd0;
    function [9:0] k(input [1:0] s, input [6:0] c); k = {1'b1, s, c}; endfunction
    function [9:0] m64(input cb, input sh, input [5:0] i);
        if (cb) case (i)                                        // the C= layer
            6'd35: m64 = k(AS, 7'h20);  6'd56: m64 = k(AS, 7'h71);  6'd59: m64 = k(AS, 7'h72);     // C= 0 .. 9 -> f0 .. f9
            6'd8:  m64 = k(AS, 7'h73);  6'd11: m64 = k(AS, 7'h14);  6'd16: m64 = k(AS, 7'h74);
            6'd19: m64 = k(AS, 7'h75);  6'd24: m64 = k(AS, 7'h16);  6'd27: m64 = k(AS, 7'h76);
            6'd32: m64 = k(AS, 7'h77);
            6'd57: m64 = k(UP, 7'h40);                          // left arrow -> CAPS LOCK
            6'd46: m64 = k(UP, 7'h50);                          // @ -> SHIFT LOCK
            6'd0:  m64 = k(UP, 7'h69);                          // DEL -> COPY
            6'd45: m64 = k(SH, 7'h38);  6'd50: m64 = k(SH, 7'h58);  // : ; -> { }
            6'd55: m64 = sh ? k(SH, 7'h78) : k(UP, 7'h78);      // / -> backslash, shifted |
            6'd48: m64 = k(UP, 7'h28);                          // pound -> _
            6'd54: m64 = k(SH, 7'h18);                          // up arrow -> ~
            6'd58: m64 = k(AS, 7'h01);                          // CTRL
            default: m64 = NONE;                                // C= + RESTORE, +, -, R, P are the menu's hotkeys
        endcase
        else case (i)
            6'd0:  m64 = k(AS, 7'h59);                          // DEL -> DELETE
            6'd1:  m64 = k(AS, 7'h49);
            6'd2:  m64 = sh ? k(UP, 7'h19) : k(AS, 7'h79);      // CRSR left / right
            6'd7:  m64 = sh ? k(UP, 7'h39) : k(AS, 7'h29);      // CRSR up / down
            6'd4:  m64 = sh ? k(UP, 7'h72) : k(AS, 7'h71);      // F1 .. F8 -> f1 .. f8
            6'd5:  m64 = sh ? k(UP, 7'h14) : k(AS, 7'h73);
            6'd6:  m64 = sh ? k(UP, 7'h75) : k(AS, 7'h74);
            6'd3:  m64 = sh ? k(UP, 7'h76) : k(AS, 7'h16);
            6'd56: m64 = k(AS, 7'h30);  6'd59: m64 = k(AS, 7'h31);  6'd8:  m64 = k(AS, 7'h11);     // 1 .. 0: the shifted signs are the same
            6'd11: m64 = k(AS, 7'h12);  6'd16: m64 = k(AS, 7'h13);  6'd19: m64 = k(AS, 7'h34);
            6'd24: m64 = k(AS, 7'h24);  6'd27: m64 = k(AS, 7'h15);  6'd32: m64 = k(AS, 7'h26);
            6'd35: m64 = k(AS, 7'h27);
            6'd40: m64 = k(SH, 7'h57);                          // +
            6'd43: m64 = k(UP, 7'h17);                          // -
            6'd48: m64 = k(SH, 7'h28);                          // pound
            6'd49: m64 = k(SH, 7'h48);                          // *
            6'd46: m64 = k(UP, 7'h47);                          // @
            6'd54: m64 = k(UP, 7'h18);                          // up arrow -> ^
            6'd53: m64 = k(SH, 7'h17);                          // =
            6'd45: m64 = sh ? k(UP, 7'h38) : k(AS, 7'h48);      // : [
            6'd50: m64 = sh ? k(UP, 7'h58) : k(AS, 7'h57);      // ; ]
            6'd47: m64 = k(AS, 7'h66);  6'd44: m64 = k(AS, 7'h67);  6'd55: m64 = k(AS, 7'h68);     // , < . > / ?
            6'd51: m64 = k(AS, 7'h69);                          // HOME -> COPY
            6'd57: m64 = k(AS, 7'h60);                          // left arrow -> TAB
            6'd58: m64 = k(AS, 7'h01);                          // CTRL
            6'd60: m64 = k(AS, 7'h62);                          // SPACE
            6'd63: m64 = k(AS, 7'h70);                          // RUN/STOP -> ESCAPE
            6'd62: m64 = k(AS, 7'h10);  6'd9:  m64 = k(AS, 7'h21);  6'd14: m64 = k(AS, 7'h22);     // Q W E R T Y U I O P
            6'd17: m64 = k(AS, 7'h33);  6'd22: m64 = k(AS, 7'h23);  6'd25: m64 = k(AS, 7'h44);
            6'd30: m64 = k(AS, 7'h35);  6'd33: m64 = k(AS, 7'h25);  6'd38: m64 = k(AS, 7'h36);
            6'd41: m64 = k(AS, 7'h37);
            6'd10: m64 = k(AS, 7'h41);  6'd13: m64 = k(AS, 7'h51);  6'd18: m64 = k(AS, 7'h32);     // A S D F G H J K L
            6'd21: m64 = k(AS, 7'h43);  6'd26: m64 = k(AS, 7'h53);  6'd29: m64 = k(AS, 7'h54);
            6'd34: m64 = k(AS, 7'h45);  6'd37: m64 = k(AS, 7'h46);  6'd42: m64 = k(AS, 7'h56);
            6'd12: m64 = k(AS, 7'h61);  6'd23: m64 = k(AS, 7'h42);  6'd20: m64 = k(AS, 7'h52);     // Z X C V B N M
            6'd31: m64 = k(AS, 7'h63);  6'd28: m64 = k(AS, 7'h64);  6'd39: m64 = k(AS, 7'h55);
            6'd36: m64 = k(AS, 7'h65);
            default: m64 = NONE;                                // the two SHIFTs and C= are no keys of their own
        endcase
    endfunction
    function [6:0] ix(input [6:0] c); ix = {c[3:0], c[6:4]}; endfunction

    // ------------------------------------------------------------ the USB key FIFO: written in cpu_clk, read in clk, Gray pointers
    (* ram_style = "distributed" *) reg [7:0] fq [0:15];
    reg  [4:0] wp = 5'd0, wg = 5'd0, rp = 5'd0, rg = 5'd0;
    (* ASYNC_REG = "TRUE" *) reg [4:0] rg1 = 5'd0, rg2 = 5'd0;
    (* ASYNC_REG = "TRUE" *) reg [4:0] wg1 = 5'd0, wg2 = 5'd0;
    wire [4:0] rb = {rg2[4], ^rg2[4:3], ^rg2[4:2], ^rg2[4:1], ^rg2[4:0]};
    wire [4:0] fill = wp - rb;
    wire       f_we = rk_we & ~fill[4];
    wire [4:0] wp_n = wp + 5'd1, rp_n = rp + 5'd1;
    assign rk_room = fill <= 5'd8;
    always @(posedge cpu_clk) begin
        if (f_we) fq[wp[3:0]] <= rk_wdata;
        rg1 <= rg; rg2 <= rg1;
        if (f_we) begin wp <= wp_n; wg <= wp_n ^ (wp_n >> 1); end
    end
    wire       f_ne = rg != wg2;
    wire [7:0] f_q = fq[rp[3:0]];
    reg [127:0] um = 128'd0;                                    // the USB keyboard's keys that are down
    reg         ub = 1'b0, gui = 1'b0;
    reg  [6:0]  evt = 7'd0;                                     // an event at most every 4 us: the RAM's word has settled
    always @(posedge clk) begin
        wg1 <= wg; wg2 <= wg1;
        evt <= evt + 7'd1;
        if (&evt & f_ne) begin
            rp <= rp_n; rg <= rp_n ^ (rp_n >> 1);
            if (f_q[6:0] == 7'h7F) gui <= ~f_q[7];
            else if (f_q[7] | ~gui) begin
                if (f_q[6:0] == 7'h0F) ub <= ~f_q[7]; else um[ix(f_q[6:0])] <= ~f_q[7];
            end
        end
    end

    // ------------------------------------------------------------ the C64's keys and sticks in clk
    (* ASYNC_REG = "TRUE" *) reg [63:0] ks1 = 64'd0;
    reg  [63:0] ks = 64'd0, seen = 64'd0;                       // seen: down since the machine was frozen
    (* ASYNC_REG = "TRUE" *) reg [4:0] j1a = 5'd0, j2a = 5'd0;
    reg  [4:0]  j1 = 5'd0, j2 = 5'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] rs = 2'd0;
    reg         rsn = 1'b0;
    reg  [11:0] tk = 12'd0;                                     // a pass over the sources each 130 us
    always @(posedge clk) begin
        ks1 <= keys; j1a <= joy1; j2a <= joy2; rs <= {rs[0], restore};
        if (&tk) begin
            ks <= ks1; j1 <= j1a; j2 <= j2a;
            seen <= hold ? (seen | ks1) : (seen & ks1);
            rsn <= rs[1] & (hold | rsn);
        end
        tk <= tk + 12'd1;
    end
    wire [4:0]  s1 = (swap ? j1 : j2) | pad1[4:0], s2 = (swap ? j2 : j1) | pad2[4:0];
    // ---- the pass: 0-63 the C64 keys, 64-73 the sticks' keys, 74-93 the pads' other buttons, then SHIFT, CTRL and the hand-over
    reg [127:0] acc = 128'd0;
    reg         fu = 1'b0, fd = 1'b0;                           // SHIFT forced up, down
    wire [63:0] kd = ks & ~seen;
    wire        c64sh = kd[15] | kd[52];
    wire [6:0]  st = tk[8:2];
    wire [9:0]  c = m64(kd[61], c64sh, st[5:0]);
    reg         on;
    reg  [6:0]  code;
    function [7:0] padkey(input [3:0] i);                       // pad button 5 + i -> key
        case (i)
            4'd1: padkey = 8'hE2; 4'd2: padkey = 8'hC9; 4'd3: padkey = 8'hF0; 4'd4: padkey = 8'h80; 4'd5: padkey = 8'h81; 4'd6: padkey = 8'hE0;
            4'd7: padkey = 8'hE9; 4'd8: padkey = 8'hD9; 4'd9: padkey = 8'hA0; default: padkey = 8'h00;
        endcase
    endfunction
    wire [79:0] jk = {jk2, jk1};
    wire [9:0]  jd = {s2, s1};
    wire [21:0] pb = {pad2[15:5], pad1[15:5]};
    wire [6:0]  st64 = st - 7'd64, st74 = st - 7'd74;
    wire [3:0]  pi = (st74 >= 7'd11) ? st74[3:0] - 4'd11 : st74[3:0];
    wire [7:0]  pk = padkey(pi);
    wire [7:0]  jkn = jk[8*st64[3:0] +: 8];
    always @* begin
        on = 1'b0; code = 7'd0;
        if (!st[6]) begin on = kd[st[5:0]] & c[9]; code = c[6:0]; end
        else if (st < 7'd74) begin on = jd[st64[3:0]] & jkn[7]; code = jkn[6:0]; end
        else if (st < 7'd96) begin on = pb[st74[4:0]] & pk[7]; code = pk[6:0]; end
    end
    wire padsh = pad1[9] | pad2[9];
    wire ush = um[0];
    wire shn = fd | ((ush | c64sh | padsh | acc[0] | inj_shift) & ~fu);
    always @(posedge clk) begin
        if (tk[11:9] == 3'd0) begin
            if (tk[1:0] == 2'd3) begin
                if (on) acc[ix(code)] <= 1'b1;
                if (!st[6] && on && c[8]) begin if (c[7]) fd <= 1'b1; else fu <= 1'b1; end
            end
        end else if (tk == 12'h200) begin
            mat <= {acc[127:16] | um[127:16], acc[15:9] | um[15:9], acc[8] | um[8] | inj_ctrl, acc[7:1] | um[7:1], shn};
            brk <= ub | (rs[1] & ~rsn & ~kd[61] & ~hold) | pad1[15] | pad2[15];
            fire <= {s2[4] | pad1[5], s1[4]};                                       // a pad's second button is the other fire button, as two button sticks have it
        end else if (tk == 12'h201) begin acc <= 128'd0; fu <= 1'b0; fd <= 1'b0; end
    end

    // ------------------------------------------------------------ the analogue port: left and up are the high ends
    function [15:0] axis(input en, input hi, input lo);
        axis = (!en || hi == lo) ? 16'h8000 : hi ? 16'hFFF0 : 16'h0000;
    endfunction
    assign adc0 = axis(ana[0], s1[2], s1[3]);
    assign adc1 = axis(ana[0], s1[0], s1[1]);
    assign adc2 = axis(ana[1], s2[2], s2[3]);
    assign adc3 = axis(ana[1], s2[0], s2[1]);

    // ------------------------------------------------------------ the AMX mouse: CB1 / PB0 the X quadrature, CB2 / PB2 the Y quadrature, PB5 left, PB6 middle, PB7 right (low = pressed)
    (* ASYNC_REG = "TRUE" *) reg [2:0] mt = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] mb1 = 3'd0, mb = 3'd0;
    reg  signed [9:0] ax = 10'sd0, ay = 10'sd0;                 // steps not made yet, y up
    function signed [9:0] sat(input signed [10:0] v);
        sat = (v > 11'sd400) ? 10'sd400 : (v < -11'sd400) ? -10'sd400 : v[9:0];
    endfunction
    reg  [11:0] qt = 12'd0;                                     // a quarter of a step: 0.13 ms; the Y edges come between the X edges
    reg  [1:0]  qx = 2'd0, qy = 2'd0;
    reg         dx = 1'b0, dy = 1'b0;
    wire        mnew = mt[2] ^ mt[1];
    wire        qe = &qt, qf = (qt == 12'h7FF);
    wire        goy = qf & (qy != 2'd0 | ay != 10'sd0), gox = qe & (qx != 2'd0 | ax != 10'sd0);
    wire signed [9:0] stx = (qe & qx == 2'd0 & ax != 10'sd0) ? (ax[9] ? 10'sd1 : -10'sd1) : 10'sd0;
    wire signed [9:0] sty = (qf & qy == 2'd0 & ay != 10'sd0) ? (ay[9] ? 10'sd1 : -10'sd1) : 10'sd0;
    always @(posedge clk) begin
        mt <= {mt[1:0], m_tgl}; mb1 <= m_btn; mb <= mb1;
        if (!hold) qt <= qt + 12'd1;
        if (gox) begin qx <= qx + 2'd1; if (qx == 2'd0) dx <= ax[9]; end
        if (goy) begin qy <= qy + 2'd1; if (qy == 2'd0) dy <= ay[9]; end
        ax <= sat(ax + stx + (mnew ? $signed({{3{m_dx[7]}}, m_dx}) : 11'sd0));
        ay <= sat(ay + sty - (mnew ? $signed({{3{m_dy[7]}}, m_dy}) : 11'sd0));
        if (!m_on) begin ax <= 10'sd0; ay <= 10'sd0; end
    end
    // a step: 00 -> 01 -> 11 -> 10 ; right and up: CB rises first and finds the direction line high as it falls (jsbeeb's src/amx-mouse.js)
    wire [1:0] gx = {qx[1], qx[1] ^ qx[0]}, gy = {qy[1], qy[1] ^ qy[0]};
    assign user_cb = m_on ? {dy ? gy[1] : gy[0], dx ? gx[1] : gx[0]} : 2'b11;
    assign user = m_on ? {~mb[1], ~mb[2], ~mb[0], 2'b11, dy ? gy[0] : gy[1], 1'b1, dx ? gx[0] : gx[1]} : 8'hFF;
endmodule
