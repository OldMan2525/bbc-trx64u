// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vav_rgb.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
int main(int c, char **v) {
    FILE *f = fopen(v[1], "rb"); unsigned m; unsigned char lm[512]; std::vector<unsigned char> fb(720 * 540 * 2); if (!f || fread(&m, 4, 1, f) != 1 || fread(lm, 1, 512, f) != 512 || fread(fb.data(), 1, fb.size(), f) != fb.size()) return 2;
    bool s60 = atoi(v[3]) == 60; if (c > 4) m &= ~(1u << 18); else m |= 1u << 18; m &= 0x7FFFF;
    auto d = new Vav_rgb; d->r_mode = 1; d->r_std = s60 ? 2 : 1; d->r_ctrl = 1 | 1 << 1; d->r_w = 720; d->r_h = 540; d->r_stride = 1440; d->r_front = 0x01900000; d->eval();
    auto tick = [&] { d->clk = 1; d->cpu_clk = 1; d->ui_clk = 1; d->eval(); d->clk = 0; d->cpu_clk = 0; d->ui_clk = 0; d->eval(); };
    for (int i = 0; i < 512; i++) { d->lmap = 1u << 30 | i << 21 | lm[i] << 19 | m; tick(); } d->lmap = m;
    for (int i = 0; i < 9; i++) tick(); d->cfg_tgl = 1; d->front_tgl = 1; for (int i = 0; i < 9; i++) tick();
    int act = s60 ? 240 : 288, rq = 0, hs = 0, bad = 0; std::vector<std::vector<unsigned>> ln; std::vector<unsigned> cur;
    long n = 2004L * 263 * 4; int frame = 0; long lowcs = 0; (void)lowcs; std::vector<std::vector<unsigned>> pic; int line = 0; bool any = false;
    for (long t = 0; t < n; t++) {
        if (d->a_rq_tgl != rq) { rq = d->a_rq_tgl; unsigned a = (unsigned)d->a_rq_addr * 16, st = d->a_rq_stride; int w = d->a_rq_n, two = d->a_rq_two, pr = d->a_rq_pair;
            for (int k = 0; k <= two; k++) for (int i = 0; i < w; i++) { long o = (long)a + (long)k * st + i * 16 - 0x1900000; if (o < 0 || o + 16 > (long)fb.size()) { bad++; memset(&d->a_wd, 0, 16); } else memcpy(&d->a_wd, &fb[o], 16);
                d->a_wa = pr << 8 | i; d->a_we_a = !k; d->a_we_b = k; tick(); t++; if (d->x_de) cur.push_back(d->x_rgb); }
            d->a_we_a = d->a_we_b = 0; d->a_done_tgl = !d->a_done_tgl; }
        tick(); if (d->x_de) { cur.push_back(d->x_rgb); any = true; }
        if (d->x_hs && !hs) { line++; if (!cur.empty()) pic.push_back(cur); else if (any && !pic.empty() && pic.size() > 8) { if (++frame == 2) { ln = pic; break; } pic.clear(); any = false; } cur.clear(); }
        hs = d->x_hs;
    }
    printf("%s: %zu lines of %zu, reads outside the frame %d\n", v[1], ln.size(), ln.empty() ? 0 : ln[0].size(), bad); (void)act;
    FILE *o = fopen(v[2], "wb"); fprintf(o, "P6 720 %zu 255\n", ln.size() * 2); for (auto &l : ln) for (int r = 0; r < 2; r++) for (int x = 0; x < 720; x++) { unsigned p = l[x * 2 < (int)l.size() ? x * 2 : 0]; unsigned char q[3] = {(unsigned char)(p >> 16), (unsigned char)(p >> 8), (unsigned char)p}; fwrite(q, 1, 3, o); } fclose(o);
    return bad != 0;
}
