// cpufreq - non-root effective CPU clock estimator for Intel hybrid CPUs on macOS (HP ProBook 4 G1i, Core Ultra 7 255H).
//
// How it works: a thread runs a chain of dependent 32-bit IMULs (latency 3 cycles on Lion Cove P, Skymont E and
// Crestmont LP-E cores; ADD-immediate chains are folded on these cores so they are not used). cycles / wall-time =
// effective core clock while the chain runs. CPUID before and after each chunk tells which core ran it (x2APIC id,
// leaf 0x1F/0x0B) and its type (leaf 0x1A: 0x40 = P "Core", 0x20 = Atom; native model 0x2 = LP-E). A chunk that
// migrated between the two CPUIDs is dropped.
//
// SAFETY: userspace only. No MSR, no sysctl writes, no IOReport, never touches debug.arlhwp.* (ThinkBookHWPFix:
// its handlers do mp_rendezvous_no_intrs on all CPUs). Optional --smc reads VirtualSMC keys through AppleSMC
// (same path as tools/smc/smckeys; values are cached by SMCProcessor, the read itself does no cross-call).
//
// Usage:
//   cpufreq                 single thread, 400 ms: per-core table (where the scheduler put us) + ramp from idle
//   cpufreq -t 16           16 threads at once (all-core clock under full load)
//   cpufreq -t 1 -q bg      background QoS (XCPM gives background threads a power-saving EPP)
//   cpufreq -w 1000         watch: every 1000 ms a 40 ms single-thread burst -> one line (ramp + steady MHz)
//   cpufreq --line          one compact line, for power-watch.sh: "cpu=<steady>MHz/<first>MHz/<type>"
//   add --smc              package power PCPT / cores PCPC / GPU PCPG (W) and TC0P / hottest core temp (C)
//   cpufreq --ior [ms] [n]  NO load: per-cluster effective MHz from Apple pmtelemetry IOReport (per-CPU APERF/MPERF =
//                           MSR_IA32_ACNT/MCNT, C0/C6 residency, package/core/GT energy, PL1/PL2/thermal limit events).
//                           Works without root. ms >= 1000 (default 2000); n = samples (0 = forever).
//   cpufreq --ior-cores ...  same, plus one line per logical CPU
//   cpufreq --ior-line [ms]  one compact line (for power-watch.sh)
//   NOTE --ior: pmtelemetry collects the per-CPU MSRs with one mp_cpus_call per sample (Apple code, same kind of
//   cross-call SMCProcessor already does every second). It is NOT ThinkBookHWPFix and not debug.arlhwp, but keep the
//   interval >= 1 s; the burst/probe modes above do no cross-calls at all.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <pthread.h>
#include <mach/mach_time.h>
#include <sys/qos.h>
#include <sys/time.h>
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <sys/sysctl.h>

static inline void cpuid(uint32_t leaf, uint32_t sub, uint32_t r[4]) {
    __asm__ __volatile__("cpuid" : "=a"(r[0]), "=b"(r[1]), "=c"(r[2]), "=d"(r[3]) : "a"(leaf), "c"(sub));
}
typedef struct { uint32_t apic; uint8_t type; uint32_t native; } coreid;
static uint32_t gTopoLeaf = 0x1F;
static inline coreid whoami(void) {
    uint32_t r[4]; coreid c;
    cpuid(gTopoLeaf, 0, r); c.apic = r[3];
    cpuid(0x1A, 0, r); c.type = (uint8_t)(r[0] >> 24); c.native = r[0] & 0xFFFFFF;
    return c;
}
static const char *tname(coreid c) {
    if (c.type == 0x40) return "P";
    if (c.type == 0x20) return c.native == 0x2 ? "LPE" : "E";
    return "?";
}

static double gNsPerTick;
static inline uint64_t now_ns(void) { return (uint64_t)(mach_absolute_time() * gNsPerTick); }

// 64 dependent imul r32 per iteration -> 192 cycles per iteration.
#define IMULS_PER_ITER 64
#define CYC_PER_ITER (IMULS_PER_ITER * 3)
static uint32_t chain(uint64_t iters, uint32_t x) {
    __asm__ __volatile__(
        "1:\n\t"
        ".rept 64\n\t"
        "imull %[x], %[x]\n\t"
        ".endr\n\t"
        "decq %[n]\n\t"
        "jnz 1b\n\t"
        : [x] "+r"(x), [n] "+r"(iters) : : "cc");
    return x;
}

