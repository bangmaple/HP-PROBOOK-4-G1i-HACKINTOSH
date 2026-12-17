// s0ix-cores: per-core / package idle residency across a sleep, from Apple's pmtelemetry IOReport
// (the same channels cpufreq --ior uses). Userspace only, no root, no MSR access, no sysctl writes.
//   s0ix-cores save FILE    before closing the lid
//   s0ix-cores diff FILE    after the wake: deltas as % of the TSC ticks between the two runs
// Shows which CPU (or the GT) stayed in C0 while the boot core was in CC7, i.e. what held the package at PC0.
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <x86intrin.h>
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
typedef struct IOReportSubscriptionRef *IOReportSubscriptionRef;
extern IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t);
extern int IOReportChannelGetFormat(CFDictionaryRef);

#define MAXCH 1024
static char gName[MAXCH][160]; static int64_t gVal[MAXCH]; static int gN;

static int sample(void) {
    CFDictionaryRef ch = IOReportCopyChannelsInGroup(CFSTR("pmtelemetry_cpu"), NULL, 0, 0, 0);
    if (!ch) { fprintf(stderr, "no pmtelemetry_cpu channels\n"); return -1; }
    CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(NULL, 0, ch), sub = NULL;
    IOReportSubscriptionRef s = IOReportCreateSubscription(NULL, m, &sub, 0, NULL);
    if (!s) { fprintf(stderr, "subscription failed\n"); return -1; }
    CFDictionaryRef d = IOReportCreateSamples(s, sub, NULL);
    if (!d) { fprintf(stderr, "sample failed\n"); return -1; }
    CFArrayRef arr = CFDictionaryGetValue(d, CFSTR("IOReportChannels"));
    gN = 0;
    for (CFIndex i = 0; arr && i < CFArrayGetCount(arr) && gN < MAXCH; i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(arr, i);
        if (IOReportChannelGetFormat(c) != 1) continue;
        char n[128] = "", g[32] = "";
        CFStringRef cs = IOReportChannelGetChannelName(c); if (cs) CFStringGetCString(cs, n, sizeof n, kCFStringEncodingUTF8);
        CFStringRef gs = IOReportChannelGetSubGroup(c); if (gs) CFStringGetCString(gs, g, sizeof g, kCFStringEncodingUTF8);
        if (strcmp(g, "msr") && strcmp(g, "cstate_counter")) continue;
        for (char *p = n; *p; p++) if (*p == ' ') *p = '#';
        snprintf(gName[gN], sizeof gName[gN], "%s/%s", g, n);
        gVal[gN++] = IOReportSimpleGetIntegerValue(c, 0);
    }
    return gN;
}
static int64_t find(char (*nm)[160], int64_t *v, int n, const char *key, int *ok) {
    for (int i = 0; i < n; i++) if (!strcmp(nm[i], key)) { *ok = 1; return v[i]; }
    *ok = 0; return 0;
}
int main(int argc, char **argv) {
    if (argc != 3 || (strcmp(argv[1], "save") && strcmp(argv[1], "diff"))) {
        fprintf(stderr, "usage: s0ix-cores save|diff FILE\n"); return 2; }
    uint64_t tsc = __rdtsc();
    if (sample() <= 0) return 1;
    if (!strcmp(argv[1], "save")) {
        FILE *f = fopen(argv[2], "w"); if (!f) { perror(argv[2]); return 1; }
        fprintf(f, "TSC %llu\n", (unsigned long long)tsc);
        for (int i = 0; i < gN; i++) fprintf(f, "%s %lld\n", gName[i], (long long)gVal[i]);
        fclose(f); printf("saved %d channels to %s\n", gN, argv[2]); return 0;
    }
    static char on[MAXCH][160]; static int64_t ov[MAXCH]; int on_n = 0; unsigned long long otsc = 0;
    FILE *f = fopen(argv[2], "r"); if (!f) { perror(argv[2]); return 1; }
    char a[160]; long long x;
    while (on_n < MAXCH && fscanf(f, "%159s %lld", a, &x) == 2) {
        if (!strcmp(a, "TSC")) { otsc = (unsigned long long)x; continue; }
        snprintf(on[on_n], sizeof on[on_n], "%s", a); ov[on_n++] = x;
    }
    fclose(f);
    if (!otsc || tsc <= otsc) { fprintf(stderr, "bad TSC in %s (reboot in between?)\n", argv[2]); return 1; }
    double t = (double)(tsc - otsc);
    printf("window: %.0f TSC ticks\n", t);
#define D(key) ({ int o1, o2; int64_t n1 = find(gName, gVal, gN, key, &o1), n0 = find(on, ov, on_n, key, &o2); (o1 && o2) ? (double)(n1 - n0) : -1.0; })
    printf("package (%% of window):");
    const char *pk[] = {"C2","C3","C6","C7","C8","C9","C10"};
    for (int i = 0; i < 7; i++) { char k[96]; snprintf(k, sizeof k, "msr/MSR_IA32_PKG_%s_RESIDENCY", pk[i]);
        double d = D(k); if (d >= 0) printf(" PC%s=%.1f", pk[i] + 1, d / t * 100); }
    printf("\n");
    const char *misc[] = {"PKG_IA_C0_ANY","PKG_GT_C0_ANY","PKG_GT_AND_IA_OVERLAP","LLC_FLUSHED_RESIDENCY"};
    printf("uncore (%% of window):");
    for (int i = 0; i < 4; i++) { char k[96]; snprintf(k, sizeof k, "msr/MSR_IA32_%s", misc[i]);
        double d = D(k); if (d >= 0) printf(" %s=%.1f", misc[i], d / t * 100); }
    printf("\nper CPU (MCNT = C0 time, C6/C7 core residency; %% of window):\n");
    for (int c = 0; c < 64; c++) {
        char k1[96], k2[96], k3[96];
        snprintf(k1, sizeof k1, "msr/MSR_IA32_MCNT#%d", c);
        snprintf(k2, sizeof k2, "msr/MSR_IA32_CORE_C6_RESIDENCY#%d", c);
        snprintf(k3, sizeof k3, "msr/MSR_IA32_CORE_C7_RESIDENCY#%d", c);
        double m = D(k1); if (m < 0) continue;
        double c6 = D(k2), c7 = D(k3);
        printf("  cpu%-2d C0=%5.1f C6=%5.1f C7=%5.1f%s\n", c, m / t * 100, c6 / t * 100, c7 / t * 100,
               m / t > 0.05 ? "   <-- awake >5 % of the window" : "");
    }
    printf("cstate_counter deltas (non-zero, package C-state exit/blocker events):\n");
    for (int i = 0; i < gN; i++) if (!strncmp(gName[i], "cstate_counter/", 15)) {
        int ok; int64_t o = find(on, ov, on_n, gName[i], &ok);
        if (ok && gVal[i] != o) printf("  %-44s %lld\n", gName[i] + 15, (long long)(gVal[i] - o));
    }
    return 0;
}
