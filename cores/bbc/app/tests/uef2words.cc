// SPDX-License-Identifier: GPL-3.0-or-later
// app/lib/bbc_uef.h and bbc_blank.h on the PC: uef2words <in.uef> <out.bin>   (sim/sys/tb_sys.cpp's "tape"), uef2words -blank <kind 0-4> <out> (the first 5120 bytes, filled up)
#include "../lib/bbc_uef.h"
#include "../lib/bbc_blank.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
static FILE *fi; static std::vector<uint8_t> o;
int main(int c, char **v)
{
    if (c == 4 && !strcmp(v[1], "-blank")) { int k = atoi(v[2]); std::vector<uint8_t> b(blank_size(k)); blank_head(k, b.data(), 5120, 0x1234); FILE *f = fopen(v[3], "wb"); fwrite(b.data(), 1, b.size(), f); fclose(f); return 0; }
    if (c != 3 || !(fi = fopen(v[1], "rb"))) return 2;
    static Uef u; UefIo io = { [](void *, uint32_t off, void *b, int n) { fseek(fi, off, SEEK_SET); return (int)fread(b, 1, n, fi); }, [](void *, uint32_t off, const void *b, int n) { if (o.size() < off + n) o.resize(off + n); memcpy(&o[off], b, n); return true; }, 0 };
    int e = uef_convert(&u, io, 7 << 20); printf("error %d words %u data %u\n", e, u.words, u.data);
    FILE *f = fopen(v[2], "wb"); fwrite(o.data(), 1, o.size(), f); fclose(f); return e;
}
