// SPDX-License-Identifier: GPL-3.0-or-later
// A UEF tape image (plain or gzip) into the word list rtl/bbc_serial.v plays. Written for this project after the UEF format description (chunks 0100, 0102, 0104,
// 0110, 0111, 0112, 0116) and RFC 1951 / 1952. No memory of its own besides Uef; the reader and the writer are the caller's, so it runs on the PC too (app/tests).
//   words: 0nbb the byte bb of n bits; 1nnn / 2nnn (nnn + 1) x 8 bit times of high tone / silence; F000 the end
#ifndef BBC_UEF_H
#define BBC_UEF_H
#include <stdint.h>

struct UefIo {
    int (*read)(void *who, uint32_t off, void *buf, int n);             // bytes read (0 at the end), < 0 error
    bool (*write)(void *who, uint32_t off, const void *buf, int n);
    void *who;
};
enum { UEF_OK = 0, UEF_READ = 1, UEF_FORMAT = 2, UEF_GZIP = 3, UEF_BIG = 4 };

struct Uef {
    UefIo io;
    uint32_t cap;                       // bytes the words may take
    uint32_t words, data;               // words written, tape bytes among them
    int err;
    // input
    uint8_t in[2048];
    uint32_t in_off;
    int in_n, in_p;
    uint32_t bitbuf;
    int bitcnt;
    // the window of the last 32 KB
    uint8_t win[32768];
    uint32_t wp;
    // the parser of the chunks
    uint8_t head[12];
    uint32_t hp;
    uint8_t ch[6];
    int chp;
    uint32_t id, len, pos;
    uint8_t arg[8];
    int fbits;
    // output
    uint8_t out[4096];
    int on;
};

