// SPDX-License-Identifier: GPL-3.0-or-later
// The code of the BBC Micro core (the library `bbc` of app/sdk.toml, the hooks desc.toml names).
//   release hook    the ROMs of the chosen model are put into the DDR2 when a setting changed them, then the machine runs (RUN b0); init holds it
//   bbc.set         one setting: value = number of the setting * 16 + the index of its value (desc.toml: base)
//   bbc.own         a key of the stick setting "Own keys"
//   bbc.extra       an extra ROM socket's file changed: read again at the next reset
//   bbc.fd_mount    a floppy image: filled up to its whole size, mounted by the base (window.mount), its geometry written, on request started with SHIFT + BREAK
//   bbc.key         BREAK, with SHIFT, with CTRL
//   bbc.tape_*      a .uef into the DDR2 (bbc_uef.h), rewound, taken out
//   bbc.new_disk    a blank floppy or hard disk (bbc_blank.h), written in steps
//   bbc.cmos_defaults, bbc.poll: the Master's CMOS RAM and its file, the clock, the floppies' geometry, the SCSI adapter with a hard disk in it
// The images themselves are the base's: window.* / sectors.* and media.poll ([window_media], [sector_media] of desc.toml), as are the USB keyboard and mouse
// ([rawkeys], [mouse]) and the pads ([pad]). The helpers for texts, new images and the CMOS file are those of the author's Archimedes core.
#include <stddef.h>
#include <stdint.h>
#include "libapi.h"
#include "libfmt.h"
#include "core_hooks.h"
#include "drvtab.h"
#include "bbc_blank.h"
#include "bbc_uef.h"
#include "rommsg.h"

namespace {

const LibApi *g_api;

// ---- texts
void str_add(char *out, int cap, int *pos, const char *text)
{
    while (*text && *pos < cap - 1) {
        out[(*pos)++] = *text++;
    }
    out[*pos] = 0;
}
void str_num(char *out, int cap, int *pos, uint32_t v)
{
    char d[12];
    int n = 0;
    do {
        d[n++] = (char)('0' + v % 10);
        v /= 10;
    } while (v && n < 11);
    while (n && *pos < cap - 1) {
        out[(*pos)++] = d[--n];
    }
    out[*pos] = 0;
}
int str_len(const char *s)
{
    int n = 0;
    while (s[n]) {
        n++;
    }
    return n;
}
bool same_text(const char *a, const char *b)
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a == *b;
}
bool ends_with(const char *s, const char *ext)          // no regard to case; ext in lower case
{
    const int n = str_len(s), e = str_len(ext);
    for (int i = 0; i < e; i++) {
        const char c = n < e ? 0 : s[n - e + i];
        if ((char)(c >= 'A' && c <= 'Z' ? c | 32 : c) != ext[i]) {
            return false;
        }
    }
    return true;
}
const char *base_name(const char *p)
{
    const char *b = p;
    for (; *p; p++) {
        if (*p == '/') {
            b = p + 1;
        }
    }
    return b;
}
int answer(OpOut &o, int rc, const char *a, const char *b)
{
    if (o.msg && o.msglen > 0) {
        int p = 0;
        o.msg[0] = 0;
        str_add(o.msg, o.msglen, &p, a);
        str_add(o.msg, o.msglen, &p, b);
    }
    return rc;
}
void say(const char *a, const char *b)
{
    char line[240];
    int p = 0;
    str_add(line, sizeof line, &p, "bbc: ");
    str_add(line, sizeof line, &p, a);
    str_add(line, sizeof line, &p, b);
    if (g_api && g_api->log) {
        g_api->log(line);
    }
}
void notice(const char *a, const char *b, bool bad)
{
    char line[160];
    int p = 0;
    str_add(line, sizeof line, &p, a);
    str_add(line, sizeof line, &p, b);
    say(line, "");
    if (g_api->ctx && SVC_HAS(g_api->ctx, notice)) {
        g_api->ctx->notice(line, bad);
    }
}

// ---- registers
void wr(uint32_t addr, uint8_t v) { g_api->io->wr(addr - DRV_ident_ADDR, v); }
uint8_t rd(uint32_t addr) { return g_api->io->rd(addr - DRV_ident_ADDR); }
bool ready() { return g_api && g_api->io && g_api->fs && g_api->ctx; }

// ---- the settings (desc.toml: base = 16 * the number here)
enum { S_MODEL, S_DISK, S_SPEED, S_TUBE, S_SWRAM, S_DRIVES, S_TFAST, S_TSOUND, S_NULA, S_MODE, S_AUTO, S_PORTS, S_JOY1, S_JOY2, S_MOUSE, S_POSX, S_POSY, S_MMFS, S_WP, S_M5, S_FIT, S_COUNT };
uint8_t g_set[S_COUNT] = { 0, 0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 0, 1, 0, 0, 3, 3, 0, 0, 0, 0 };
bool g_dirty = true;                    // the ROMs in the DDR2 are not the ones of the settings
bool g_run;                             // the machine has its ROMs
uint8_t g_model;                        // the model whose ROMs are in: 0 B, 1 B+, 2 Master
uint8_t g_fdc;                          // the B's controller that has a ROM
bool g_tube;
bool g_scsi;

