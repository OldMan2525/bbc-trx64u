// SPDX-License-Identifier: GPL-3.0-or-later
// Blank disk images: an Acorn DFS disk (80 tracks, one or two sides), an ADFS floppy (640 KB, "L") and an ADFS hard disk (the old map). Written for this project
// after the DFS catalogue and the ADFS old map as the BBC Microcomputer Advanced User Guide and the ADFS User Guide describe them.
#ifndef BBC_BLANK_H
#define BBC_BLANK_H
#include <stdint.h>

enum { NEW_SSD = 0, NEW_DSD = 1, NEW_ADL = 2, NEW_HD20 = 3, NEW_HD100 = 4, NEW_KINDS = 5 };
inline uint32_t blank_size(int k)
{
    static const uint32_t s[NEW_KINDS] = { 204800, 409600, 655360, 20971520, 104857600 };
    return s[k];
}
inline const char *blank_ext(int k)
{
    static const char *const e[NEW_KINDS] = { ".ssd", ".dsd", ".adl", ".dat", ".dat" };
    return e[k];
}
inline uint8_t adfs_sum(const uint8_t *p)               // over bytes 254 .. 0, the carry added in
{
    uint32_t c = 255;
    for (int i = 254; i >= 0; i--) {
        if (c > 255) {
            c = (c & 255) + 1;
        }
        c += p[i];
    }
    return (uint8_t)c;
}
inline void put24(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
}
// the bytes 0 .. n-1 of the image (n >= 5120 for DFS, 1792 for ADFS), the rest of the image is 0
inline void blank_head(int k, uint8_t *b, uint32_t n, uint16_t id)
{
    for (uint32_t i = 0; i < n; i++) {
        b[i] = 0;
    }
    if (k <= NEW_DSD) {
        for (int side = 0; side <= k; side++) {
            uint8_t *c = b + side * 2560 + 256;
            c[6] = 0x03;                                // 800 sectors, no start option
            c[7] = 0x20;
        }
        return;
    }
    const uint32_t sectors = blank_size(k) / 256;
    put24(b, 7);                                        // one free space: from sector 7
    put24(b + 0xFC, sectors);
    b[0xFF] = adfs_sum(b);
    uint8_t *m = b + 256;
    put24(m, sectors - 7);
    m[0xFB] = (uint8_t)id;
    m[0xFC] = (uint8_t)(id >> 8);
    m[0xFE] = 3;
    m[0xFF] = adfs_sum(m);
    uint8_t *d = b + 512;                               // the root directory: five sectors
    const char *hugo = "Hugo";
    for (int i = 0; i < 4; i++) {
        d[1 + i] = d[0x4FB + i] = (uint8_t)hugo[i];
    }
    d[0x4CC] = '$';
    d[0x4CD] = 13;
    put24(d + 0x4D6, 2);
    d[0x4D9] = '$';
    d[0x4DA] = 13;
}
#endif