typedef struct { coreid c; double mhz; uint64_t t0; } sample;
typedef struct {
    int nchunks; uint64_t chunk_iters; int qos; sample *s; int ns; volatile int *go;
} worker;

static void set_qos(int q) {
    if (q == 1) pthread_set_qos_class_self_np(QOS_CLASS_BACKGROUND, 0);
    else if (q == 2) pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
    else if (q == 3) pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
}

static void *run(void *arg) {
    worker *w = arg; set_qos(w->qos);
    while (w->go && !*w->go) ;
    volatile uint32_t sink = 3;
    for (int i = 0; i < w->nchunks; i++) {
        coreid a = whoami();
        uint64_t t0 = now_ns();
        sink = chain(w->chunk_iters, sink | 3);
        uint64_t t1 = now_ns();
        coreid b = whoami();
        if (a.apic != b.apic || t1 <= t0) continue;
        double mhz = (double)w->chunk_iters * CYC_PER_ITER / (double)(t1 - t0) * 1000.0;
        w->s[w->ns++] = (sample){a, mhz, t0};
    }
    (void)sink;
    return NULL;
}

static int cmpd(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }

// ---- optional SMC (VirtualSMC) ----
typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVers;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct { uint32_t key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo; char result, status, data8; uint32_t data32; unsigned char bytes[32]; } SMCParam;
static io_connect_t gSmc;
static int smc_open(void) {
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!s) return -1;
    int r = IOServiceOpen(s, mach_task_self(), 0, &gSmc); IOObjectRelease(s); return r ? -1 : 0;
}
static int smc_call(SMCParam *in, SMCParam *out) { size_t o = sizeof(*out); return IOConnectCallStructMethod(gSmc, 2, in, sizeof(*in), out, &o); }
static double smc_read(const char *k) {
    SMCParam in = {0}, out = {0};
    in.key = (uint32_t)k[0] << 24 | (uint32_t)k[1] << 16 | (uint32_t)k[2] << 8 | (uint32_t)k[3];
    in.data8 = 9; if (smc_call(&in, &out) || out.result) return -1;
    SMCKeyInfo ki = out.keyInfo; char t[5] = {(char)(ki.dataType >> 24), (char)(ki.dataType >> 16), (char)(ki.dataType >> 8), (char)ki.dataType, 0};
    memset(&out, 0, sizeof out); in.keyInfo = ki; in.data8 = 5; if (smc_call(&in, &out) || out.result) return -1;
    if (!strcmp(t, "sp78")) return (int16_t)(out.bytes[0] << 8 | out.bytes[1]) / 256.0;
    if (!strcmp(t, "sp96")) return (int16_t)(out.bytes[0] << 8 | out.bytes[1]) / 64.0;
    if (!strcmp(t, "flt ")) { float f; memcpy(&f, out.bytes, 4); return f; }
    if (!strcmp(t, "fpe2")) return (out.bytes[0] << 8 | out.bytes[1]) / 4.0;
    if (ki.dataSize == 1) return out.bytes[0];
    return -1;
}
static void smc_line(char *buf, size_t n) {
    double hot = -1; char k[5];
    for (int i = 1; i <= 16; i++) { snprintf(k, sizeof k, "TC%XC", i); double v = smc_read(k); if (v > hot) hot = v; }
    snprintf(buf, n, "pkg=%.1fW cores=%.1fW gt=%.1fW Tpkg=%.0fC Tcore_max=%.0fC",
             smc_read("PCPT"), smc_read("PCPC"), smc_read("PCPG"), smc_read("TC0P"), hot);
}


// ---- IOReport (pmtelemetry) ----
typedef struct IOReportSubscriptionRef *IOReportSubscriptionRef;
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
extern IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t);
extern int IOReportChannelGetFormat(CFDictionaryRef);

#define MAXCPU 64
typedef struct { int64_t acnt[MAXCPU], mcnt[MAXCPU], c6[MAXCPU], c7[MAXCPU]; int64_t pkgE, ppE, gtE, unit, iac0;
                 char lim[512]; int ncpu; } iorvals;