void write_opts()
{
    wr(DRV_bbc_opts_ADDR, (uint8_t)(g_set[S_SPEED] | (g_set[S_DRIVES] ? 0 : 4) | (g_set[S_TFAST] ? 0 : 8) | (g_set[S_TSOUND] ? 0x10 : 0) | (g_set[S_NULA] ? 0x20 : 0) | (g_set[S_M5] ? 0x40 : 0) | (g_set[S_TUBE] == 2 ? 0x80 : 0)));
}
bool stick_analogue(int v) { return v <= 1; }
void write_inp()
{
    wr(DRV_bbc_input_ADDR, (uint8_t)((g_set[S_PORTS] ? 1 : 0) | (stick_analogue(g_set[S_JOY1]) ? 2 : 0) | (stick_analogue(g_set[S_JOY2]) ? 4 : 0) | (g_set[S_MOUSE] ? 8 : 0) | (g_scsi ? 0x10 : 0)));
}
// up, down, left, right, fire as BBC keys {row, column}
const uint8_t stick_keys[][5] = {
    { 0, 0, 0, 0, 0 },                          // analogue alone
    { 0x48, 0x68, 0x61, 0x42, 0x49 },           // analogue, and Z X : / RETURN
    { 0x48, 0x68, 0x61, 0x42, 0x49 },           // Z X : / RETURN
    { 0x48, 0x68, 0x61, 0x42, 0x62 },           // Z X : / SPACE
    { 0x48, 0x68, 0x61, 0x42, 0x00 },           // Z X : / SHIFT
    { 0x39, 0x29, 0x19, 0x79, 0x62 },           // cursor keys, SPACE
    { 0x39, 0x29, 0x19, 0x79, 0x69 },           // cursor keys, COPY
    { 0x41, 0x61, 0x66, 0x67, 0x62 },           // A Z , . SPACE
    { 0x10, 0x41, 0x36, 0x37, 0x62 },           // Q A O P SPACE
    { 0x58, 0x68, 0x41, 0x51, 0x62 },           // A S ] / SPACE (Spy Hunter)
};
enum { STICKS = sizeof stick_keys / sizeof stick_keys[0], OWN = STICKS };
// "Own keys": the values of the five settings "Own key", b7 = a key (desc.toml has the names in this order)
const uint8_t own_codes[] = {
    0x00, 0xC1, 0xE4, 0xD2, 0xB2, 0xA2, 0xC3, 0xD3, 0xD4, 0xA5, 0xC5, 0xC6, 0xD6, 0xE5, 0xD5, 0xB6, 0xB7, 0x90, 0xB3, 0xD1, 
    0xA3, 0xB5, 0xE3, 0xA1, 0xC2, 0xC4, 0xE1, 0xA7, 0xB0, 0xB1, 0x91, 0x92, 0x93, 0xB4, 0xA4, 0x95, 0xA6, 0x97, 0x98, 0xF8, 
    0xC7, 0xB8, 0xA8, 0xC8, 0xD8, 0xD7, 0xE6, 0xE7, 0xE8, 0xE2, 0xC9, 0x80, 0x81, 0xE0, 0xC0, 0xF0, 0xD9, 0xE9, 0xB9, 0xA9, 
    0x99, 0xF9, 0xA0, 0xF1, 0xF2, 0xF3, 0x94, 0xF4, 0xF5, 0x96, 0xF6, 0xF7
};
enum { OWN_CODES = sizeof own_codes };
uint8_t g_own[5] = { 43, 48, 26, 24, 50 };      // : / Z X RETURN
void write_stick(uint32_t reg, int v)
{
    for (int i = 0; i < 5; i++) {
        wr(reg + (uint32_t)i, v == OWN ? own_codes[g_own[i]] : v > 0 && v < STICKS ? (uint8_t)(0x80 | stick_keys[v][i]) : (uint8_t)0);
    }
}
int g_sys;
void write_vmode() { wr(DRV_machine_vmode_ADDR, (uint8_t)((g_sys == 1 ? 1 : 0) | (g_set[S_FIT] ? 2 : 0))); }
void write_model()
{
    wr(DRV_bbc_model_ADDR, (uint8_t)(g_model | g_fdc << 2 | (g_tube ? 0x10 : 0)));
}
void apply(int s)
{
    switch (s) {
    case S_TUBE: case S_M5: case S_SPEED: case S_DRIVES: case S_TFAST: case S_TSOUND: case S_NULA: write_opts(); break;
    case S_MODE: wr(DRV_bbc_links_ADDR, g_set[S_MODE]); break;
    case S_JOY1: write_stick(DRV_bbc_jkey1_ADDR, g_set[S_JOY1]); write_inp(); break;
    case S_JOY2: write_stick(DRV_bbc_jkey2_ADDR, g_set[S_JOY2]); write_inp(); break;
    case S_PORTS: case S_MOUSE: write_inp(); break;
    case S_FIT: write_vmode(); break;
    case S_POSX: wr(DRV_bbc_posx_ADDR, (uint8_t)((g_set[S_POSX] - 3) * 8)); break;
    case S_POSY: wr(DRV_bbc_posy_ADDR, (uint8_t)((g_set[S_POSY] - 3) * 4)); break;
    default: break;
    }
}
int set_op(CoreCtx *, const OpArgs &a, OpOut &)
{
    const int s = a.iv[0] >> 4, v = a.iv[0] & 15;
    if (s >= S_COUNT || !g_api || !g_api->io) {
        return OPE_FAILED;
    }
    if (g_set[s] != v && (s == S_MODEL || s == S_DISK || s == S_TUBE || s == S_SWRAM || s == S_MMFS || s == S_M5)) {
        g_dirty = true;
    }
    g_set[s] = (uint8_t)v;
    apply(s);
    return OPE_OK;
}
int own_op(CoreCtx *, const OpArgs &a, OpOut &)
{
    const int d = a.iv[0] >> 7, v = a.iv[0] & 127;
    if (d >= 5 || v >= OWN_CODES || !g_api || !g_api->io) {
        return OPE_FAILED;
    }
    g_own[d] = (uint8_t)v;
    apply(S_JOY1);
    apply(S_JOY2);
    return OPE_OK;
}
const ArgSpec own_arg[] = { ARG_INT("value", 0, 5 * 128 - 1) };
const ArgSpec set_arg[] = { ARG_INT("value", 0, S_COUNT * 16 - 1) };

