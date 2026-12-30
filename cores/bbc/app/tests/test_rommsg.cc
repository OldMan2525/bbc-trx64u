// The missing-ROM box (lib/rommsg.h) against a stand-in base: the menu is opened before the box, one box at a time, the text whole, told again after the next failed start.
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "../lib/rommsg.h"
static char ev[200]; static int (*fn)(SvcJobH *, void *); static bool nojob, runs;
static void show() { strcat(ev, "S"); }
static void slp(uint32_t) { strcat(ev, "."); }
static void msg(const char *, const char *t) { strcat(ev, "M"); if (strcmp(t, "put a into /x now")) strcat(ev, "!"); }
static SvcJobH *start(int (*f)(SvcJobH *, void *), void *, uint32_t) { if (nojob) return nullptr; fn = f; runs = true; return (SvcJobH *)&runs; }
static bool running(SvcJobH *) { return runs; }
static int join(SvcJobH *) { strcat(ev, "J"); return 0; }
int main()
{
    static LibApi api; static SvcOverlay o; static SvcSys s; static SvcDlg d; static SvcJob j;
    o.size = sizeof o; o.menu_show = show; s.size = sizeof s; s.sleep_ms = slp; d.size = sizeof d; d.message = msg; j.size = sizeof j; j.start = start; j.running = running; j.join = join;
    api.overlay = &o; api.sys = &s; api.dlg = &d; api.job = &j;
    rommsg_poll();                                      // nothing wanted
    rommsg_want(&api, "put a into ", "/x", " now"); rommsg_want(&api, "other", "", "");
    nojob = true; rommsg_poll(); nojob = false; rommsg_poll(); rommsg_poll();
    fn(nullptr, nullptr); runs = false; rommsg_poll();
    bool ok = !strcmp(ev, "S.M");
    rommsg_want(&api, "put a into ", "/x", " now"); rommsg_poll(); fn(nullptr, nullptr); runs = false;
    ok = ok && !strcmp(ev, "S.MJS.M");
    printf("rommsg: %s (%s)\n", ok ? "passed" : "FAILED", ev); return ok ? 0 : 1;
}
