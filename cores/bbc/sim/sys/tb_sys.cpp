// SPDX-License-Identifier: GPL-3.0-or-later
// The BBC Micro machine (rtl/bbc_machine.v) with ROM images of the person's own, a DDR2 model and the application's part of the mailbox, driven by a small script.
//   tb_sys <script>       one command a line:
//     model <0|1|2> fdc <0|1|2> speed <n> nula <n> tube <0|1|2> m5 <n> fdfast <n> links <hex> swram <hex> tapefast <n>
//     rom <bank|os|tube> <file>        fd <0|1> <file> <geom hex>       hd <0|1|2> <file>     tape <file of 16 bit words>
//     por      run <frames>     shot <file.ppm>     type <text with \r> (into the keyboard buffer)     keys <text> (the matrix)     key <hex> <frames>    boot (SHIFT + BREAK)    brk
//     text     the MODE 7 screen (7C00) as text     mem <hex> <n>      dump <file> (main RAM)    save fd <0|1> <file>    expect <text>   (in the MODE 7 screen)
//     watch <n> <word>     n frames; complains when the word appears in the MODE 7 screen
//     iolog <lo> <hi> <n>   the next n accesses there
//     wav <file>   snd_l at 48 kHz from now on       crc     the CRC of the next frame          trace <n>    n instructions of the processor
#include "Vbbc_machine.h"
#include "Vbbc_machine___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <fstream>
#include <sstream>
#include <deque>
typedef unsigned char u8;
static Vbbc_machine *d;
static std::vector<u8> ddr(64 << 20, 0);
static std::vector<u8> hdimg[3]; static std::string hdname[3];
static long cyc = 0; static int frames = 0, frame_lines = 0;
static u8 keysb[16];
enum { W = 720, H = 540 };
static unsigned short fb[H][W], shown[H][W];
static int x = 0, y = -1, hsd = 0, vsd = 0; static int fails = 0;
static FILE *wav = nullptr; static long wavn = 0;
static int X0 = 144, Y0 = 25;
static std::deque<std::pair<long, unsigned>> rdq;
static int mbd = 0;
static long misses = 0;
static long sdlog = 0; static int io_lo = 0, io_hi = 0, io_n = 0; static bool trace_on = false; static long tr_left = 0;
static void ui() {
#ifndef FASTSIM
    d->ui_clk = 1; d->eval();
#endif
    // sampled after the edge: a command stands when en & rdy
    static long t = 0; t++;
    d->c_rd_valid = 0;
    if (!rdq.empty() && rdq.front().first <= t) { unsigned a = rdq.front().second; for (int i = 0; i < 4; i++) memcpy(&d->c_rd_data[i], &ddr[a + 4 * i], 4); d->c_rd_valid = 1; rdq.pop_front(); }
    if (d->c_en && d->c_rdy) {
        // taken at the NEXT edge: emulate by acting now and letting the design see rdy at that edge
        unsigned a = (d->c_addr * 2u) & 0x3FFFFF0;
        if (d->c_cmd == 0) { for (int i = 0; i < 16; i++) if (!((d->c_wdf_mask >> i) & 1)) ddr[a + i] = ((u8 *)&d->c_wdf_data[0])[i]; }
        else { rdq.push_back({t + 22, a}); misses++; }
    }
#ifndef FASTSIM
    d->ui_clk = 0; d->eval();
#endif
}
static void tick() {
    
#ifdef FASTSIM
    d->clk = 1; d->ui_clk = 1; d->eval(); ui(); d->clk = 0; d->ui_clk = 0; d->eval(); cyc++;
#else
    d->clk = 1; d->eval(); d->clk = 0; d->eval(); ui(); ui(); cyc++;
#endif
    if (d->px) {
        if (hsd && !d->hs) { x = 0; if (y >= 0 || true) y++; frame_lines++; }
        if (vsd && !d->vs) { memcpy(shown, fb, sizeof fb); memset(fb, 0, sizeof fb); y = -1; frames++; }
        hsd = d->hs; vsd = d->vs;
        int cx = x - X0, cy = (y - Y0) * 2;
        if (cx >= 0 && cx < W && cy >= 0 && cy + 1 < H) { fb[cy][cx] = d->rgb0; fb[cy + 1][cx] = d->rgb1; }
        x++;
    }
    if (d->mb_tgl != (mbd & 1)) {
        static int wait = 0;
        if (++wait > 20000) {
            wait = 0; mbd ^= 1; int u = d->mb_unit; size_t o = (size_t)d->mb_lba * 512; if (hdimg[u].size() < o + 512 && d->mb_we) hdimg[u].resize(o + 512);
            if (d->mb_we) memcpy(&hdimg[u][o], &ddr[0x1E00000], 512); else { memset(&ddr[0x1E00000], 0, 512); if (o + 512 <= hdimg[u].size()) memcpy(&ddr[0x1E00000], &hdimg[u][o], 512); }
            d->mb_done_tag = d->mb_tag; d->mb_done_tgl = !d->mb_done_tgl;
        }
    }
    if (wav) { static double ph = 0; ph += 48000.0 / 31527778.0; if (ph >= 1) { ph -= 1; short s = d->snd_l; fwrite(&s, 2, 1, wav); wavn++; } }
    if (io_n && d->rootp->bbc_machine__DOT__cpu_ce) { int a = d->rootp->bbc_machine__DOT__a; if (a >= io_lo && a <= io_hi) { bool w = d->rootp->bbc_machine__DOT__cwe; printf("  %c%04X %02X pc %04X t %ld\n", w ? 'W' : 'R', a, w ? d->rootp->bbc_machine__DOT__cdo : d->rootp->bbc_machine__DOT__cdi, d->dbg_pc, cyc / 16); io_n--; } }
    if (sdlog && d->rootp->bbc_machine__DOT__sdc__DOT__ev) { printf("sd in %02X tx %02X s %d cmd %d\n", d->rootp->bbc_machine__DOT__sdc__DOT__in, d->rootp->bbc_machine__DOT__sdc__DOT__tx, d->rootp->bbc_machine__DOT__sdc__DOT__s, d->rootp->bbc_machine__DOT__sdc__DOT__cmd); sdlog--; }
    if (tr_left && d->rootp->bbc_machine__DOT__cpu_ce && d->rootp->bbc_machine__DOT__csync) { printf("%04X %02X  %014llX\n", d->rootp->bbc_machine__DOT__a, d->rootp->bbc_machine__DOT__cdi, (unsigned long long)0); tr_left--; }
}
static void run(int n) { int e = frames + n; long lim = cyc + (long)n * 700000 + 3000000; while (frames < e && cyc < lim) tick(); if (cyc >= lim) printf("!! no frames\n"); }
static void setkeys() { memcpy(&d->keys[0], keysb, 16); }
static void key(int k, bool dn) { int i = (k & 15) * 8 + (k >> 4); if (dn) keysb[i >> 3] |= 1 << (i & 7); else keysb[i >> 3] &= ~(1 << (i & 7)); setkeys(); }
static const char *K0 = "Q3 4 5 \0\0008 \0\0- ^ "; 
static bool ck(char c, int &k, bool &sh) {
    sh = false; static const char *lo = "abcdefghijklmnopqrstuvwxyz"; static const int lk[26] = {0x41,0x64,0x52,0x32,0x22,0x43,0x53,0x54,0x25,0x45,0x46,0x56,0x65,0x55,0x36,0x37,0x10,0x33,0x51,0x23,0x35,0x63,0x21,0x42,0x44,0x61};
    static const int dk[10] = {0x27,0x30,0x31,0x11,0x12,0x13,0x34,0x24,0x15,0x26}; (void)K0;
    if (c >= 'A' && c <= 'Z') { k = lk[c - 'A']; return true; }
    if (c >= 'a' && c <= 'z') { k = lk[strchr(lo, c) - lo]; sh = true; return true; }
    if (c >= '0' && c <= '9') { k = dk[c - '0']; return true; }
    switch (c) { case ' ': k = 0x62; break; case '\r': k = 0x49; break; case '*': k = 0x48; sh = true; break; case ':': k = 0x48; break; case '.': k = 0x67; break; case ',': k = 0x66; break; case '/': k = 0x68; break; case '-': k = 0x17; break; case '=': k = 0x17; sh = true; break;
        case ';': k = 0x57; break; case '+': k = 0x57; sh = true; break; case '"': k = 0x31; sh = true; break; case '#': k = 0x11; sh = true; break; case '$': k = 0x12; sh = true; break; case '%': k = 0x13; sh = true; break; case '&': k = 0x34; sh = true; break; case '(': k = 0x15; sh = true; break; case ')': k = 0x26; sh = true; break; case '!': k = 0x30; sh = true; break; case '?': k = 0x68; sh = true; break; case '<': k = 0x66; sh = true; break; case '>': k = 0x67; sh = true; break; case '@': k = 0x47; break; case '[': k = 0x38; break; case ']': k = 0x58; break; case '~': k = 0x18; sh = true; break; case '\\': k = 0x78; break; case '^': k = 0x18; break; case '_': k = 0x28; break; case '|': k = 0x78; sh = true; break; default: return false; }
    return true;
}
static u8 &ram(int a) { return d->rootp->bbc_machine__DOT__mem__DOT__ram0[a]; }
static std::string screen() {
    bool sh = d->model == 2 ? d->rootp->bbc_machine__DOT__acccon & 1 : false;       // the Master may show its shadow RAM
    std::string s; int st = (ram(0x350) | ram(0x351) << 8); if (st < 0x7C00 || st > 0x7FFF) st = 0x7C00;
    for (int r = 0; r < 25; r++) { std::string l; for (int c = 0; c < 40; c++) { int a = 0x7C00 + ((st - 0x7C00 + r * 40 + c) & 0x3FF); int v = (sh ? d->rootp->bbc_machine__DOT__mem__DOT__ram1[a] : ram(a)) & 0x7F; l += (v >= 32 && v < 127) ? (char)v : ' '; } while (!l.empty() && l.back() == ' ') l.pop_back(); s += l + "\n"; }
    return s;
}
static std::vector<u8> file(const std::string &n) { std::ifstream f(n, std::ios::binary); if (!f) { printf("no file %s\n", n.c_str()); exit(2); } return std::vector<u8>((std::istreambuf_iterator<char>(f)), {}); }
static void put(unsigned a, const std::vector<u8> &v) { memcpy(&ddr[a], v.data(), v.size()); }
int main(int argc, char **argv) {
    d = new Vbbc_machine; std::ifstream in(argv[1]); std::string l;
    d->model = 0; d->fdc = 2; d->links = 0xFF; d->c_rdy = 1; d->por = 1; d->adc0 = d->adc1 = d->adc2 = d->adc3 = 0x8000; d->user_in = 0xFF; d->user_cb = 3; d->fd_fast = 1; d->scsi_on = 0; d->ui_rst = 0; d->eval();
    std::vector<u8> fdimg[2]; std::string fdn[2];
    while (std::getline(in, l)) {
        std::istringstream s(l); std::string c; if (!(s >> c) || c[0] == '#') continue;
        do {
        if (c == "model") { int v; s >> v; d->model = v; } else if (c == "fdc") { int v; s >> v; d->fdc = v; } else if (c == "speed") { int v; s >> v; d->speed = v; } else if (c == "nula") { int v; s >> v; d->nula = v; }
        else if (c == "tube") { int v; s >> v; d->tube_on = v > 0; d->tube_fast = v > 1; } else if (c == "m5") { int v; s >> v; d->m5_on = v; } else if (c == "fdfast") { int v; s >> v; d->fd_fast = v; } else if (c == "tapefast") { int v; s >> v; d->tape_fast = v; }
        else if (c == "links") { s >> std::hex >> l; d->links = strtol(l.c_str(), 0, 16); s >> std::dec; } else if (c == "swram") { s >> l; d->swram = strtol(l.c_str(), 0, 16); }
        else if (c == "scsi") { int v; s >> v; d->scsi_on = v; }
        else if (c == "rom") { std::string b, f; s >> b >> f; auto v = file(f); unsigned a = b == "os" ? 0x1040000 : b == "tube" ? 0x1044000 : 0x1000000 + (unsigned)strtol(b.c_str(), 0, 10) * 0x4000; if (b == "tube" && v.size() == 2048) put(a + 2048, v); else put(a, v); if (v.size() == 8192) put(a + 8192, v); }
        else if (c == "mos") { std::string f; s >> f; auto v = file(f); put(0x1040000, std::vector<u8>(v.begin(), v.begin() + 0x4000)); put(0x1000000 + 9 * 0x4000, std::vector<u8>(v.begin() + 0x4000, v.begin() + 0x20000)); }
        else if (c == "fd") { int n; std::string f, g; s >> n >> f >> g; fdimg[n] = file(f); fdn[n] = f; memset(&ddr[0x1C00000 + n * 0x100000], 0, 0x100000); put(0x1C00000 + n * 0x100000, fdimg[n]); int gg = strtol(g.c_str(), 0, 16); if (n) d->geom1 = gg; else d->geom0 = gg; }
        else if (c == "hd") { int n; std::string f; s >> n >> f; hdimg[n] = file(f); hdname[n] = f; d->hd_present |= 1 << n; if (n == 0) d->hd_size0 = hdimg[n].size() / 512; else if (n == 1) d->hd_size1 = hdimg[n].size() / 512; }
        else if (c == "savehd") { int n; std::string f; s >> n >> f; std::ofstream o(f, std::ios::binary); o.write((char *)hdimg[n].data(), hdimg[n].size()); }
        else if (c == "savefd") { int n; std::string f; size_t z; s >> n >> f >> z; std::ofstream o(f, std::ios::binary); o.write((char *)&ddr[0x1C00000 + n * 0x100000], z); }
        else if (c == "tape") { std::string f; s >> f; put(0x1100000, file(f)); d->tape_play = 1; d->tape_seek_pos = 0; d->tape_seek = 1; tick(); d->tape_seek = 0; }
        else if (c == "por") { d->por = 1; for (int i = 0; i < 100; i++) tick(); d->por = 0; }
        else if (c == "brk") { d->brk = 1; for (int i = 0; i < 100000; i++) tick(); d->brk = 0; }
        else if (c == "boot") { key(0x00, true); d->brk = 1; for (int i = 0; i < 100000; i++) tick(); d->brk = 0; run(60); key(0x00, false); }
        else if (c == "run") { int n; s >> n; run(n); }
        else if (c == "key") { std::string k; int n; s >> k >> n; int kk = strtol(k.c_str(), 0, 16); key(kk, true); run(n); key(kk, false); run(3); }
        else if (c == "type") { std::string t; std::getline(s, t); t = t.substr(1); for (size_t i = 0; i < t.size(); i++) { u8 ch = t[i]; if (ch == '\\' && t[i + 1] == 'r') { ch = 13; i++; }
            long lim = cyc + 16000000; for (;;) { u8 en = ram(0x2E1), nx = en == 0xFF ? 0xE0 : en + 1; if (nx != ram(0x2D8)) { ram(0x300 + en) = ch; ram(0x2E1) = nx; ram(0x2CF) = 0; break; } tick(); if (cyc > lim) { printf("!! keyboard buffer stays full\n"); break; } } } 
            long lim = cyc + 16000000; while (ram(0x2D8) != ram(0x2E1) && cyc < lim) tick(); run(2); }
        else if (c == "keys") { std::string t; std::getline(s, t); t = t.substr(1); for (size_t i = 0; i < t.size(); i++) { char ch = t[i]; if (ch == '\\' && t[i + 1] == 'r') { ch = '\r'; i++; } int k; bool sh; if (!ck(ch, k, sh)) continue; if (sh) key(0, true); key(k, true); run(3); key(k, false); if (sh) key(0, false); run(3); } }
        else if (c == "shot") { std::string f; s >> f; FILE *o = fopen(f.c_str(), "wb"); fprintf(o, "P6 %d %d 255\n", W, H); for (int j = 0; j < H; j++) for (int i = 0; i < W; i++) { int p = shown[j][i]; u8 b[3] = {(u8)((p >> 11) * 255 / 31), (u8)(((p >> 5) & 63) * 255 / 63), (u8)((p & 31) * 255 / 31)}; fwrite(b, 1, 3, o); } fclose(o); }
        else if (c == "text") printf("%s", screen().c_str());
        else if (c == "expect") { std::string t; std::getline(s, t); t = t.substr(1); bool ok = screen().find(t) != std::string::npos; printf("%s expect \"%s\"\n", ok ? "PASS" : "FAIL", t.c_str()); if (!ok) { fails++; printf("%s", screen().c_str()); } }
        else if (c == "mem") { std::string a; int n; s >> a >> n; int aa = strtol(a.c_str(), 0, 16); for (int i = 0; i < n; i++) printf("%02X ", ram(aa + i)); printf("\n"); }
        else if (c == "expectmem") { std::string a, v; s >> a >> v; int aa = strtol(a.c_str(), 0, 16), vv = strtol(v.c_str(), 0, 16); bool ok = ram(aa) == vv; printf("%s mem %04X = %02X, want %02X\n", ok ? "PASS" : "FAIL", aa, ram(aa), vv); if (!ok) fails++; }
        else if (c == "dump") { std::string f; s >> f; std::ofstream o(f, std::ios::binary); for (int i = 0; i < 32768; i++) o.put(ram(i)); }
        else if (c == "load") { std::string f, a; s >> f >> a; auto v = file(f); int aa = strtol(a.c_str(), 0, 16); for (size_t i = 0; i < v.size(); i++) ram(aa + i) = v[i]; }
        else if (c == "wav") { std::string f; s >> f; wav = fopen(f.c_str(), "wb"); }
        else if (c == "stat") printf("cycles %ld frames %d ddr reads %ld ddr_err %d owe %d pc %04X ppc %04X lines %d\n", cyc, frames, misses, d->ddr_err, d->rootp->bbc_machine__DOT__owe, d->dbg_pc, d->dbg_ppc, frame_lines / (frames ? frames : 1));
        else if (c == "iolog") { s >> std::hex >> io_lo >> io_hi >> std::dec >> io_n; }
        else if (c == "until") { std::string a; s >> a; int aa = strtol(a.c_str(), 0, 16); long lim = cyc + 60000000; while (d->dbg_pc != aa && cyc < lim) tick(); if (cyc >= lim) printf("!! never at %04X\n", aa); }
        else if (c == "watch") { int n; std::string w; s >> n >> w; int hit = 0; for (int i = 0; i < n; i++) { run(1); std::string t = screen(); size_t k = t.find(w); if (k != std::string::npos && hit < 3) { hit++; printf("WATCH %s in frame %d\n%s", w.c_str(), frames, t.c_str()); } } printf("%s watch %s\n", hit ? "FAIL" : "PASS", w.c_str()); fails += hit != 0; }
        else if (c == "sdlog") s >> sdlog;
        else if (c == "trace") { long n; s >> n; tr_left = n; while (tr_left) tick(); }
        else { printf("?? %s\n", c.c_str()); return 2; }
        } while (s >> c);
        fflush(stdout);
    }
    if (wav) fclose(wav);
    return fails != 0;
}