// "Video system": video_set_system only and the idle raster's bit; the host's System Mode stays PAL (sys_clk is the machine's clock)
void apply_system(int v)
{
    g_sys = v;
    if (g_api->board && g_api->board->video_set_system) {
        g_api->board->video_set_system(v == 1 ? 1 : 0);
    }
    write_vmode();
}
int set_system(CoreCtx *, const OpArgs &a, OpOut &)
{
    if (!g_api || !g_api->io) {
        return OPE_FAILED;
    }
    apply_system(a.iv[0]);
    return OPE_OK;
}
const ArgSpec sys_arg[] = { ARG_INT("value", 0, 1) };

// ---- ROMs. Offsets of the DDR2 window (0x01000000): the banks 0 to 15, the OS, the second processor's ROM
enum { BANK = 0x4000, W_OS = 0x40000, W_TUBE = 0x44000, CHUNK = 16384 };
uint8_t g_chunk[CHUNK];                 // the working buffer of everything below
char g_roms[200];                       // the roms folder

bool rom_path(const char *name, char *out, int cap)
{
    int p = 0;
    out[0] = 0;
    str_add(out, cap, &p, g_roms);
    str_add(out, cap, &p, "/");
    str_add(out, cap, &p, name);
    uint64_t size;
    bool dir;
    return g_api->fs->stat(out, &size, &dir) && !dir;
}
// the first of the names (separated by '|') the folder has
bool rom_find(const char *names, char *out, int cap)
{
    char one[32];
    while (*names) {
        int n = 0;
        while (*names && *names != '|') {
            if (n < (int)sizeof one - 1) {
                one[n++] = *names;
            }
            names++;
        }
        one[n] = 0;
        if (*names) {
            names++;
        }
        if (rom_path(one, out, cap)) {
            return true;
        }
    }
    return false;
}
void fill_bank(uint32_t off, uint8_t v)
{
    for (int i = 0; i < CHUNK; i++) {
        g_chunk[i] = v;
    }
    g_api->io->ddr_write(off, g_chunk, CHUNK);
}
// a file of 2, 4, 8 or 16 KB, repeated to 16 KB
bool put_rom(const char *path, uint32_t off)
{
    const int n = g_api->fs->load(path, g_chunk, CHUNK);
    if (n != CHUNK && n != CHUNK / 2 && n != CHUNK / 4 && n != CHUNK / 8) {
        notice("Not a ROM of 2 to 16 KB: ", base_name(path), true);
        return false;
    }
    for (int i = n; i < CHUNK; i++) {
        g_chunk[i] = g_chunk[i - n];
    }
    g_api->io->ddr_write(off, g_chunk, CHUNK);
    say("ROM ", path);
    return true;
}
bool put_named(const char *names, uint32_t off)
{
    char path[260];
    return rom_find(names, path, sizeof path) && put_rom(path, off);
}
// the Master's 128 KB: the OS, then the banks 9 to 15
bool put_mos(const char *path)
{
    SvcFile *f = g_api->fs->open(path, false);
    if (!f) {
        return false;
    }
    bool ok = g_api->fs->fsize(f) == 0x20000;
    for (uint32_t i = 0; i < 8 && ok; i++) {
        ok = g_api->fs->read(f, i * CHUNK, g_chunk, CHUNK);
        if (ok) {
            g_api->io->ddr_write(i ? (8 + i) * BANK : (uint32_t)W_OS, g_chunk, CHUNK);
        }
    }
    g_api->fs->close(f);
    if (!ok) {
        notice("Not a Master ROM of 128 KB: ", base_name(path), true);
    }
    return ok;
}
const char N_OS[] = "os12.rom|os120.rom|os1.2.rom|os.rom", N_BASIC[] = "basic2.rom|basic.rom", N_BPOS[] = "bpos.rom", N_MOS[] = "mos320.rom|mos3.20.rom|mos3.20|mos350.rom";
const char N_1770[] = "dfs1770.rom|dfs226.rom", N_8271[] = "dfs8271.rom|dfs.rom|dfs12.rom|dfs09.rom", N_BPDFS[] = "bpdfs.rom|dfs1770.rom|dfs226.rom";
const char *const EXTRA_KEY[4] = { "Extra ROM 1", "Extra ROM 2", "Extra ROM 3", "Extra ROM 4" };
const char *const MODEL_NAME[3] = { "Model B", "Model B+", "Master 128" };

