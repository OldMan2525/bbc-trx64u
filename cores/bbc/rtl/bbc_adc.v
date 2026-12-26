// SPDX-License-Identifier: GPL-3.0-or-later
// BBC Micro core: the uPD7002 converter of the analogue port. Written for this project. 4 ms for 8 bits, 10 ms for 12 (10 real ones); the values are 16 bit,
// left aligned, 0 = right / down, 65520 = left / up as the joysticks give them.
`timescale 1ns / 1ps
module bbc_adc (
    input  wire        clk,
    input  wire        reset,
    input  wire        ce1,
    input  wire        cs,              // an access, with ce1
    input  wire        we,
    input  wire [1:0]  a,
    input  wire [7:0]  din,
    output reg  [7:0]  dout,
    input  wire [15:0] ch0, ch1, ch2, ch3,
    output wire        eoc_n
);
    reg [3:0]  ctl = 4'd0;
    reg [15:0] v = 16'd0;
    reg [13:0] t = 14'd0;
    reg        busy = 1'b0, done = 1'b1;
    assign eoc_n = ~done;
    always @* case (a)
        2'd0: dout = {~done, ~busy, v[15:14], ctl};
        2'd1: dout = v[15:8];
        2'd2: dout = v[7:0];
        default: dout = 8'h00;
    endcase
    always @(posedge clk) begin
        if (ce1) begin
            if (busy) begin
                t <= t - 14'd1;
                if (t == 14'd0) begin
                    busy <= 1'b0; done <= 1'b1;
                    case (ctl[1:0])
                        2'd0: v <= ch0;
                        2'd1: v <= ch1;
                        2'd2: v <= ch2;
                        default: v <= ch3;
                    endcase
                end
            end
            if (cs && we && a == 2'd0) begin ctl <= din[3:0]; busy <= 1'b1; done <= 1'b0; t <= din[3] ? 14'd9999 : 14'd3999; end
        end
        if (reset) begin busy <= 1'b0; done <= 1'b1; ctl <= 4'd0; end
    end
endmodule
