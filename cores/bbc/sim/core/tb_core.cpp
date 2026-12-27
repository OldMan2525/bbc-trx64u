// SPDX-License-Identifier: GPL-3.0-or-later
// The whole core (rtl/trx/bbc_core.v) as the application sees it: registers, keys, frame buffers in a DDR2 model, disks with the dirty log, the sector mailbox.
//   tb_core <folder with os.rom basic.rom dfs.rom disk.ssd> [out.ppm]      Model B with a 1770; writes the last frame buffer as a picture
#include "Vbbc_core.h"
#include "Vbbc_core___024root.h"
#include <cstdio>
#include <cstring>
#include <deque>
#include <fstream>
#include <string>
#include <vector>
typedef unsigned char u8;
static Vbbc_core *d; static std::vector<u8> ddr(64 << 20); static long cyc = 0; static int bad = 0;
static std::deque<std::pair<long, unsigned>> rq;
static void ck(const char *w, bool ok) { printf("%s %s\n", ok ? "PASS" : "FAIL", w); if (!ok) bad++; fflush(stdout); }
static u8 lmap[512]; static void ui() {
    static long t = 0; t++; d->c_rd_valid = 0;
    if (!rq.empty() && rq.front().first <= t) { memcpy(&d->c_rd_data[0], &ddr[rq.front().second], 16); d->c_rd_valid = 1; rq.pop_front(); }
    // the design sees rdy at the edge that follows; what stands now is taken there
    if (d->c_en && d->c_rdy) { unsigned a = (d->c_addr * 2u) & 0x3FFFFF0; if (d->c_cmd == 0) { for (int i = 0; i < 16; i++) if (!((d->c_wdf_mask >> i) & 1)) ddr[a + i] = ((u8 *)&d->c_wdf_data[0])[i]; } else rq.push_back({t + 12, a}); }
    if (d->e_en && d->e_rdy) { unsigned a = (d->e_addr * 2u) & 0x3FFFFF0; memcpy(&ddr[a], &d->e_wdf_data[0], 16); }
}
static void tick() {        // the clocks are one here, the DDR2's side has two edges
    d->sys_clk = 1; d->cpu_clk = 1; d->ui_clk = 1; d->mclk = (cyc >> 1) & 1; d->eval(); ui();
    d->ui_clk = 0; d->eval(); d->ui_clk = 1; d->eval(); ui();
    if (d->av_map >> 30 & 1) lmap[d->av_map >> 21 & 511] = d->av_map >> 19 & 3;
    d->sys_clk = 0; d->ui_clk = 0; d->cpu_clk = 0; d->eval(); cyc++;
}
static void wr(int a, int v) { d->cw_addr = a; d->cw_wdata = v; d->cw_we = 1; d->cpu_clk = 1; d->eval(); d->cw_we = 0; d->cpu_clk = 0; d->eval(); for (int i = 0; i < 4; i++) tick(); }
static int rd(int a) { for (int i = 0; i < 4; i++) tick(); d->cw_addr = a; d->cw_re = 1; d->cpu_clk = 1; d->eval(); d->cw_re = 0; int v = d->cw_rdata; d->cpu_clk = 0; d->eval(); return v; }
static unsigned rd32(int a) { return rd(a) | rd(a + 1) << 8 | rd(a + 2) << 16 | (unsigned)rd(a + 3) << 24; }
static void run(int fr) { unsigned f = d->rootp->bbc_core__DOT__frames; long lim = cyc + fr * 400000L + 2000000; while ((int)(d->rootp->bbc_core__DOT__frames - f) < fr && cyc < lim) tick(); if (cyc >= lim) printf("!! no frames\n"); }
static std::vector<u8> file(const std::string &n) { std::ifstream f(n, std::ios::binary); if (!f) { printf("no %s\n", n.c_str()); exit(2); } return std::vector<u8>((std::istreambuf_iterator<char>(f)), {}); }
static void put(unsigned a, const std::vector<u8> &v) { memcpy(&ddr[a], v.data(), v.size()); }
static int win(int a, int v = -1) { d->dma_addr = a; d->dma_we = v >= 0; d->dma_wdata = v & 255; d->dma_req_tgl = !d->dma_req_tgl; for (int i = 0; i < 2000 && d->dma_done_tgl != d->dma_req_tgl; i++) tick(); if (d->dma_done_tgl != d->dma_req_tgl) printf("!! window\n"); return d->dma_rdata; }
static std::string text() { std::string s; for (int r = 0; r < 25; r++) { for (int c = 0; c < 40; c++) { int v = win(0x7C00 + r * 40 + c) & 127; s += v > 32 && v < 127 ? (char)v : ' '; } while (!s.empty() && s.back() == ' ') s.pop_back(); s += '\n'; } return s; }
static void rk(int c) { wr(0x0E0, c); run(3); wr(0x0E0, c | 0x80); run(3); }
static void c64(int i, int sh = -1, int cb = 0) { unsigned long long k = 0; if (sh >= 0) k |= 1ull << sh; if (cb) k |= 1ull << 61; d->keys = k; run(1); d->keys = k | 1ull << i; run(3); d->keys = k; run(1); d->keys = 0; run(3); }
// for sim/av: the newest frame buffer and the map of the lines the A/V port leaves out
static void shot(const char *n) { std::string p = std::string(getenv("AVDUMP")) + "_" + n + ".av"; FILE *o = fopen(p.c_str(), "wb"); unsigned m = d->av_map; fwrite(&m, 4, 1, o); fwrite(lmap, 1, 512, o); fwrite(&ddr[0x1800000 + (rd(0xC0) & 3) * 0x100000], 1, 720 * 540 * 2, o); fclose(o);
    int e[4] = {}; for (int i = 0; i < 270; i++) e[lmap[i]]++; printf("%s: first %d rows %d on %d, entries %d %d %d %d\n", n, m >> 9 & 511, m & 511, m >> 18 & 1, e[0], e[1], e[2], e[3]); }