bool model_has(int m)
{
    char p[260];
    return m == 2 ? rom_find(N_MOS, p, sizeof p) : rom_find(m ? N_BPOS : N_OS, p, sizeof p) && rom_find(N_BASIC, p, sizeof p);
}
// the machine is held (RUN b0 = 0)
bool load_roms()
{
    g_run = false;
    if (!g_api->ctx->core_folder("roms", g_roms, sizeof g_roms)) {
        say("no core folder (not started from a .cor): no ROMs", "");
        return false;
    }
    int m = g_set[S_MODEL];
    if (!model_has(m)) {
        static const uint8_t order[3] = { 0, 2, 1 };
        int k = 0;
        while (k < 3 && !model_has(order[k])) {
            k++;
        }
        if (k == 3) {
            notice(m == 2 ? "No ROMs: put mos320.rom into " : m ? "No ROMs: put bpos.rom and basic2.rom into " : "No ROMs: put os12.rom and basic2.rom into ", g_roms, true);
            rommsg_want(g_api, "The BBC needs the ROMs of one model. Master 128: mos320.rom. Model B: os12.rom and basic2.rom. Model B+: bpos.rom and basic2.rom. "
                               "Copy them into ", g_roms, ", then choose Restart Core in the menu.");
            return false;
        }
        notice("ROMs missing, starting another model instead of the ", MODEL_NAME[m], true);
        m = order[k];
    }
    char path[260];
    for (uint32_t b = 0; b < 16; b++) {
        fill_bank(b * BANK, 0);
    }
    uint16_t ram = g_set[S_SWRAM] ? 0x00F0 : 0;
    int sock = 3;                                       // the next free socket, downwards
    g_fdc = 0;
    if (m == 2) {
        if (!rom_find(N_MOS, path, sizeof path) || !put_mos(path)) {
            return false;
        }
        if (g_set[S_MMFS] && put_named("mammfs.rom", 8 * BANK)) {
            ram |= 1 << 8;
        }
    } else {
        if (!put_named(m ? N_BPOS : N_OS, W_OS) || !put_named(N_BASIC, 15 * BANK)) {
            return false;
        }
        const bool mm = g_set[S_MMFS] != 0;
        const uint32_t dfs = mm ? 13 : 14;              // the card's ROM stands above the DFS: it is the filing system of a BREAK
        if (mm && put_named("mmfs.rom|swmmfs.rom", 14 * BANK)) {
            ram |= 1 << 14;                             // its workspace may be in its own bank
        } else if (mm) {
            notice("SD card: no mmfs.rom in ", g_roms, true);
        }
        if (m == 1) {
            put_named(N_BPDFS, dfs * BANK);
            put_named("adfs130.rom|adfs.rom", 12 * BANK);
        } else if (g_set[S_DISK] != 2) {
            const bool want8271 = g_set[S_DISK] == 1;
            if (put_named(want8271 ? N_8271 : N_1770, dfs * BANK)) {
                g_fdc = want8271 ? 1 : 2;
            } else if (put_named(want8271 ? N_1770 : N_8271, dfs * BANK)) {
                g_fdc = want8271 ? 2 : 1;               // the other controller, whose ROM is there
            } else {
                notice("No disks: no dfs1770.rom or dfs8271.rom in ", g_roms, true);
            }
            if (g_fdc == 2) {
                put_named("adfs130.rom|adfs.rom", 12 * BANK);
            }
        }
    }
    for (int i = 0; i < 4; i++) {                       // the person's own choice
        const char *t = g_api->settings ? g_api->settings->cfg_text(EXTRA_KEY[i]) : "";
        if (t && t[0]) {
            int p = 0;
            path[0] = 0;
            str_add(path, sizeof path, &p, t);
            if (put_rom(path, (uint32_t)sock * BANK)) {
                sock--;
            }
        }
    }
    if (g_set[S_M5] && sock >= 0 && put_named("ample.rom", (uint32_t)sock * BANK)) {
        sock--;                                         // AMPLE, the Music 5000's language
    }
    g_tube = false;
    if (g_set[S_TUBE]) {
        if (rom_find("tube65c102.rom|65c102tube.rom|tube6502.rom|6502tube.rom", path, sizeof path)) {
            const int n = g_api->fs->load(path, g_chunk, 4096);
            if (n == 2048 || n == 4096) {
                for (int i = n; i < 4096; i++) {
                    g_chunk[i] = g_chunk[i - n];
                }
                g_api->io->ddr_write(W_TUBE, g_chunk, 4096);
                g_tube = true;
            }
        }
        if (!g_tube) {
            notice("No second processor: no tube65c102.rom in ", g_roms, true);
        }
    }
    g_model = (uint8_t)m;
    wr(DRV_bbc_swram_ADDR, (uint8_t)ram);
    wr(DRV_bbc_swram_ADDR + 1, (uint8_t)(ram >> 8));
    write_model();
    g_dirty = false;
    g_run = true;
    say("model ", MODEL_NAME[m]);
    return true;
}
int extra_op(CoreCtx *, const OpArgs &, OpOut &)
{
    g_dirty = true;                                     // load_roms reads the settings' texts
    return OPE_OK;
}
const ArgSpec path_arg[] = { ARG_STRING("path", 255) };

// ---- the Master's CMOS RAM and clock (rtl/bbc_rtc.v): registers 0 to 9 the time, BCD; 14 to 63 the RAM, one file <core folder>/saves/cmos.bin of 64 bytes
enum { CMOS_N = 64, CMOS_1 = 14 };
const uint8_t cmos_default[CMOS_N] = {                  // MODE 7, DFS and BASIC; the values of jsbeeb's src/cmos.js (GPL-3.0)
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFE, 0, 0xEB, 0, 0xC9, 0xFF, 0xFF, 0x12, 0, 0x17, 0xC8, 0x1E, 0x05, 0, 0x35, 0xA6,
};
uint8_t g_cmos[CMOS_N];
char g_cmos_path[240];
uint8_t g_cnt, g_cnt_seen, g_sec = 0xFF;
bool g_cmos_in;