static void ior_parse(CFDictionaryRef d, iorvals *v, int want_limits) {
    memset(v, 0, sizeof *v);
    CFArrayRef arr = CFDictionaryGetValue(d, CFSTR("IOReportChannels")); if (!arr) return;
    for (CFIndex i = 0; i < CFArrayGetCount(arr); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(arr, i);
        if (IOReportChannelGetFormat(c) != 1) continue;
        char n[128] = "", g[64] = "";
        CFStringRef cs = IOReportChannelGetChannelName(c); if (cs) CFStringGetCString(cs, n, sizeof n, kCFStringEncodingUTF8);
        CFStringRef gs = IOReportChannelGetSubGroup(c); if (gs) CFStringGetCString(gs, g, sizeof g, kCFStringEncodingUTF8);
        int64_t x = IOReportSimpleGetIntegerValue(c, 0); int k;
        if (!strcmp(g, "msr limits")) {
            if (want_limits && x > 0 && !strncmp(n, "CPU LIMIT ", 10) && strlen(v->lim) < 400) {
                if (v->lim[0]) strcat(v->lim, ",");
                strcat(v->lim, n + 10);
            }
            continue;
        }
        if (strcmp(g, "msr")) continue;
        if (sscanf(n, "MSR_IA32_ACNT %d", &k) == 1 && k >= 0 && k < MAXCPU) { v->acnt[k] = x; if (k + 1 > v->ncpu) v->ncpu = k + 1; }
        else if (sscanf(n, "MSR_IA32_MCNT %d", &k) == 1 && k >= 0 && k < MAXCPU) v->mcnt[k] = x;
        else if (sscanf(n, "MSR_IA32_CORE_C6_RESIDENCY %d", &k) == 1 && k >= 0 && k < MAXCPU) v->c6[k] = x;
        else if (sscanf(n, "MSR_IA32_CORE_C7_RESIDENCY %d", &k) == 1 && k >= 0 && k < MAXCPU) v->c7[k] = x;
        else if (!strcmp(n, "MSR_IA32_PKG_ENERGY_STATUS")) v->pkgE = x;
        else if (!strcmp(n, "MSR_IA32_PP0_ENERGY_STATUS")) v->ppE = x;
        else if (!strcmp(n, "MSR_IA32_PP1_ENERGY_STATUS")) v->gtE = x;
        else if (!strcmp(n, "MSR_IA32_PKG_POWER_SKU_UNIT")) v->unit = x;
        else if (!strcmp(n, "MSR_IA32_PKG_IA_C0_ANY")) v->iac0 = x;
    }
}

// logical CPU number -> core type. xnu numbers CPUs in APIC-id order here (verified on the 255H: IOReport CPU10 =
// APIC 32 and CPU14/15 = APIC 64/66 gave identical MHz in both tools). Discover the APIC set with short threads.
static char gCpuType[MAXCPU][4];
static volatile int gDiscStop;
static uint32_t gApics[MAXCPU]; static coreid gIds[MAXCPU]; static volatile int gNApic; static pthread_mutex_t gMx = PTHREAD_MUTEX_INITIALIZER;
static void *disc(void *a) {
    (void)a; uint64_t t0 = now_ns();
    while (!gDiscStop && now_ns() - t0 < 300000000ull) {
        coreid c = whoami(); int f = 0;
        pthread_mutex_lock(&gMx);
        for (int i = 0; i < gNApic; i++) if (gApics[i] == c.apic) { f = 1; break; }
        if (!f && gNApic < MAXCPU) { gApics[gNApic] = c.apic; gIds[gNApic] = c; gNApic++; }
        pthread_mutex_unlock(&gMx);
        volatile int x = 0; for (int i = 0; i < 20000; i++) x += i;
    }
    return NULL;
}
static void discover_types(int ncpu) {
    int nt = ncpu * 2; if (nt > 2 * MAXCPU) nt = 2 * MAXCPU;
    pthread_t th[2 * MAXCPU]; gDiscStop = 0; gNApic = 0;
    for (int i = 0; i < nt; i++) pthread_create(&th[i], NULL, disc, NULL);
    for (int w = 0; w < 300 && gNApic < ncpu; w++) usleep(1000);
    gDiscStop = 1; for (int i = 0; i < nt; i++) pthread_join(th[i], NULL);
    if (gNApic == ncpu) {
        for (int i = 0; i < gNApic; i++) for (int j = i + 1; j < gNApic; j++)
            if (gIds[j].apic < gIds[i].apic) { coreid x = gIds[i]; gIds[i] = gIds[j]; gIds[j] = x; }
        for (int i = 0; i < ncpu; i++) snprintf(gCpuType[i], 4, "%s", tname(gIds[i]));
    } else {   // fallback: Core Ultra 7 255H layout
        static const char *def[16] = {"P","P","E","E","E","E","E","E","E","E","P","P","P","P","LPE","LPE"};
        for (int i = 0; i < ncpu; i++) snprintf(gCpuType[i], 4, "%s", i < 16 ? def[i] : "?");
    }
}

