// xebright - panel brightness for HP ProBook 4 G1i (Arc 140T) through patched XeNative.kext
//   xebright            print current %          xebright 40     set 40 %
//   xebright +10 / -10  step                     xebright --save / --restore  (persist across boots)
// Reads BLC_PWM_FREQ1/DUTY1 with XeNative selector 18 (RegRead); writes DUTY1 with selector 6 (reg),
// index 4, which patch_xenative_backlight.py repoints from PS_CTRL_A to BLC_PWM_DUTY1 (0xC8258).
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define FREQ1 0xC8254
#define DUTY1 0xC8258
#define CTL1  0xC8250
#define MIN_PCT 3            /* never let the panel go fully dark */
#define SAVE "/var/db/xegfx/brightness"

static io_connect_t con;

static int rd(uint32_t off, uint32_t *v) {
    uint64_t in[2] = {off, 1}, out[16] = {0}; uint32_t n = 1;
    if (IOConnectCallScalarMethod(con, 18, in, 2, out, &n)) return -1;
    *v = (uint32_t)out[0]; return 0;
}

static int set_pct(int pct, uint32_t freq) {
    if (pct < MIN_PCT) pct = MIN_PCT;
    if (pct > 100) pct = 100;
    uint64_t in[2] = {4, (uint64_t)freq * pct / 100}, out[2] = {0}; uint32_t n = 2;
    if (IOConnectCallScalarMethod(con, 6, in, 2, out, &n)) { fprintf(stderr, "write failed\n"); return 1; }
    uint32_t d; rd(DUTY1, &d);
    if (d != (uint32_t)in[1]) { fprintf(stderr, "DUTY1 readback 0x%x != 0x%llx - XeNative not patched?\n", d, in[1]); return 1; }
    printf("%d\n", pct); return 0;
}

int main(int argc, char **argv) {
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("XeNative"));
    if (!s || IOServiceOpen(s, mach_task_self(), 0, &con)) { fprintf(stderr, "XeNative not available (GOP boot?)\n"); return 1; }
    uint32_t ctl = 0, freq = 0, duty = 0;
    if (rd(CTL1, &ctl) || rd(FREQ1, &freq) || rd(DUTY1, &duty) || !(ctl & 0x80000000u) || !freq) {
        fprintf(stderr, "PWM1 not active (ctl 0x%x freq 0x%x)\n", ctl, freq); return 1;
    }
    int cur = (int)((uint64_t)duty * 100 + freq / 2) / freq;
    if (argc < 2) { printf("%d\n", cur); return 0; }
    if (!strcmp(argv[1], "--save")) {
        FILE *f = fopen(SAVE, "w"); if (!f) { perror(SAVE); return 1; } fprintf(f, "%d\n", cur); fclose(f); return 0;
    }
    if (!strcmp(argv[1], "--restore")) {
        FILE *f = fopen(SAVE, "r"); int p = 0; if (!f || fscanf(f, "%d", &p) != 1) return 0; fclose(f);
        return set_pct(p, freq);
    }
    int v = atoi(argv[1]);
    return set_pct((argv[1][0] == '+' || argv[1][0] == '-') ? cur + v : v, freq);
}