void cmos_wr(int a, uint8_t v)
{
    wr(DRV_cmos_addr_ADDR, (uint8_t)a);
    wr(DRV_cmos_data_ADDR, v);
    g_api->sys->delay_us(1);                            // the byte crosses into the machine's clock
}
uint8_t cmos_rd(int a)
{
    wr(DRV_cmos_addr_ADDR, (uint8_t)a);
    g_api->sys->delay_us(1);
    return rd(DRV_cmos_data_ADDR);
}
uint8_t bcd(int v) { return (uint8_t)((v / 10) << 4 | v % 10); }
void clock_write()
{
    uint8_t t[6];                                       // year - 2000, month, day, hour, minute, second
    if (!SVC_HAS(g_api->sys, wall_time) || !g_api->sys->wall_time(t) || t[5] == g_sec) {
        return;
    }
    g_sec = t[5];
    static const uint8_t md[12] = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
    const int m = t[1] >= 1 && t[1] <= 12 ? t[1] : 1, y = 2000 + t[0] - (m < 3);
    cmos_wr(0, bcd(t[5]));
    cmos_wr(2, bcd(t[4]));
    cmos_wr(4, bcd(t[3]));
    cmos_wr(6, (uint8_t)((y + y / 4 - y / 100 + y / 400 + md[m - 1] + t[2]) % 7 + 1));     // 1 = Sunday
    cmos_wr(7, bcd(t[2]));
    cmos_wr(8, bcd(m));
    cmos_wr(9, bcd(t[0] % 100));
}
void cmos_load(bool defaults)
{
    int p = 0;
    char dir[200];
    g_cmos_path[0] = 0;
    if (g_api->ctx->core_folder("saves", dir, sizeof dir)) {
        str_add(g_cmos_path, sizeof g_cmos_path, &p, dir);
        str_add(g_cmos_path, sizeof g_cmos_path, &p, "/cmos.bin");
    }
    if (defaults || !g_cmos_path[0] || g_api->fs->load(g_cmos_path, g_cmos, CMOS_N) != CMOS_N) {
        for (int a = 0; a < CMOS_N; a++) {
            g_cmos[a] = cmos_default[a];
        }
        if (defaults && g_cmos_path[0]) {
            g_api->fs->save(g_cmos_path, g_cmos, CMOS_N);
        }
    }
    for (int a = CMOS_1; a < CMOS_N; a++) {
        cmos_wr(a, g_cmos[a]);
    }
    g_cnt = g_cnt_seen = rd(DRV_cmos_cnt_ADDR);
    g_cmos_in = true;
}
void cmos_save()
{
    bool same = true;
    g_cnt = g_cnt_seen = rd(DRV_cmos_cnt_ADDR);
    for (int a = CMOS_1; a < CMOS_N; a++) {
        const uint8_t v = cmos_rd(a);
        same = same && v == g_cmos[a];
        g_cmos[a] = v;
    }
    if (!same && g_cmos_path[0]) {
        say(g_api->fs->save(g_cmos_path, g_cmos, CMOS_N) ? "CMOS RAM saved to " : "CMOS RAM could not be saved to ", g_cmos_path);
    }
}
int cmos_defaults(CoreCtx *, const OpArgs &, OpOut &o)
{
    if (!ready()) {
        return OPE_FAILED;
    }
    cmos_load(true);
    wr(DRV_bbc_cmd_ADDR, 8);                            // as after the power switch: the MOS reads them
    return answer(o, OPE_OK, "The CMOS RAM has its default values.", "");
}

// ---- floppies: what is in the slot, its geometry (rtl/bbc_fdcore.v: b1 write protected, b2 double sided, b3 double density, b4 80 tracks, b6:5 0 = 10, 1 = 16 sectors)
char g_media[6][48];
bool media_path(const char *slot, char *out, int cap)
{
    char spec[260];
    out[0] = 0;
    if (!g_api || !g_api->ctx || !SVC_HAS(g_api->ctx, media_source) || !g_api->ctx->media_source(slot, spec, sizeof spec)) {
        return false;
    }
    const char *s = spec;
    while (*s && *s != '/') {
        s++;
    }
    int p = 0;
    str_add(out, cap, &p, *s ? s : spec);
    return out[0] != 0;
}
const char *media_name(const char *slot, int ix)
{
    char path[260];
    if (!media_path(slot, path, sizeof path)) {
        return nullptr;
    }
    int p = 0;
    str_add(g_media[ix], sizeof g_media[ix], &p, base_name(path));
    return g_media[ix];
}
const char *fd0(CoreCtx *) { return media_name("FD0", 0); }
const char *fd1(CoreCtx *) { return media_name("FD1", 1); }
const char *hd0(CoreCtx *) { return media_name("HD0", 2); }
const char *hd1(CoreCtx *) { return media_name("HD1", 3); }
const char *sdc(CoreCtx *) { return media_name("HD2", 4); }

