// The missing-ROM message of a core that looks for its ROMs itself: the menu opens and a message box says what to copy where. Without it the screen stays black (a notice shows only
// when the person opens the menu). rommsg_want() where the ROMs are found missing, rommsg_poll() from the core's poll: the box waits for its answer, so it runs on a job of its own;
// the menu is opened first, because the base draws a box only over the menu. The same file in every core of OldMan2525 that uses it.
#pragma once
#include "libapi.h"

struct RomMsg {
    volatile int state;                                 // 0 nothing, 1 to be told, 2 the box is up
    char text[400];
    const LibApi *api;
    SvcJobH *job;
};
static RomMsg g_rommsg;

static inline void rommsg_want(const LibApi *api, const char *a, const char *b, const char *c)
{
    if (g_rommsg.state) {
        return;                                         // the box is up or on its way: its text stays as it is
    }
    const char *part[3] = { a, b, c };
    int p = 0;
    for (int k = 0; k < 3; k++) {
        for (const char *s = part[k]; s && *s && p < (int)sizeof(g_rommsg.text) - 1; s++) {
            g_rommsg.text[p++] = *s;
        }
    }
    g_rommsg.text[p] = 0;
    g_rommsg.api = api;
    g_rommsg.state = 1;
}
static inline int rommsg_job(SvcJobH *, void *)
{
    const LibApi *api = g_rommsg.api;
    api->overlay->menu_show();                          // taken at the main loop's next pass; nothing when the menu is open
    api->sys->sleep_ms(400);
    api->dlg->message("ROM files are missing", g_rommsg.text);
    g_rommsg.state = 0;
    return 0;
}
static inline void rommsg_poll()
{
    const LibApi *api = g_rommsg.api;
    if (g_rommsg.state != 1 || !api || !api->job || !api->dlg || !api->overlay || !api->sys || !SVC_HAS(api->overlay, menu_show) || !SVC_HAS(api->dlg, message)) {
        return;
    }
    if (g_rommsg.job && !api->job->running(g_rommsg.job)) {
        api->job->join(g_rommsg.job);                   // the one of the last time
        g_rommsg.job = nullptr;
    }
    if (g_rommsg.job) {
        return;
    }
    g_rommsg.state = 2;
    g_rommsg.job = api->job->start(rommsg_job, nullptr, 0);
    if (!g_rommsg.job) {
        g_rommsg.state = 1;                             // no free job now: the next poll tries again
    }
}