static int64_t gTsc = 0;
static int ior_run(int ms, int count, int cores, int line) {
    size_t sz = sizeof gTsc; if (sysctlbyname("machdep.tsc.frequency", &gTsc, &sz, NULL, 0) || gTsc <= 0) gTsc = 3686400000LL;
    CFDictionaryRef ch = IOReportCopyChannelsInGroup(CFSTR("pmtelemetry_cpu"), NULL, 0, 0, 0);
    if (!ch) { fprintf(stderr, "IOReport: no pmtelemetry_cpu channels\n"); return 1; }
    CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(NULL, 0, ch), sub = NULL;
    IOReportSubscriptionRef s = IOReportCreateSubscription(NULL, m, &sub, 0, NULL);
    if (!s) { fprintf(stderr, "IOReport: subscription failed\n"); return 1; }
    CFDictionaryRef prev = IOReportCreateSamples(s, sub, NULL);
    if (!prev) { fprintf(stderr, "IOReport: sample failed\n"); return 1; }
    iorvals abs; ior_parse(prev, &abs, 0);
    int esu = (int)((abs.unit >> 8) & 0x1f); if (esu == 0) esu = 14;
    double eunit = 1.0 / (double)(1u << esu);
    discover_types(abs.ncpu ? abs.ncpu : 16);
    uint64_t tprev = now_ns();
    for (int it = 0; count == 0 || it < count; it++) {
        usleep((useconds_t)ms * 1000);
        if (getppid() == 1) break;   // parent (power-watch.sh) gone: stop sampling
        CFDictionaryRef cur = IOReportCreateSamples(s, sub, NULL); uint64_t tcur = now_ns();
        if (!cur) break;
        CFDictionaryRef d = IOReportCreateSamplesDelta(prev, cur, NULL);
        CFRelease(prev); prev = cur;
        iorvals v; ior_parse(d, &v, 1); CFRelease(d);
        double dt = (tcur - tprev) * 1e-9; tprev = tcur;
        double ticks = dt * (double)gTsc;
        const char *cl[3] = {"P", "E", "LPE"}; double A[3] = {0}, M[3] = {0}, mx[3] = {0}; int n[3] = {0};
        for (int i = 0; i < v.ncpu; i++) {
            int k = !strcmp(gCpuType[i], "P") ? 0 : !strcmp(gCpuType[i], "E") ? 1 : 2;
            A[k] += v.acnt[i]; M[k] += v.mcnt[i]; n[k]++;
            double f = v.mcnt[i] ? (double)v.acnt[i] / v.mcnt[i] * gTsc / 1e6 : 0;
            if (v.mcnt[i] > ticks * 0.02 && f > mx[k]) mx[k] = f;   // max over cores busy >= 2 %
        }
        char buf[512]; int o = 0;
        struct timeval tv; gettimeofday(&tv, NULL); struct tm tm; localtime_r(&tv.tv_sec, &tm);
        if (!line) o += snprintf(buf + o, sizeof buf - o, "%02d:%02d:%02d ", tm.tm_hour, tm.tm_min, tm.tm_sec);
        for (int k = 0; k < 3; k++) {
            if (!n[k]) continue;
            double f = M[k] > 0 ? A[k] / M[k] * gTsc / 1e6 : 0, busy = M[k] / (ticks * n[k]) * 100;
            o += snprintf(buf + o, sizeof buf - o, "%s=%.0f/%.0fMHz@%.0f%% ", cl[k], f, mx[k], busy);
        }
        o += snprintf(buf + o, sizeof buf - o, "pkg=%.1fW cores=%.1fW gt=%.1fW c0any=%.0f%% lim=%s",
                      v.pkgE * eunit / dt, v.ppE * eunit / dt, v.gtE * eunit / dt, v.iac0 / ticks * 100, v.lim[0] ? v.lim : "-");
        puts(buf);
        if (cores)
            for (int i = 0; i < v.ncpu; i++)
                printf("   cpu%-2d %-3s C0=%3.0f%% C6=%3.0f%% C7=%3.0f%% eff=%5.0fMHz\n", i, gCpuType[i], v.mcnt[i] / ticks * 100,
                       v.c6[i] / ticks * 100, v.c7[i] / ticks * 100, v.mcnt[i] ? (double)v.acnt[i] / v.mcnt[i] * gTsc / 1e6 : 0);
        fflush(stdout);
        if (line) break;
    }
    return 0;
}