enum { FULL_MAX = 655360 };
// The geometry of an image by its name, its size and the DFS catalogue (cat: bytes 256-263), and the bytes of a whole one
uint8_t disk_geom(const char *path, uint32_t size, const uint8_t *cat, uint32_t *full)
{
    if (ends_with(path, ".adl") || ends_with(path, ".adf") || ends_with(path, ".adm") || ends_with(path, ".ads")) {
        const bool l = ends_with(path, ".adl") || size > 327680, s = !l && (ends_with(path, ".ads") || size <= 163840) && !ends_with(path, ".adm");
        *full = l ? 655360 : s ? 163840 : 327680;
        return (uint8_t)(0x28 | (l ? 0x14 : s ? 0 : 0x10));
    }
    const bool ds = ends_with(path, ".dsd");
    const uint32_t sectors = (uint32_t)(cat[6] & 3) << 8 | cat[7], one = 102400u << (ds ? 1 : 0);
    const bool t80 = size > one || sectors != 400;
    *full = one << (t80 ? 1 : 0);
    return (uint8_t)((ds ? 4 : 0) | (t80 ? 0x10 : 0));
}
char g_geom_of[2][200];                 // the image whose geometry is written
void geometry(int d, bool force)
{
    const uint32_t reg = DRV_floppy_geom0_ADDR + (uint32_t)d * 0x10;
    char path[260];
    if (!media_path(d ? "FD1" : "FD0", path, sizeof path)) {
        g_geom_of[d][0] = 0;
        return;
    }
    path[sizeof g_geom_of[d] - 1] = 0;
    if (!force && same_text(path, g_geom_of[d])) {
        return;
    }
    uint64_t size = 0;
    bool dir = false;
    uint8_t cat[8] = { 0 };
    uint32_t full;
    g_api->fs->stat(path, &size, &dir);
    g_api->io->ddr_read(0xC00000 + (uint32_t)d * 0x100000 + 256, cat, 8);
    wr(reg, (uint8_t)(disk_geom(path, (uint32_t)size, cat, &full) | (g_set[S_WP] ? 2 : 0)));
    int p = 0;
    str_add(g_geom_of[d], sizeof g_geom_of[d], &p, path);
}
// Images often end after their last file. The base writes back only what the file has, so what the machine writes behind the end would be lost: such a file is made
// whole (zeros at its end) before it is mounted, unless the disks are write protected.
void fill_up(const char *path)
{
    if (g_set[S_WP]) {
        return;
    }
    uint8_t cat[8] = { 0 };
    SvcFile *f = g_api->fs->open(path, true);
    if (!f) {
        return;
    }
    uint32_t size = (uint32_t)g_api->fs->fsize(f), full;
    if (size >= 512 && g_api->fs->writable(f) && g_api->fs->read(f, 256, cat, 8)) {
        disk_geom(path, size, cat, &full);
        for (int i = 0; i < CHUNK; i++) {
            g_chunk[i] = 0;
        }
        bool ok = true;
        const uint32_t was = size;
        while (ok && size < full) {
            const uint32_t n = full - size < CHUNK ? full - size : (uint32_t)CHUNK;
            ok = g_api->fs->write(f, size, g_chunk, n);
            size += n;
        }
        if (size != was) {
            g_api->fs->sync(f);
            say(ok ? "filled up to a whole disk: " : "could not be filled up: ", path);
        }
    }
    g_api->fs->close(f);
}
int fd_mount(CoreCtx *, const OpArgs &a, OpOut &o)
{
    if (!ready() || !g_api->ops) {
        return OPE_FAILED;
    }
    const int d = a.iv[1];
    fill_up(a.s(0));
    const OpIn in[2] = { in_str("path", a.s(0)), in_int("slot", d) };
    static OpResult r;
    const int rc = g_api->ops->call("window.mount", in, 2, &r);
    if (rc) {
        return answer(o, rc, r.msg, "");
    }
    geometry(d, true);
    if (a.iv[2]) {
        wr(DRV_bbc_cmd_ADDR, 2);                        // SHIFT + BREAK
    }
    return OPE_OK;
}
const ArgSpec mount_args[] = { ARG_PATH("path"), ARG_INT("slot", 0, 1), ARG_INT("boot", 0, 1) };

int key_op(CoreCtx *, const OpArgs &a, OpOut &)
{
    if (!g_api || !g_api->io) {
        return OPE_FAILED;
    }
    wr(DRV_bbc_cmd_ADDR, (uint8_t)a.iv[0]);
    return OPE_OK;
}
const ArgSpec key_arg[] = { ARG_INT("value", 1, 15) };

// ---- the cassette
enum { W_TAPE = 0x100000, TAPE_MAX = 0x700000 };
char g_tape[240];                       // the image, "" = none
Uef g_uef;
int tape_read(void *who, uint32_t off, void *b, int n)
{
    SvcFile *f = (SvcFile *)who;
    const uint32_t size = (uint32_t)g_api->fs->fsize(f);
    if (off >= size) {
        return 0;
    }
    n = size - off < (uint32_t)n ? (int)(size - off) : n;
    return g_api->fs->read(f, off, b, (uint32_t)n) ? n : -1;
}
bool tape_write(void *, uint32_t off, const void *b, int n)
{
    g_api->io->ddr_write(W_TAPE + off, b, (uint32_t)n);
    return true;
}
void tape_seek0()
{
    for (uint32_t i = 0; i < 4; i++) {
        wr(DRV_tape_seek_ADDR + i, 0);
    }
}
int tape_in(const char *path, char *msg, int len)
{
    static const char *const why[] = { "", "the file could not be read", "not a UEF tape with data on it", "the gzip data is damaged", "the tape is too long" };
    SvcFile *f = g_api->fs->open(path, false);
    wr(DRV_tape_ctl_ADDR, 0);
    g_tape[0] = 0;
    const int e = f ? uef_convert(&g_uef, UefIo{ tape_read, tape_write, f }, TAPE_MAX) : (int)UEF_READ;
    if (f) {
        g_api->fs->close(f);
    }
    int p = 0;
    if (e) {
        str_add(msg, len, &p, base_name(path));
        str_add(msg, len, &p, ": ");
        str_add(msg, len, &p, why[e]);
        return 1;
    }
    str_add(g_tape, sizeof g_tape, &p, path);
    tape_seek0();
    wr(DRV_tape_ctl_ADDR, 1);                           // the BBC's motor relay does the rest
    return 0;
}
int tape_insert(CoreCtx *, const OpArgs &a, OpOut &o)
{
    if (!ready()) {
        return OPE_FAILED;
    }
    if (tape_in(a.s(0), o.msg, o.msglen)) {
        return OPE_FAILED;
    }
    g_api->ctx->mount_notify("Tape");
    return answer(o, OPE_OK, "On the BBC: *TAPE, then CHAIN\"\"", "");
}
int tape_rewind(CoreCtx *, const OpArgs &, OpOut &)
{
    if (ready()) {
        tape_seek0();
    }
    return OPE_OK;
}
int slot_eject(int, char *, int)
{
    if (ready()) {
        wr(DRV_tape_ctl_ADDR, 0);
        g_tape[0] = 0;
    }
    return 0;
}
int tape_eject(CoreCtx *, const OpArgs &, OpOut &)
{
    slot_eject(0, nullptr, 0);
    if (ready()) {
        g_api->ctx->mount_notify("Tape");
    }
    return OPE_OK;
}
int slot_spec(int, char *b, int n)
{
    int p = 0;
    b[0] = 0;
    if (str_len(g_tape) >= n) {
        return -1;
    }
    str_add(b, n, &p, g_tape);
    return p;
}
int slot_mount(int, const char *spec, char *msg, int len) { return ready() ? tape_in(spec, msg, len) : 1; }
const char *tape_name(CoreCtx *)
{
    if (!g_tape[0]) {
        return nullptr;
    }
    int p = 0;
    str_add(g_media[5], sizeof g_media[5], &p, base_name(g_tape));
    return g_media[5];
}

