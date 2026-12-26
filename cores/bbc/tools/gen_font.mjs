import { makeChars } from "../jsbeeb/src/teletext_data.js";
const d = makeChars(); let o = "";
o += "// SPDX-License-Identifier: GPL-3.0-or-later\n// The SAA5050's character shapes (5 x 9 dots in a 6 x 10 cell), one byte a cell row, bit 5 = left dot. Data taken from jsbeeb (Matt Godbolt, GPL-3.0),\n// src/teletext_data.js, \"extremely heavily based on b-em\" (Tom Walker, GPL-2.0-or-later). Made by tools/gen_font.mjs. Address: {code - 32, row}.\n`timescale 1ns / 1ps\nmodule bbc_saa5050_rom (\n    input  wire        clk,\n    input  wire [10:0] a,                // {character - 32 (7 bit), row (4 bit)}\n    output reg  [5:0]  q = 6'd0\n);\n    (* rom_style = \"block\" *) reg [5:0] rom [0:2047];\n    integer i;\n    initial begin\n        for (i = 0; i < 2048; i = i + 1) rom[i] = 6'd0;\n";
for (let c = 0; c < 96; c++) for (let r = 0; r < 10; r++) { let v = 0; for (let x = 0; x < 6; x++) v = v * 2 + (d[c * 60 + r * 6 + x] ? 1 : 0); if (v) o += `        rom[${c * 16 + r}] = 6'd${v};\n`; }
o += "    end\n    always @(posedge clk) q <= rom[a];\nendmodule\n";
process.stdout.write(o);