// ---- burst: one thread, returns first-chunk and steady MHz ----
static void burst(int ms, int chunk_us, int qos, double *first, double *steady, coreid *where, double *hz_iter) {
    uint64_t iters = (uint64_t)(chunk_us * 1e-6 * 3.0e9 / CYC_PER_ITER); if (iters < 4) iters = 4;
    int n = ms * 1000 / chunk_us; if (n < 4) n = 4;
    worker w = { n, iters, qos, calloc(n, sizeof(sample)), 0, NULL };
    pthread_t th; pthread_create(&th, NULL, run, &w); pthread_join(th, NULL);
    *first = w.ns ? w.s[0].mhz : 0;
    int h = w.ns / 2; double *v = calloc(w.ns + 1, sizeof(double)); int m = 0;
    for (int i = h; i < w.ns; i++) v[m++] = w.s[i].mhz;
    qsort(v, m, sizeof(double), cmpd);
    *steady = m ? v[m / 2] : 0;
    if (w.ns) *where = w.s[w.ns - 1].c;
    (void)hz_iter; free(v); free(w.s);
}

static void usage(void) {
    fprintf(stderr, "usage: cpufreq [-t threads] [-d ms] [-c chunk_us] [-q bg|util|ui] [-w interval_ms] [--line] [--smc]\n"
                    "       cpufreq --ior|--ior-cores [interval_ms>=1000] [count] | --ior-line [interval_ms]\n");
    exit(2);
}