// ---- blank disk images: a file made longer 16 MB at a time, then its catalogue or map; the menu calls again while `more`
struct NewDisk {
    SvcFile *f;
    char path[260], key[270];
    int what;
    uint32_t at;
};
NewDisk g_new;
void new_drop(bool erase)
{
    if (g_new.f) {
        g_api->fs->close(g_new.f);
        g_new.f = nullptr;
        if (erase) {
            g_api->fs->remove(g_new.path);
        }
    }
}
int new_disk(CoreCtx *, const OpArgs &a, OpOut &o)
{
    if (!ready()) {
        return OPE_FAILED;
    }
    const char *name = a.s(0) ? a.s(0) : "";
    const int what = a.iv[1];
    const uint32_t cap = blank_size(what);
    char key[270];
    int p = 0;
    str_num(key, sizeof key, &p, (uint32_t)what);
    str_add(key, sizeof key, &p, name);
    const bool stepped = g_api->ctx->job_step(), cancel = g_api->ctx->job_cancelled();
    const bool going = g_new.f && stepped && same_text(key, g_new.key);
    if (going && cancel) {
        new_drop(true);
        return answer(o, OPE_OK, "Cancelled: nothing was written.", "");
    }
    if (!going) {
        new_drop(true);
        bool slash = false;
        for (const char *q = name; *q; q++) {
            slash = slash || *q == '/';
        }
        p = 0;
        g_new.path[0] = 0;
        if (slash) {
            str_add(g_new.path, sizeof g_new.path, &p, name);
            if (!ends_with(name, blank_ext(what))) {
                str_add(g_new.path, sizeof g_new.path, &p, blank_ext(what));
            }
        } else if (!g_api->ctx->target_path(name[0] ? name : "blank", blank_ext(what), g_new.path, sizeof g_new.path)) {
            return answer(o, OPE_FAILED, "No medium to write the image to.", "");
        }
        uint64_t size;
        bool dir;
        if (g_api->fs->stat(g_new.path, &size, &dir)) {
            return answer(o, OPE_FAILED, "Exists already, not overwritten: ", g_new.path);
        }
        for (int i = 0; i < 512; i++) {
            g_chunk[i] = 0;
        }
        if (!g_api->fs->save(g_new.path, g_chunk, 512) || !(g_new.f = g_api->fs->open(g_new.path, true))) {
            g_api->fs->remove(g_new.path);
            return answer(o, OPE_FAILED, "Cannot write (read-only medium, full, or not allowed): ", g_new.path);
        }
        p = 0;
        str_add(g_new.key, sizeof g_new.key, &p, key);
        g_new.what = what;
        g_new.at = 512;
    }
    const bool floppy = what <= NEW_ADL;
    while (g_new.at < cap) {
        for (int i = 0; i < CHUNK; i++) {
            g_chunk[i] = 0;
        }
        uint32_t to, n;
        if (floppy) {                                   // every byte: old contents of the stick would be formatted sectors
            n = cap - g_new.at < CHUNK ? cap - g_new.at : (uint32_t)CHUNK;
            to = g_new.at + n;
        } else {
            to = cap - g_new.at < 0x1000000 ? cap : g_new.at + 0x1000000;
            n = 512;
        }
        if (!g_api->fs->write(g_new.f, to - n, g_chunk, n) || g_api->fs->fsize(g_new.f) != to) {
            new_drop(true);
            return answer(o, OPE_FAILED, "The medium is full; nothing was written: ", g_new.path);
        }
        g_new.at = to;
        if (stepped && !floppy && to < cap) {
            g_api->ctx->job_progress((int)(to / (cap / 100 + 1)), g_new.path);
            o.more = true;
            return OPE_OK;
        }
    }
    blank_head(what, g_chunk, 5120, (uint16_t)(g_api->sys->ms ? g_api->sys->ms() : 0x4242));
    if (!g_api->fs->write(g_new.f, 0, g_chunk, 5120) || !g_api->fs->sync(g_new.f)) {
        new_drop(true);
        return answer(o, OPE_FAILED, "The image could not be written: ", g_new.path);
    }
    new_drop(false);
    g_api->ctx->job_progress(100, g_new.path);
    return answer(o, OPE_OK, "Created ", g_new.path);
}
const ArgSpec new_args[] = { ARG_STRING("path", 255), ARG_INT("size", 0, NEW_KINDS - 1) };
char g_suggest[16];
const char *suggest(const char *ext)                    // the free name the prompt starts with
{
    const char *dir = g_api && g_api->ctx ? g_api->ctx->media_dir() : "";
    for (uint32_t n = 1; n < 100; n++) {
        int p = 0;
        str_add(g_suggest, sizeof g_suggest, &p, "blank");
        if (n > 1) {
            str_num(g_suggest, sizeof g_suggest, &p, n);
        }
        char path[260];
        uint64_t size;
        bool is_dir;
        p = 0;
        path[0] = 0;
        str_add(path, sizeof path, &p, dir ? dir : "");
        if (p && path[p - 1] != '/') {
            str_add(path, sizeof path, &p, "/");
        }
        str_add(path, sizeof path, &p, g_suggest);
        str_add(path, sizeof path, &p, ext);
        if (!dir || !dir[0] || !g_api->fs->stat(path, &size, &is_dir)) {
            break;
        }
    }
    return g_suggest;
}
const char *new_ssd(CoreCtx *) { return suggest(".ssd"); }
const char *new_dsd(CoreCtx *) { return suggest(".dsd"); }
const char *new_adl(CoreCtx *) { return suggest(".adl"); }
const char *new_hd(CoreCtx *) { return suggest(".dat"); }