inline int uef_getc(Uef *u)
{
    if (u->in_p >= u->in_n) {
        u->in_n = u->io.read(u->io.who, u->in_off, u->in, sizeof u->in);
        u->in_p = 0;
        if (u->in_n <= 0) {
            if (u->in_n < 0) {
                u->err = UEF_READ;
            }
            u->in_n = 0;
            return -1;
        }
        u->in_off += (uint32_t)u->in_n;
    }
    return u->in[u->in_p++];
}
inline void uef_flush(Uef *u)
{
    if (u->on && !u->err) {
        if (!u->io.write(u->io.who, u->words * 2 - (uint32_t)u->on, u->out, u->on)) {
            u->err = UEF_READ;
        }
        u->on = 0;
    }
}
inline void uef_word(Uef *u, uint32_t w)
{
    if (u->err) {
        return;
    }
    if (u->words * 2 + 32 > u->cap) {
        u->err = UEF_BIG;
        return;
    }
    u->out[u->on++] = (uint8_t)w;
    u->out[u->on++] = (uint8_t)(w >> 8);
    u->words++;
    if (u->on == (int)sizeof u->out) {
        uef_flush(u);
    }
}
inline void uef_span(Uef *u, uint32_t kind, uint32_t units)             // units of 8 bit times
{
    while (units) {
        const uint32_t n = units > 4096 ? 4096 : units;
        uef_word(u, kind | (n - 1));
        units -= n;
    }
}
inline void uef_data(Uef *u, uint8_t b, int bits)
{
    uef_word(u, (uint32_t)(bits & 15) << 8 | b);
    u->data++;
}
inline uint32_t uef_16(const uint8_t *p) { return p[0] | (uint32_t)p[1] << 8; }
inline uint32_t uef_secs(const uint8_t *p)                              // a little endian IEEE float of seconds -> units (150 a second), without the FPU
{
    const uint32_t v = uef_16(p) | uef_16(p + 2) << 16;
    const int e = (int)(v >> 23 & 255) - 127;
    if (v >> 31 || e < -10) {
        return 0;
    }
    if (e > 9) {
        return 150 * 600;
    }
    const uint64_t m = ((uint64_t)((v & 0x7FFFFF) | 0x800000) * 150) >> 13;     // x 2^10
    return (uint32_t)(e >= 0 ? (m << e) >> 10 : m >> (10 - e));
}
inline void uef_chunk_end(Uef *u)
{
    switch (u->id) {
    case 0x0110: uef_span(u, 0x1000, (uef_16(u->arg) + 8) / 16); break;             // cycles of 2400 Hz: 16 in a unit
    case 0x0111: uef_span(u, 0x1000, (uef_16(u->arg) + 8) / 16); uef_data(u, 0xAA, 10); uef_span(u, 0x1000, (uef_16(u->arg + 2) + 8) / 16); break;
    case 0x0112: uef_span(u, 0x2000, (uef_16(u->arg) + 15) / 16); break;
    case 0x0116: uef_span(u, 0x2000, uef_secs(u->arg)); break;
    default: break;
    }
}
inline void uef_byte(Uef *u, uint8_t b)
{
    if (u->hp < 12) {
        static const char sig[] = "UEF File!";
        if (u->hp < 10 && b != (uint8_t)sig[u->hp]) {
            u->err = UEF_FORMAT;
        }
        u->head[u->hp++] = b;
        return;
    }
    if (u->chp < 6) {
        u->ch[u->chp++] = b;
        if (u->chp < 6) {
            return;
        }
        u->id = uef_16(u->ch);
        u->len = uef_16(u->ch + 2) | uef_16(u->ch + 4) << 16;
        u->pos = 0;
        for (int i = 0; i < 8; i++) {
            u->arg[i] = 0;
        }
    } else {
        if (u->pos < 8) {
            u->arg[u->pos] = b;
        }
        if (u->id == 0x0100) {
            uef_data(u, b, 10);
        } else if (u->id == 0x0104) {
            if (u->pos == 2) {                                          // data bits, parity, stop bits (negative: the wave is one cycle longer)
                int stop = (int8_t)u->arg[2];
                stop = stop < 0 ? -stop : stop;
                u->fbits = 1 + u->arg[0] + (u->arg[1] != 'N' ? 1 : 0) + (stop ? stop : 1);
                u->fbits = u->fbits > 15 ? 15 : u->fbits;
            } else if (u->pos > 2) {
                uef_data(u, b, u->fbits);
            }
        }
        u->pos++;
    }
    if (u->chp == 6 && u->pos >= u->len) {
        uef_chunk_end(u);
        u->chp = 0;
    }
}
inline void uef_out(Uef *u, uint8_t b)
{
    u->win[u->wp++ & 32767] = b;
    uef_byte(u, b);
}
// ---- inflate
inline int uef_bits(Uef *u, int n)
{
    while (u->bitcnt < n) {
        const int c = uef_getc(u);
        if (c < 0) {
            u->err = u->err ? u->err : UEF_GZIP;
            return 0;
        }
        u->bitbuf |= (uint32_t)c << u->bitcnt;
        u->bitcnt += 8;
    }
    const int v = (int)(u->bitbuf & ((1u << n) - 1));
    u->bitbuf >>= n;
    u->bitcnt -= n;
    return v;
}
struct UefHuff {
    uint16_t count[16], symbol[288];
};
inline void uef_huff(UefHuff *h, const uint8_t *len, int n)
{
    uint16_t offs[16];
    for (int i = 0; i < 16; i++) {
        h->count[i] = 0;
    }
    for (int i = 0; i < n; i++) {
        h->count[len[i]]++;
    }
    offs[1] = 0;
    for (int i = 1; i < 15; i++) {
        offs[i + 1] = (uint16_t)(offs[i] + h->count[i]);
    }
    for (int i = 0; i < n; i++) {
        if (len[i]) {
            h->symbol[offs[len[i]]++] = (uint16_t)i;
        }
    }
    h->count[0] = 0;
}
inline int uef_sym(Uef *u, const UefHuff *h)
{
    int code = 0, first = 0, index = 0;
    for (int l = 1; l < 16 && !u->err; l++) {
        code |= uef_bits(u, 1);
        const int c = h->count[l];
        if (code - c < first) {
            return h->symbol[index + code - first];
        }
        index += c;
        first = (first + c) << 1;
        code <<= 1;
    }
    u->err = u->err ? u->err : UEF_GZIP;
    return -1;
}
inline void uef_codes(Uef *u, const UefHuff *lc, const UefHuff *dc)
{
    static const uint16_t lb[29] = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
    static const uint8_t le[29] = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
    static const uint16_t db[30] = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };
    static const uint8_t de[30] = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };
    while (!u->err) {
        int s = uef_sym(u, lc);
        if (s < 0 || s == 256) {
            return;
        }
        if (s < 256) {
            uef_out(u, (uint8_t)s);
            continue;
        }
        s -= 257;
        if (s > 28) {
            u->err = UEF_GZIP;
            return;
        }
        int n = lb[s] + uef_bits(u, le[s]);
        const int d = uef_sym(u, dc);
        if (d < 0 || d > 29) {
            u->err = u->err ? u->err : UEF_GZIP;
            return;
        }
        const uint32_t back = db[d] + (uint32_t)uef_bits(u, de[d]);
        if (back > u->wp) {
            u->err = UEF_GZIP;
        }
        while (n-- && !u->err) {
            uef_out(u, u->win[(u->wp - back) & 32767]);
        }
    }
}
inline void uef_inflate(Uef *u)
{
    static const uint8_t order[19] = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };
    static UefHuff lc, dc;
    static uint8_t len[320];
    int last = 0;
    while (!last && !u->err) {
        last = uef_bits(u, 1);
        const int type = uef_bits(u, 2);
        if (type == 0) {
            u->bitbuf = 0;
            u->bitcnt = 0;                                              // never more than 7 bits are left: the reader takes a byte only when it needs one
            int n = uef_bits(u, 8);
            n |= uef_bits(u, 8) << 8;
            uef_bits(u, 8);
            uef_bits(u, 8);
            while (n-- && !u->err) {
                uef_out(u, (uint8_t)uef_bits(u, 8));
            }
        } else if (type == 1) {
            for (int i = 0; i < 288; i++) {
                len[i] = i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8;
            }
            uef_huff(&lc, len, 288);
            for (int i = 0; i < 30; i++) {
                len[i] = 5;
            }
            uef_huff(&dc, len, 30);
            uef_codes(u, &lc, &dc);
        } else if (type == 2) {
            const int nl = uef_bits(u, 5) + 257, nd = uef_bits(u, 5) + 1, nc = uef_bits(u, 4) + 4;
            for (int i = 0; i < 19; i++) {
                len[order[i]] = i < nc ? (uint8_t)uef_bits(u, 3) : 0;
            }
            uef_huff(&lc, len, 19);
            for (int i = 0; i < nl + nd && !u->err;) {
                const int s = uef_sym(u, &lc);
                if (s < 0) {
                    return;
                }
                if (s < 16) {
                    len[i++] = (uint8_t)s;
                    continue;
                }
                int rep;
                uint8_t v = 0;
                if (s == 16) {
                    if (!i) {
                        u->err = UEF_GZIP;
                        return;
                    }
                    v = len[i - 1];
                    rep = 3 + uef_bits(u, 2);
                } else {
                    rep = s == 17 ? 3 + uef_bits(u, 3) : 11 + uef_bits(u, 7);
                }
                while (rep-- && i < nl + nd) {
                    len[i++] = v;
                }
            }
            static uint8_t dl[32];
            for (int i = 0; i < 32; i++) {
                dl[i] = i < nd ? len[nl + i] : 0;
            }
            uef_huff(&lc, len, nl > 288 ? 288 : nl);
            uef_huff(&dc, dl, nd > 30 ? 30 : nd);
            uef_codes(u, &lc, &dc);
        } else {
            u->err = UEF_GZIP;
        }
    }
}
// The whole file. UEF_OK: u->words words are written (the end word among them), u->data of them bytes of the tape.
inline int uef_convert(Uef *u, const UefIo &io, uint32_t cap)
{
    uint8_t *z = (uint8_t *)u;
    for (uint32_t i = 0; i < sizeof *u; i++) {
        z[i] = 0;
    }
    u->io = io;
    u->cap = cap;
    const int a = uef_getc(u), b = uef_getc(u);
    if (a == 0x1F && b == 0x8B) {
        uef_getc(u);                                                    // 8: deflate
        const int flg = uef_getc(u);
        for (int i = 0; i < 6; i++) {
            uef_getc(u);
        }
        if (flg & 4) {
            int n = uef_getc(u);
            n |= uef_getc(u) << 8;
            while (n-- > 0) {
                uef_getc(u);
            }
        }
        for (int k = 8; k <= 16; k <<= 1) {                             // the name, the comment
            if (flg & k) {
                while (uef_getc(u) > 0) {
                }
            }
        }
        if (flg & 2) {
            uef_getc(u);
            uef_getc(u);
        }
        uef_inflate(u);
    } else if (a >= 0 && b >= 0) {
        uef_byte(u, (uint8_t)a);
        uef_byte(u, (uint8_t)b);
        int c;
        while (!u->err && (c = uef_getc(u)) >= 0) {
            uef_byte(u, (uint8_t)c);
        }
    } else {
        u->err = u->err ? u->err : UEF_FORMAT;
    }
    if (!u->err && !u->data) {
        u->err = UEF_FORMAT;
    }
    if (!u->err) {
        do {
            uef_word(u, 0xF000);
        } while (u->words & 7);                                         // whole lines of 16 bytes
        uef_flush(u);
    }
    return u->err;
}
#endif