int main(int argc, char **argv) {
    mach_timebase_info_data_t tb; mach_timebase_info(&tb); gNsPerTick = (double)tb.numer / tb.denom;
    uint32_t r[4]; cpuid(0, 0, r); if (r[0] < 0x1F) gTopoLeaf = 0x0B;
    int threads = 1, ms = 400, chunk_us = 500, qos = 0, watch = 0, line = 0, smc = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-t") && i + 1 < argc) threads = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-d") && i + 1 < argc) ms = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-c") && i + 1 < argc) chunk_us = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-w") && i + 1 < argc) watch = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-q") && i + 1 < argc) { i++; qos = !strcmp(argv[i], "bg") ? 1 : !strcmp(argv[i], "util") ? 2 : !strcmp(argv[i], "ui") ? 3 : 0; }
        else if (!strcmp(argv[i], "--line")) line = 1;
        else if (!strcmp(argv[i], "--smc")) smc = 1;
        else if (!strcmp(argv[i], "--ior") || !strcmp(argv[i], "--ior-cores") || !strcmp(argv[i], "--ior-line")) {
            int cores = !strcmp(argv[i], "--ior-cores"), ln = !strcmp(argv[i], "--ior-line");
            int ims = (i + 1 < argc && argv[i + 1][0] != '-') ? atoi(argv[++i]) : (ln ? 1000 : 2000);
            int cnt = (i + 1 < argc && argv[i + 1][0] != '-') ? atoi(argv[++i]) : 0;
            if (ims < 1000) ims = 1000;
            return ior_run(ims, ln ? 1 : cnt, cores, ln);
        }
        else usage();
    }
    if (threads < 1 || threads > 64 || ms < 5 || chunk_us < 50) usage();
    if (smc && smc_open()) { fprintf(stderr, "AppleSMC not available\n"); smc = 0; }
    char sb[160] = "";

    if (line || watch) {
        for (;;) {
            double f, s; coreid c = {0};
            if (smc) smc_line(sb, sizeof sb);           // power/temp BEFORE the burst (idle-state view)
            burst(line ? 40 : 40, 250, qos, &f, &s, &c, NULL);
            if (line) { printf("cpu=%.0f/%.0fMHz/%s%s%s\n", s, f, tname(c), smc ? " " : "", sb); fflush(stdout); return 0; }
            struct timeval tv; gettimeofday(&tv, NULL); struct tm tm; localtime_r(&tv.tv_sec, &tm);
            printf("%02d:%02d:%02d.%03d steady=%5.0fMHz first=%5.0fMHz core=%s/apic%u %s\n", tm.tm_hour, tm.tm_min, tm.tm_sec,
                   (int)(tv.tv_usec / 1000), s, f, tname(c), c.apic, sb);
            fflush(stdout);
            usleep((useconds_t)watch * 1000);
        }
    }

    uint64_t iters = (uint64_t)(chunk_us * 1e-6 * 3.0e9 / CYC_PER_ITER); if (iters < 4) iters = 4;
    int n = ms * 1000 / chunk_us;
    worker *w = calloc(threads, sizeof(worker)); pthread_t *th = calloc(threads, sizeof(pthread_t));
    volatile int go = 0;
    if (smc) smc_line(sb, sizeof sb);
    for (int i = 0; i < threads; i++) { w[i] = (worker){ n, iters, qos, calloc(n, sizeof(sample)), 0, &go }; pthread_create(&th[i], NULL, run, &w[i]); }
    go = 1;
    for (int i = 0; i < threads; i++) pthread_join(th[i], NULL);
    char sa[160] = ""; if (smc) smc_line(sa, sizeof sa);

    // aggregate per core
    typedef struct { coreid c; double *v; int n, cap; } agg;
    agg A[128]; int na = 0;
    for (int t = 0; t < threads; t++)
        for (int i = 0; i < w[t].ns; i++) {
            sample *s = &w[t].s[i]; int k;
            for (k = 0; k < na; k++) if (A[k].c.apic == s->c.apic) break;
            if (k == na) { if (na == 128) continue; A[na] = (agg){ s->c, malloc(64 * sizeof(double)), 0, 64 }; na++; }
            if (A[k].n == A[k].cap) { A[k].cap *= 2; A[k].v = realloc(A[k].v, A[k].cap * sizeof(double)); }
            A[k].v[A[k].n++] = s->mhz;
        }
    for (int i = 0; i < na; i++) for (int j = i + 1; j < na; j++) if (A[j].c.apic < A[i].c.apic) { agg x = A[i]; A[i] = A[j]; A[j] = x; }
    printf("threads=%d dur=%dms chunk=%dus qos=%s\n", threads, ms, chunk_us, qos == 1 ? "background" : qos == 2 ? "utility" : qos == 3 ? "user-interactive" : "default");
    printf("%-6s %-4s %7s %8s %8s %8s\n", "apic", "type", "chunks", "median", "p90", "max");
    double sumP = 0, sumE = 0, sumL = 0; int nP = 0, nE = 0, nL = 0;
    for (int i = 0; i < na; i++) {
        qsort(A[i].v, A[i].n, sizeof(double), cmpd);
        double med = A[i].v[A[i].n / 2], p90 = A[i].v[(A[i].n * 9) / 10], mx = A[i].v[A[i].n - 1];
        printf("%-6u %-4s %7d %8.0f %8.0f %8.0f\n", A[i].c.apic, tname(A[i].c), A[i].n, med, p90, mx);
        if (A[i].n >= 3) {
            if (A[i].c.type == 0x40) { sumP += med; nP++; } else if (A[i].c.native == 0x2) { sumL += med; nL++; } else { sumE += med; nE++; }
        }
    }
    printf("cluster median-of-medians avg: P=%.0f (%d cores) E=%.0f (%d) LPE=%.0f (%d) MHz\n",
           nP ? sumP / nP : 0, nP, nE ? sumE / nE : 0, nE, nL ? sumL / nL : 0, nL);
    if (threads == 1 && w[0].ns >= 8) {
        printf("ramp (first chunks, MHz):");
        for (int i = 0; i < 8; i++) printf(" %.0f", w[0].s[i].mhz);
        printf("\n");
    }
    if (smc) printf("smc before: %s\nsmc after:  %s\n", sb, sa);
    return 0;
}
