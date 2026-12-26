// SPDX-License-Identifier: GPL-3.0-or-later
// bbc_cpu against SingleStepTests (one line per test, made by conv.py from the JSON files): registers, memory and every bus cycle.
//   tb_sst <0|1 cmos> <vector file>...
#include "Vbbc_cpu.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <map>
#include <fstream>
#include <sstream>
#include <string>
int main(int argc, char **argv) {
    Vbbc_cpu *d = new Vbbc_cpu; static unsigned char m[65536];
    int cm = atoi(argv[1]); long bad = 0, n = 0; int badf = 0;
    auto tick = [&] { d->clk = 1; d->eval(); d->clk = 0; d->eval(); };
    d->c02 = cm; d->irq_n = 1; d->nmi_n = 1; d->reset = 1; d->ce = 1; d->load = 0; d->clk = 0; d->eval(); tick(); d->reset = 0;
    for (int f = 2; f < argc; f++) {
        std::ifstream in(argv[f]); std::string l; int fb = 0; std::string fn = strrchr(argv[f], '/') + 1;
        if (cm ? (fn[1] == '7' || fn[1] == 'f' || fn == "5c.txt" || fn == "cb.txt" || fn == "db.txt") : fn[1] == '2' && !strchr("8ace", fn[0])) continue;   // not on the 65C12 (RMB .. BBS, 5C); KIL stops the 6502
        std::string first;
        while (std::getline(in, l)) {
            std::istringstream s(l); std::vector<int> v; int q; while (s >> q) v.push_back(q);
            size_t i = 0; int r0[6], r1[6]; for (int k = 0; k < 6; k++) r0[k] = v[i++];
            int c = v[i++]; memset(m, 0, sizeof m); while (c--) { m[v[i]] = v[i + 1]; i += 2; }
            for (int k = 0; k < 6; k++) r1[k] = v[i++];
            c = v[i++]; std::vector<std::pair<int,int>> fr; while (c--) { fr.push_back({v[i], v[i + 1]}); i += 2; }
            int nc = v[i++]; char why[200] = "";
            d->load_r = ((uint64_t)r0[0] << 40) | ((uint64_t)r0[1] << 32) | ((uint64_t)r0[2] << 24) | (r0[3] << 16) | (r0[4] << 8) | r0[5];
            d->load = 1; d->ce = 0; tick(); d->load = 0; d->ce = 1;
            for (int k = 0; k < nc; k++) {
                int a = v[i++], b = v[i++], w = v[i++];
                int got = d->we ? d->dout : m[d->addr], op3 = m[r0[0]];
                if (cm && (m[r0[0]] & 0x7F) == 0x69 && k == 2) ;        // ADC / SBC # in decimal mode: the vectors read a fixed address in the extra cycle
                else if (cm && k == 3 && (op3 == 0x9D || op3 == 0x99 || op3 == 0x9E || op3 == 0xDE || op3 == 0xFE)) ;   // STA, STZ, INC, DEC abs,X: the 65C12 reads the address itself
                else if (!why[0] && (d->addr != a || d->we != w || got != b)) snprintf(why, sizeof why, "cycle %d: %s %04X %02X, want %s %04X %02X", k, d->we ? "w" : "r", d->addr, got, w ? "w" : "r", a, b);
                if (d->we) m[d->addr] = d->dout;
                d->din = m[d->addr]; d->eval(); tick();
            }
            if (!why[0] && !d->sync) snprintf(why, sizeof why, "too long");
            uint64_t g = d->regs; int gr[6] = {(int)(g >> 40) & 0xFFFF, (int)(g >> 32) & 255, (int)(g >> 24) & 255, (int)(g >> 16) & 255, (int)(g >> 8) & 255, (int)g & 255};
            const char *nm[6] = {"pc", "s", "a", "x", "y", "p"};
            for (int k = 0; k < 6; k++) { int want = r1[k], have = gr[k]; if (k == 5) { want |= 0x30; have |= 0x30; } if (!why[0] && want != have) snprintf(why, sizeof why, "%s %02X want %02X (a %02X p %02X op %02X)", nm[k], have, want, r0[2], r0[5], m[(r0[0] + 1) & 0xFFFF]); }
            if (!why[0]) for (auto &p : fr) if (m[p.first] != p.second) { snprintf(why, sizeof why, "mem %04X", p.first); break; }
            n++; if (why[0]) { bad++; fb++; if (first.empty()) first = why; }
        }
        if (fb) { badf++; printf("%s: %d bad: %s\n", strrchr(argv[f], '/') + 1, fb, first.c_str()); }
    }
    printf("%s cmos=%d: %ld tests, %ld bad in %d opcodes\n", bad ? "FAIL" : "PASS", cm, n, bad, badf);
    return bad != 0;
}