static void type(const std::string &t) { for (size_t i = 0; i < t.size(); i += 20) { int b = win(0x2E1); for (char c : t.substr(i, 20)) { win(0x300 + b, c); b = b == 255 ? 0xE0 : b + 1; } win(0x2E1, b); win(0x2CF, 0); run(25); } }
int main(int argc, char **argv) {
    std::string dir = argv[1]; d = new Vbbc_core; d->sys_rst = 1; d->reset_req = 1; d->c_rdy = 1; d->e_rdy = 1; d->eval(); for (int i = 0; i < 50; i++) tick(); d->sys_rst = 0; for (int i = 0; i < 50; i++) tick();
    ck("ID BBCM", rd32(0) == 0x4D434242); ck("page 6 / caps", rd(4) == 0xC0); ck("in reset before RUN", rd(0xA4) & 1);
    for (int i = 0; i < 400000; i++) tick();                                                // the application loads the ROMs long after the power came on
    put(0x1040000, file(dir + "/os.rom")); put(0x1000000 + 15 * 0x4000, file(dir + "/basic.rom")); auto dfs = file(dir + "/dfs.rom"); put(0x1000000 + 14 * 0x4000, dfs); if (dfs.size() == 8192) put(0x1000000 + 14 * 0x4000 + 8192, dfs);
    auto disk = file(dir + "/disk.ssd"); put(0x1C00000, disk);
    wr(0x40, 0x08); wr(0x41, 0x04); wr(0xAC, 1); for (int i = 0; i < 1000; i++) tick(); ck("held by the host's reset line", rd(0xA4) & 1); d->reset_req = 0; run(40);
    std::string t = text(); ck("BASIC prompt", t.find("BASIC") != std::string::npos && t.find("\n>") != std::string::npos);
    ck("frame counter", rd32(0xA8) > 30); ck("frames written", rd(0xC1) > 20 && (rd(0xC0) & 0x80)); ck("no line lost", rd(0xC2) == 0);
    {   // a picture that stands still is the same in every frame buffer: both fields of the interlaced raster lie on the same rows
        auto buf = [&](int b) { return std::vector<u8>(&ddr[0x1800000 + b * 0x100000], &ddr[0x1800000 + b * 0x100000] + 720 * 540 * 2); };
        auto top = [&](const std::vector<u8> &v) { for (size_t i = 0; i < v.size(); i++) if (v[i]) return (int)(i / 1440); return -1; };
        int at[4]; std::vector<u8> v[4]; for (int i = 0; i < 4; i++) { int q = rd(0xC1); while (rd(0xC1) == q) for (int j = 0; j < 500; j++) tick(); v[i] = buf(rd(0xC0) & 3); at[i] = top(v[i]); }
        printf("first lit row of four frames: %d %d %d %d\n", at[0], at[1], at[2], at[3]); ck("a still picture stands still", at[0] == at[1] && at[1] == at[2] && at[2] == at[3]);
        int same = 0; for (int i = 1; i < 4; i++) same += v[i] == v[i - 1]; printf("identical neighbours: %d of 3\n", same); ck("the frames are the same to the pixel (a cursor blink apart)", same >= 2);
    }
    if (getenv("AVDUMP")) {
        wr(0xAD, 1); run(4); const std::string h = "P.\"Hey Alex! gjpqy_ EFLBZ 0123 {[]}\"\r"; type(h); shot("m7");
        for (int m : {1, 6}) { type("MODE " + std::to_string(m) + "\r" + h + "FORI=32TO126:V.I;:N.\r"); shot(("m" + std::to_string(m)).c_str()); }
        type("MODE1:COLOUR 0:COLOUR 131:CLS\r" + h); shot("inv"); type("MODE1:VDU23;6,25;0;0;0;\r" + h); shot("short"); return 0;
    }
    for (int c : {0x37, 0x67}) rk(c); wr(0x0E0, 0x00); rk(0x31); wr(0x0E0, 0x80); rk(0x41); wr(0x0E0, 0x00); rk(0x31); wr(0x0E0, 0x80); rk(0x49);   // USB: P."A" RETURN
    t = text(); ck("USB keys: P.\"A\"", t.find("P.\"A\"\nA\n") != std::string::npos);
    c64(41); c64(44); c64(49); c64(40); c64(45, 15); c64(45); c64(46); c64(54); c64(48); c64(53); c64(59, 52); c64(57, -1, 0);   // C64: P . * + [ : @ up pound = " TAB
    t = text(); printf("%s", t.c_str()); ck("C64 keys", t.find(">P.*+[:@^#=\"") != std::string::npos);   // the pound sign is 60 in the BBC's MODE 7 memory: 23 on the screen
    rk(0x70);                                                                                             // ESCAPE
    wr(0x100, 0); wr(0x101, 0x10); wr(0x100, 1); wr(0x45, 0x02); run(130);                                 // the disk in, SHIFT + BREAK
    t = text(); printf("%s", t.c_str()); ck("the disk started (!BOOT)", t.find("WELCOME") != std::string::npos || t.find("elcome") != std::string::npos || t.find("PAGE") != std::string::npos);
    // another OS in ONE reset, as the application does it: hold, load, run
    if (argc > 3) {
        d->reset_req = 1; wr(0xAC, 0); for (int i = 0; i < 100000; i++) tick(); std::ifstream f(argv[3], std::ios::binary); std::vector<u8> m((std::istreambuf_iterator<char>(f)), {});
        memcpy(&ddr[0x1040000], &m[0], 0x4000); memcpy(&ddr[0x1000000 + 9 * 0x4000], &m[0x4000], 0x1C000); wr(0x40, 2); wr(0xAC, 1); d->reset_req = 0; run(130); t = text(); ck("Master 128 after one reset", t.find("Acorn") != std::string::npos);
    }
    // Freeze
    wr(0xA0, 2); for (int i = 0; i < 40000 && !d->halted; i++) tick(); ck("halted", d->halted); unsigned f = rd32(0xA8); for (int i = 0; i < 700000; i++) tick(); ck("no frames while frozen", rd32(0xA8) == f); wr(0xA0, 0); run(2); ck("goes on", !d->halted);
    // CMOS port
    wr(0xE4, 40); wr(0xE5, 0x5A); wr(0xE4, 41); wr(0xE5, 0xA5); wr(0xE4, 40); for (int i = 0; i < 20; i++) tick(); ck("CMOS byte", rd(0xE5) == 0x5A);
    if (argc > 2) {
        int b = rd(0xC0) & 3; FILE *o = fopen(argv[2], "wb"); fprintf(o, "P6 720 540 255\n");
        for (int i = 0; i < 720 * 540; i++) { u8 *q = &ddr[0x1800000 + b * 0x100000 + i * 2]; int p = q[0] | q[1] << 8; u8 c[3] = {(u8)((p >> 11) * 255 / 31), (u8)(((p >> 5) & 63) * 255 / 63), (u8)((p & 31) * 255 / 31)}; fwrite(c, 1, 3, o); } fclose(o);
    }
    printf("%s\n", bad ? "FAILED" : "all passed"); return bad != 0;
}
