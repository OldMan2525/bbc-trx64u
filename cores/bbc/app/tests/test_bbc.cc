// SPDX-License-Identifier: GPL-3.0-or-later
// lib/bbc.cc against a small model of the base's api and the register block (app/tests/run.sh): which ROMs go where, settings, geometry, filling up, CMOS file, tape, new disks.
#include "../lib/bbc.cc"
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>
typedef std::vector<uint8_t> Buf;
static std::map<std::string, Buf> files; static std::map<std::string, std::string> media; static std::map<std::string, std::string> texts;
static bool line_reset = true;      // the host's reset line: on at power-on
static uint8_t reg_[0x1000], ram_[64]; static Buf ddr(0x1000000, 0xEE); static int errs, notices, runs; static bool step_on, cancel_on; static std::string last;
static uint8_t now_t[6] = { 26, 12, 26, 23, 59, 58 };
#define CK(x) do { if (!(x)) { errs++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
static uint8_t rdr(uint32_t r) { return r == DRV_cmos_data_ADDR - DRV_ident_ADDR ? ram_[reg_[0xE4] & 63] : reg_[r]; }
static void wrr(uint32_t r, uint8_t v) { if (r == 0xAC && v && !reg_[r]) runs++; reg_[r] = v; if (r == 0xE5) ram_[reg_[0xE4] & 63] = v; }
struct SvcFile { Buf *b; };
static int op(const char *n, std::vector<int> i, const char *s = nullptr, std::string *m = nullptr, bool *more = nullptr)
{
    for (auto &d : ops) if (!strcmp(d.name, n)) { OpArgs a{}; char b[240] = ""; OpOut o{ b, 240, false, nullptr, 0, 0 }; int k = 0; if (s) a.sv[k++] = s; for (int v : i) a.iv[k++] = v; a.n = k; int rc = d.fn(nullptr, a, o); if (m) *m = b; if (more) *more = o.more; return rc; }
    CK(!"no such op"); return -1;
}
static uint8_t bank(int b, int o = 0) { return ddr[b * 0x4000 + o]; }
int main()
{
    static SvcFs fs{}; fs.size = sizeof fs;
    fs.open = [](const char *p, bool) -> SvcFile * { auto i = files.find(p); return i == files.end() ? nullptr : new SvcFile{ &i->second }; };
    fs.read = [](SvcFile *f, uint64_t o, void *b, uint32_t n) { if (o + n > f->b->size()) return false; memcpy(b, f->b->data() + o, n); return true; };
    fs.write = [](SvcFile *f, uint64_t o, const void *b, uint32_t n) { if (f->b->size() < o + n) f->b->resize(o + n, 0xE5); memcpy(f->b->data() + o, b, n); return true; };
    fs.fsize = [](SvcFile *f) { return (uint64_t)f->b->size(); }; fs.writable = [](SvcFile *) { return true; }; fs.sync = [](SvcFile *) { return true; }; fs.close = [](SvcFile *f) { delete f; };
    fs.stat = [](const char *p, uint64_t *z, bool *d) { auto i = files.find(p); if (i == files.end()) return false; *z = i->second.size(); *d = false; return true; };
    fs.load = [](const char *p, void *b, uint32_t m) { auto i = files.find(p); if (i == files.end()) return -1; uint32_t n = i->second.size() < m ? i->second.size() : m; memcpy(b, i->second.data(), n); return (int)n; };
    fs.save = [](const char *p, const void *b, uint32_t n) { files[p] = Buf((const uint8_t *)b, (const uint8_t *)b + n); return true; }; fs.remove = [](const char *p) { return files.erase(p) != 0; };
    static SvcIo io{}; io.size = sizeof io; io.rd = rdr; io.wr = wrr; io.mode_reset = [](bool on) { line_reset = on; };
    io.ddr_write = [](uint32_t o, const void *p, uint32_t n) { CK(o + n <= ddr.size()); if (o < 0x48000) CK(!reg_[0xAC]); memcpy(&ddr[o], p, n); }; io.ddr_read = [](uint32_t o, void *p, uint32_t n) { memcpy(p, &ddr[o], n); };
    static SvcSys sys{}; sys.size = sizeof sys; sys.delay_us = [](uint32_t) {}; sys.wall_time = [](uint8_t t[6]) { memcpy(t, now_t, 6); return true; };
    static SvcCtx cx{}; cx.size = sizeof cx; cx.core_folder = [](const char *s, char *o, int n) { snprintf(o, n, "/SD/bbc%s%s", s ? "/" : "", s ? s : ""); return true; };
    cx.media_source = [](const char *k, char *b, int n) { auto i = media.find(k); snprintf(b, n, "%s", i == media.end() ? "" : i->second.c_str()); return i != media.end(); };
    cx.target_path = [](const char *a, const char *e, char *o, int n) { snprintf(o, n, "/usb0/%s%s", a, e); return true; }; cx.media_dir = []() { return "/usb0"; }; cx.job_step = []() { return step_on; }; cx.job_cancelled = []() { return cancel_on; };
    cx.job_progress = [](int, const char *) {}; cx.notice = [](const char *t, bool) { notices++; last = t; return true; }; cx.mount_notify = [](const char *) {};
    static SvcSettings st{}; st.size = sizeof st; st.cfg_text = [](const char *k) -> const char * { return texts[k].c_str(); }; st.find = [](const char *) { return -1; }; st.value = [](int) { return 0; };
    static SvcOps so{}; so.size = sizeof so; so.call = [](const char *n, const OpIn *in, int k, OpResult *r) { CK(!strcmp(n, "window.mount") && k == 2); media[in[1].i ? "FD1" : "FD0"] = in[0].s; Buf &b = files[in[0].s]; std::fill(&ddr[0xC00000 + in[1].i * 0x100000], &ddr[0xC00000 + in[1].i * 0x100000] + 0x100000, 0); memcpy(&ddr[0xC00000 + in[1].i * 0x100000], b.data(), b.size()); r->code = 0; return 0; };
    static LibApi api{}; api.struct_size = sizeof api; api.abi_major = U2A_ABI_MAJOR; api.fs = &fs; api.io = &io; api.sys = &sys; api.ctx = &cx; api.settings = &st; api.ops = &so;
    LibRecord rec{}; CK(bbc_register(&api, &rec) == 0); char m[240]; const std::string R = "/SD/bbc/roms/";
    // ---- no ROMs: held, and said so
    hooks.init(m, 240); hooks.release(m, 240); CK(line_reset && !reg_[0xAC] && notices == 1 && last.find("os12.rom") != std::string::npos);
    // ---- Model B
    files[R + "os.rom"] = Buf(16384, 0x12); files[R + "basic2.rom"] = Buf(16384, 0xBA); files[R + "dfs.rom"] = Buf(8192, 0x82); files[R + "adfs130.rom"] = Buf(16384, 0xAD);
    hooks.release(m, 240); CK(!line_reset && reg_[0xAC] == 1 && ddr[0x40000] == 0x12 && bank(15) == 0xBA && bank(14, 0x3000) == 0x82 && bank(12) == 0 && reg_[0x40] == 0x04);      // the 8271's ROM is the one there
    CK(reg_[0x42] == 0xF0 && reg_[0x43] == 0);
    files[R + "dfs1770.rom"] = Buf(16384, 0x17); hooks.cold_start(m, 240); hooks.init(m, 240); CK(line_reset); hooks.release(m, 240); CK(!line_reset && bank(14) == 0x17 && bank(12) == 0xAD && reg_[0x40] == 0x08);
    int r0 = runs; Buf before = ddr; ddr[4 * 0x4000] = 0x77; hooks.init(m, 240); op("bbc.set", { 0 }); op("bbc.set", { 16 }); op("bbc.set", { 65 }); hooks.release(m, 240); CK(runs == r0 + 1 && bank(4) == 0x77);     // the same settings again: a plain reset
    // ---- the B+ without its ROMs, the Master
    notices = 0; op("bbc.set", { 1 }); hooks.init(m, 240); hooks.release(m, 240); CK(notices == 1 && (reg_[0x40] & 3) == 0 && reg_[0xAC]);
    Buf mos(0x20000); for (size_t i = 0; i < mos.size(); i++) mos[i] = 0xC0 + (i >> 14); files[R + "mos320.rom"] = mos;
    op("bbc.set", { 2 }); hooks.init(m, 240); hooks.release(m, 240); CK((reg_[0x40] & 3) == 2 && ddr[0x40000] == 0xC0 && bank(9) == 0xC1 && bank(15) == 0xC7 && bank(8) == 0);
    // ---- extra ROMs, second processor, MMFS
    texts["Extra ROM 2"] = "/usb0/x.rom"; files["/usb0/x.rom"] = Buf(16384, 0x99); op("bbc.extra", {}, "/usb0/x.rom"); files[R + "tube65c102.rom"] = Buf(2048, 0x65); op("bbc.set", { 3 * 16 + 2 });
    files[R + "mammfs.rom"] = Buf(16384, 0x33); op("bbc.set", { 17 * 16 + 1 }); hooks.init(m, 240); hooks.release(m, 240); CK(bank(3) == 0x99 && ddr[0x44000] == 0x65 && ddr[0x44FFF] == 0x65 && reg_[0x40] == 0x12 && (reg_[0x41] & 0x80) && bank(8) == 0x33 && reg_[0x43] == 1);
    // ---- settings' bits
    CK(reg_[0x41] == (0x80 | 0x20 | 0x10 | 8 | 4)); op("bbc.set", { 5 * 16 + 1 }); op("bbc.set", { 2 * 16 + 1 }); CK(reg_[0x41] == (0x80 | 0x20 | 0x10 | 8 | 1));
    op("bbc.set", { 12 * 16 + 1 }); CK((reg_[0x46] & 6) == 6 && reg_[0x48] == 0xC8 && reg_[0x4C] == 0xC9); op("bbc.set", { 12 * 16 + 4 }); CK((reg_[0x46] & 2) == 0 && reg_[0x4C] == 0x80); op("bbc.set", { 12 * 16 + 0 }); CK(reg_[0x48] == 0);
    op("bbc.set", { 12 * 16 + 9 }); CK(reg_[0x48] == 0xD8 && reg_[0x49] == 0xE8 && reg_[0x4A] == 0xC1 && reg_[0x4B] == 0xD1 && reg_[0x4C] == 0xE2);       // A S ] / SPACE
    op("bbc.set", { 12 * 16 + 10 }); CK(reg_[0x48] == 0xC8 && reg_[0x49] == 0xE8 && reg_[0x4A] == 0xE1 && reg_[0x4B] == 0xC2 && reg_[0x4C] == 0xC9 && !(reg_[0x46] & 2));   // own keys, as they start
    CK(OWN_CODES == 72); op("bbc.own", { 0 * 128 + 58 }); CK(reg_[0x48] == 0xB9); op("bbc.own", { 4 * 128 + 51 }); CK(reg_[0x4C] == 0x80); op("bbc.own", { 2 * 128 }); CK(reg_[0x4A] == 0); CK(op("bbc.own", { 127 }) != 0); op("bbc.set", { 12 * 16 + 0 }); CK(reg_[0x48] == 0);
    op("bbc.set", { 15 * 16 + 0 }); CK(reg_[0x58] == 0xE8); op("bbc.set", { 16 * 16 + 6 }); CK(reg_[0x59] == 12); op("bbc.set_system", { 1 }); CK(reg_[0xAD] == 1); op("bbc.set", { 20 * 16 + 1 }); CK(reg_[0xAD] == 3); op("bbc.set_system", { 0 }); CK(reg_[0xAD] == 2);
    // ---- disks
    Buf d(2560); d[0x106] = 3; d[0x107] = 0x20; files["/usb0/a.ssd"] = d; reg_[0x45] = 0;
    CK(op("bbc.fd_mount", { 0, 1 }, "/usb0/a.ssd") == 0 && files["/usb0/a.ssd"].size() == 204800 && reg_[0x101] == 0x10 && reg_[0x45] == 2);
    d[0x106] = 1; d[0x107] = 0x90; files["/usb0/b.SSD"] = d; CK(op("bbc.fd_mount", { 1, 0 }, "/usb0/b.SSD") == 0 && files["/usb0/b.SSD"].size() == 102400 && reg_[0x111] == 0);
    files["/usb0/c.dsd"] = Buf(409600); op("bbc.fd_mount", { 0, 0 }, "/usb0/c.dsd"); CK(reg_[0x101] == 0x14);
    files["/usb0/d.adl"] = Buf(655360); op("bbc.fd_mount", { 0, 0 }, "/usb0/d.adl"); CK(reg_[0x101] == 0x3C); files["/usb0/e.adf"] = Buf(163840); op("bbc.fd_mount", { 0, 0 }, "/usb0/e.adf"); CK(reg_[0x101] == 0x28);
    op("bbc.set", { 18 * 16 + 1 }); files["/usb0/f.ssd"] = d; op("bbc.fd_mount", { 0, 0 }, "/usb0/f.ssd"); CK(files["/usb0/f.ssd"].size() == 2560 && (reg_[0x101] & 2)); op("bbc.set", { 18 * 16 });
    media["FD0"] = "ro /usb0/c.dsd"; op("bbc.poll", {}); CK(reg_[0x101] == 0x14 && !strcmp(fd0(nullptr), "c.dsd")); media["HD0"] = "/usb0/h.dat"; op("bbc.poll", {}); CK(reg_[0x46] & 0x10);
    // ---- clock and CMOS
    CK(ram_[0] == 0x58 && ram_[2] == 0x59 && ram_[4] == 0x23 && ram_[6] == 7 && ram_[7] == 0x26 && ram_[8] == 0x12 && ram_[9] == 0x26 && ram_[0x13] == 0xC9);      // Saturday 26 December 2026
    ram_[0x20] = 0x5A; reg_[0xE6]++; op("bbc.poll", {}); CK(!files.count("/SD/bbc/saves/cmos.bin")); op("bbc.poll", {}); CK(files["/SD/bbc/saves/cmos.bin"][0x20] == 0x5A); op("bbc.cmos_defaults", {}); CK(ram_[0x20] == 0 && files["/SD/bbc/saves/cmos.bin"][0x20] == 0);
    // ---- the tape
    std::string msg; Buf u; for (char c : std::string("UEF File!")) u.push_back(c); for (int c : { 0, 10, 0, 0x10, 1, 2, 0, 0, 0, 0x20, 0, 0, 1, 2, 0, 0, 0, 0x2A, 0x55 }) u.push_back(c); files["/usb0/t.uef"] = u;
    CK(op("bbc.tape_insert", {}, "/usb0/t.uef", &msg) == 0); CK(ddr[0x100000] == 1 && ddr[0x100001] == 0x10 && ddr[0x100002] == 0x2A && ddr[0x100003] == 0x0A && ddr[0x100004] == 0x55 && ddr[0x100007] == 0xF0 && reg_[0x70] == 1);
    char sp[200]; CK(hooks.slot_spec(0, sp, 200) == 11 && !strcmp(sp, "/usb0/t.uef")); files["/usb0/bad.uef"] = Buf(100, 1); CK(op("bbc.tape_insert", {}, "/usb0/bad.uef", &msg) != 0 && msg.find("not a UEF") != std::string::npos); CK(hooks.slot_spec(0, sp, 200) == 0 && !reg_[0x70]);
    // ---- new disks
    CK(op("bbc.new_disk", { NEW_DSD }, "n", &msg) == 0 && files["/usb0/n.dsd"].size() == 409600 && files["/usb0/n.dsd"][0x107] == 0x20 && files["/usb0/n.dsd"][0xB07] == 0x20 && files["/usb0/n.dsd"][20000] == 0); CK(op("bbc.new_disk", { NEW_DSD }, "n", &msg) != 0);
    step_on = true; bool more = true; int k = 0; while (more && k++ < 20) CK(op("bbc.new_disk", { NEW_HD20 }, "h", &msg, &more) == 0); CK(k == 2 && files["/usb0/h.dat"].size() == 20971520 && files["/usb0/h.dat"][0x201] == 'H'); step_on = false; CK(!strcmp(new_ssd(nullptr), "blank"));
    printf(errs ? "FAILED: %d\n" : "app: all passed\n", errs); return errs != 0;
}