// ---- ten times a second
int poll(CoreCtx *, const OpArgs &, OpOut &)
{
    rommsg_poll();
    if (!ready()) {
        return OPE_OK;
    }
    geometry(0, false);
    geometry(1, false);
    const bool hd = hd0(nullptr) || hd1(nullptr);
    if (hd != g_scsi) {
        g_scsi = hd;
        write_inp();
    }
    if (!g_cmos_in) {
        return OPE_OK;
    }
    clock_write();
    const uint8_t n = rd(DRV_cmos_cnt_ADDR);
    if (n != g_cnt && n == g_cnt_seen) {
        cmos_save();                                    // the machine changed a byte, and has stopped changing them
    }
    g_cnt_seen = n;
    return OPE_OK;
}

// ---- the hooks: init holds, release runs. The first release comes before the start hook; the settings are applied before it.
int hook_init(char *, int)
{
    if (g_api && g_api->io) {
        g_api->io->mode_reset(true);
        wr(DRV_machine_run_ADDR, 0);
    }
    return 0;
}
int hook_release(char *, int)
{
    if (!ready()) {
        return 0;
    }
    if (!g_cmos_in) {
        cmos_load(false);
    }
    if (g_dirty && !load_roms()) {
        return 0;                                       // held; the notice said what is missing. The menu works, the next reset looks again
    }
    geometry(0, true);
    geometry(1, true);
    wr(DRV_machine_run_ADDR, 1);
    g_api->io->mode_reset(false);                       // the host's reset line (core_reset_req) is on from power-on until the application lets go of it
    if (g_set[S_AUTO] && fd0(nullptr)) {
        wr(DRV_bbc_cmd_ADDR, 2);
    }
    return 0;
}
int hook_start(char *, int)
{
    int v = 0;
    if (g_api && g_api->settings) {
        const int ix = g_api->settings->find("Video system");
        v = ix >= 0 ? g_api->settings->value(ix) : 0;
    }
    if (ready()) {
        apply_system(v);                                // at every start
    }
    return 0;
}
int hook_cold(char *, int)                              // "Restart core": the ROM files may be new
{
    g_dirty = true;
    return 0;
}
const LibOpDecl ops[] = {
    { "bbc.set", set_arg, 1, set_op }, { "bbc.own", own_arg, 1, own_op }, { "bbc.set_system", sys_arg, 1, set_system }, { "bbc.extra", path_arg, 1, extra_op }, { "bbc.fd_mount", mount_args, 3, fd_mount },
    { "bbc.key", key_arg, 1, key_op }, { "bbc.tape_insert", path_arg, 1, tape_insert }, { "bbc.tape_rewind", nullptr, 0, tape_rewind }, { "bbc.tape_eject", nullptr, 0, tape_eject },
    { "bbc.new_disk", new_args, 2, new_disk }, { "bbc.cmos_defaults", nullptr, 0, cmos_defaults }, { "bbc.poll", nullptr, 0, poll },
};
const LibStateDecl states[] = {
    { "bbc.fd0.image", fd0 }, { "bbc.fd1.image", fd1 }, { "bbc.hd0.image", hd0 }, { "bbc.hd1.image", hd1 }, { "bbc.sd.image", sdc }, { "bbc.tape.image", tape_name },
    { "bbc.new_ssd", new_ssd }, { "bbc.new_dsd", new_dsd }, { "bbc.new_adl", new_adl }, { "bbc.new_hd", new_hd },
};
const CoreHooks hooks = {
    (uint32_t)(offsetof(CoreHooks, slot_eject) + sizeof(void *)), hook_init, hook_release, nullptr, hook_cold, nullptr, nullptr, hook_start, nullptr, nullptr, slot_spec, slot_mount, slot_eject,
};
const LibExportDecl exports[] = { { "corehooks", 1, &hooks, (uint32_t)(offsetof(CoreHooks, slot_eject) + sizeof(void *)) } };

}  // namespace

extern "C" int bbc_register(const LibApi *api, LibRecord *out)
{
    if (api->abi_major != U2A_ABI_MAJOR) {
        return 1;
    }
    g_api = api;
    out->ops = ops;
    out->nops = sizeof ops / sizeof ops[0];
    out->poll.op = "bbc.poll";
    out->poll.period_ms = 100;
    out->poll.when_frozen = false;
    out->states = states;
    out->nstates = sizeof states / sizeof states[0];
    out->export_list = exports;
    out->nexport_list = 1;
    return 0;
}
