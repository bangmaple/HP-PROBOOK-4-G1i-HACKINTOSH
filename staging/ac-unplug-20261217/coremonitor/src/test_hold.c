// Self-check for cmhelper 1.1.1 gpu_set_min: floor lowering is held, raising is not, unchanged values are not rewritten.
// Fake sysctlbyname (this definition wins over libSystem's for calls from this image). No root, no hardware access.
// Build+run: clang -Wall -framework CoreFoundation -framework IOKit test_hold.c -o /tmp/t && /tmp/t
#define main helper_main
#include "cmhelper.c"
#undef main
#include <assert.h>

static int fMin = 2250, fBoostUs = 0, fBoostMhz = 2250, fWrites = 0;
static int *slot(const char *n) {
    if (!strcmp(n, "debug.xegfx_gt_min")) return &fMin;
    if (!strcmp(n, "debug.xegfxaccel_iop_xe_boost_us")) return &fBoostUs;
    if (!strcmp(n, "debug.xegfxaccel_iop_xe_boost_mhz")) return &fBoostMhz;
    static int zero; if (!strcmp(n, "debug.xegfxaccel_iop_xe_boost_floor")) { zero = 0; return &zero; }
    return NULL;
}
int sysctlbyname(const char *n, void *old, size_t *oldlen, void *nw, size_t newlen) {
    if (!strcmp(n, "debug.xegfx_gt") && old) {
        int l = snprintf(old, *oldlen, "slpc 1 act 1450 req %d min %d max 2250 rp0 2250 rp1 800 rpn 800 boost 2250 MHz", fMin, fMin);
        *oldlen = (size_t)l; return 0;
    }
    int *s = slot(n);
    if (!s) { errno = ENOENT; return -1; }
    if (nw) { *s = *(int *)nw; fWrites++; (void)newlen; return 0; }
    if (old) { *(int *)old = *s; *oldlen = sizeof(int); } else if (oldlen) *oldlen = sizeof(int);
    return 0;
}

int main(void) {
    char note[128];
    gLowerHoldUntil = mono() + 10;
    assert(gpu_set_min(1800, note, sizeof note) == EAGAIN && fMin == 2250 && fWrites == 0);   // lower: held
    fMin = 1800; fBoostMhz = 1800;
    assert(gpu_set_min(2250, note, sizeof note) == 0 && fMin == 2250);                      // raise: at once
    assert(fWrites == 2);                                     // gt_min + boost_mhz; boost_us already 0: not rewritten
    fWrites = 0;
    assert(gpu_set_min(2250, note, sizeof note) == 0 && fWrites == 0);                      // unchanged: no write
    gLowerHoldUntil = 0;
    assert(gpu_set_min(1800, note, sizeof note) == 0 && fMin == 1800 && fBoostMhz == 1800);  // hold over: lowers
    puts("test_hold: ok");
    return 0;
}
