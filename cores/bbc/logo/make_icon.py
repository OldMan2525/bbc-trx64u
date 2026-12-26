#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes icon.rgb565 (the host menu's 32 x 32 tile, RGB565 little endian) and logo-32.png beside this file: a home computer with red function keys, drawn here."""
import os, struct, zlib
G = {".": (16, 18, 28), "b": (226, 214, 184), "s": (178, 166, 138), "k": (34, 32, 32), "r": (214, 48, 36), "g": (92, 88, 82), "w": (240, 240, 240), "c": (0, 200, 220), "y": (245, 215, 40), "m": (12, 14, 18)}
P = ["." * 32] * 2
P += ["..." + "s" * 26 + "..."]
for row in ("mmmmmmmmmmmmmmmmmmmmmmmm", "mwwwmwwmmwwwmmmmmmmmmmmm", "mmmmmmmmmmmmmmmmmmmmmmmm", "mcccccmccmmmmmmmmmmmmmmm", "mmmmmmmmmmmmmmmmmmmmmmmm", "myymyyyymyymmmmmmmmmmmmm", "mmmmmmmmmmmmmmmmmmmmmmmm", "mwmmmmmmmmmmmmmmmmmmmmmm", "mmmmmmmmmmmmmmmmmmmmmmmm"):
    P += ["...s" + row + "s..."]
P += ["..." + "s" * 26 + "...", "............ssssssss............"]
P += [".." + "b" * 28 + ".."] * 2
P += ["..bb" + "rr." .replace(".", "b") * 8 + "bb.."] * 2
P += [".." + "b" * 28 + ".."]
for i in range(3):
    P += ["..bb" + ("kg" * 12) + "bb.."[0:4], "..bb" + ("kk" * 12) + "bb.."]
P += [".." + "b" * 28 + "..", "..bbbbbb" + "k" * 16 + "bbbbbb..", ".." + "b" * 28 + "..", ".." + "s" * 28 + ".."]
P += ["." * 32] * (32 - len(P))
assert len(P) == 32 and all(len(r) == 32 for r in P), [len(r) for r in P]
px = [G[c] for r in P for c in r]
here = os.path.dirname(os.path.abspath(__file__))
open(os.path.join(here, "icon.rgb565"), "wb").write(b"".join(struct.pack("<H", (r >> 3) << 11 | (g >> 2) << 5 | b >> 3) for r, g, b in px))
raw = b"".join(b"\0" + b"".join(bytes(p) for p in px[y * 32:y * 32 + 32]) for y in range(32))
ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
open(os.path.join(here, "logo-32.png"), "wb").write(b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", 32, 32, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(raw, 9)) + ch(b"IEND", b""))
