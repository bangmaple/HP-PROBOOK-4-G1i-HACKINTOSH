// acsample: read-only, no-root sampler for the AC plug/unplug slowdown. No sysctl is ever written.
// Usage: acsample <outdir> <seconds 1..60>
// Reads by exact name only: debug.xegfx_gt, debug.hphwp.edp, debug.hphwp.unplug, debug.hphwp.mmio_pl1/2,
// debug.hpecwake.status, debug.xegfxaccel_iop_xe_*. The debug tree is never enumerated.
// Every 50 ms: CPU clock (12-60 us chain of dependent multiplies), wake-up lateness, GPU clock, AC notify count, CPU load.
// Every 150 ms: limit reasons, PL4, package watts, live MMIO PL1/PL2. Every 1 s: ps CPU times.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <pthread/qos.h>

static char B[65536];
static const char *get(const char *n) {
    size_t l = sizeof B - 1; B[0] = 0;
    if (sysctlbyname(n, B, &l, NULL, 0) != 0) { B[0] = 0; return B; }
    B[l] = 0; return B;
}
static int geti(const char *n) { int v = -1; size_t l = sizeof v; return sysctlbyname(n, &v, &l, NULL, 0) ? -1 : v; }
static uint64_t ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static long after(const char *s, const char *key, int base) {
    const char *p = strstr(s, key); return p ? strtol(p + strlen(key), NULL, base) : -1;
}
static void stamp(char *o, size_t n) {
    struct timeval t; struct tm m; gettimeofday(&t, NULL); localtime_r(&t.tv_sec, &m);
    size_t k = strftime(o, n, "%H:%M:%S", &m); snprintf(o + k, n - k, ".%03d", (int)(t.tv_usec / 1000));
}
// 8 dependent imuls = 24 cycles on P, E and LP-E cores; the clock is cycles / time.
static int cpu_mhz(int *cpu) {
    uint64_t x = 3, best = ~0ULL; uint32_t a, d, c;
    for (int r = 0; r < 3; r++) {
        uint64_t n = 800, t0 = ns();
        __asm__ volatile("1: imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n"
                         "dec %1\n jnz 1b" : "+r"(x), "+r"(n) :: "cc");
        uint64_t dt = ns() - t0; if (dt < best) best = dt;
    }
    __asm__ volatile("rdtscp" : "=a"(a), "=d"(d), "=c"(c));
    *cpu = (int)(c & 0xFFF);
    return best ? (int)(800ULL * 24 * 1000 / best) : 0;
}
static int cpu_busy(void) {   // percent of all CPUs since the last call
    static uint64_t pb, pt; host_cpu_load_info_data_t h; mach_msg_type_number_t c = HOST_CPU_LOAD_INFO_COUNT;
    static mach_port_t host; if (!host) host = mach_host_self();
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&h, &c)) return -1;
    uint64_t b = (uint64_t)h.cpu_ticks[0] + h.cpu_ticks[1] + h.cpu_ticks[3], t = b + h.cpu_ticks[2];
    int r = (pt && t > pt) ? (int)((b - pb) * 100 / (t - pt)) : -1; pb = b; pt = t; return r;
}
static const char *gDir; static volatile int gStop;
static void *ps_thread(void *a) {
    (void)a; pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0); char cmd[1200], s[32], line[512];
    snprintf(cmd, sizeof cmd, "%s/ps.txt", gDir); FILE *o = fopen(cmd, "w"); if (!o) return NULL;
    while (!gStop) {
        stamp(s, sizeof s); fprintf(o, "=== %s\n", s);
        FILE *p = popen("/bin/ps -Aceo pid=,time=,comm=", "r");
        if (p) { while (fgets(line, sizeof line, p)) fputs(line, o); pclose(p); }
        fflush(o); for (int i = 0; i < 10 && !gStop; i++) usleep(100000);
    }
    fclose(o); return NULL;
}

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: acsample <outdir> <seconds 1..60>\n"); return 2; }
    int secs = atoi(argv[2]); gDir = argv[1]; if (secs < 1 || secs > 60) { fprintf(stderr, "seconds must be 1..60\n"); return 2; }
    char path[1200], s[32]; snprintf(path, sizeof path, "%s/samples.csv", gDir); FILE *f = fopen(path, "w");
    snprintf(path, sizeof path, "%s/recorder.txt", gDir); FILE *rec = fopen(path, "w");
    if (!f || !rec) { perror("open"); return 1; }
    fprintf(f, "time,ms,late_ms,cpu,cpu_mhz,cpu_busy_pct,gt_act,gt_req,gt_min,ac_notifies,lim64F,gt0_limits,pl4_w,mmio_pl1_w,mmio_pl2_w,tgt_pl1,tgt_pl2,accel_timeouts,accel_late,power\n");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    pthread_t th; pthread_create(&th, NULL, ps_thread, NULL);
    const uint64_t t0 = ns(), step = 50000000ULL; uint64_t next = t0, dump = 0; long ac = -1; char tail[256] = ",,,,,,,,,";
    for (int i = 0; next < t0 + (uint64_t)secs * 1000000000ULL; i++) {
        uint64_t now = ns(); double late = (double)(now - next) / 1e6; int cpu, mhz = cpu_mhz(&cpu), busy = cpu_busy(); stamp(s, sizeof s);
        const char *g = get("debug.xegfx_gt"); long act = after(g, "act ", 10), req = after(g, "req ", 10), min = after(g, "min ", 10);
        long n = after(get("debug.hpecwake.status"), "BAT0 ", 10); { const char *p = strstr(B, " AC "); n = p ? strtol(p + 4, NULL, 10) : -1; }
        if (ac >= 0 && n > ac) { printf("%s AC event seen\n", s); fflush(stdout); dump = now + 3600000000ULL; }
        ac = n;
        if (i % 3 == 0) {
            const char *e = get("debug.hphwp.edp"); long lim = after(e, "64F=0x", 16), gl = after(e, "(1381A8)=0x", 16), p4 = after(e, "PL4(601)=", 10);
            long w1 = -1, w2 = -1; const char *m = strstr(e, " 59A0: "); unsigned a = 0, b = 0;
            if (m && sscanf(m + 7, "%x %x", &a, &b) == 2) { w1 = (long)(a & 0x7FFF) / 8; w2 = (long)(b & 0x7FFF) / 8; }
            char pw[96] = ""; const char *p = strstr(e, "POWER:"); if (p) { sscanf(p + 6, " %95[^\n]", pw); for (char *q = pw; *q; q++) if (*q == ',') *q = ';'; }
            snprintf(tail, sizeof tail, "0x%lx,0x%lx,%ld,%ld,%ld,%d,%d,%d,%d,%s", lim, gl, p4, w1, w2, geti("debug.hphwp.mmio_pl1"), geti("debug.hphwp.mmio_pl2"),
                     geti("debug.xegfxaccel_iop_xe_mark_timeouts"), geti("debug.xegfxaccel_iop_xe_late"), pw);
        } else snprintf(tail, sizeof tail, ",,,,,,,,,");
        fprintf(f, "%s,%llu,%.1f,%d,%d,%d,%ld,%ld,%ld,%ld,%s\n", s, (now - t0) / 1000000ULL, late, cpu, mhz, busy, act, req, min, n, tail);
        if (dump && now >= dump) { dump = 0; fprintf(rec, "=== %s\n%s\n", s, get("debug.hphwp.unplug")); fflush(rec); }   // before the next event overwrites it
        next += step; now = ns(); if (now < next) usleep((useconds_t)((next - now) / 1000));
        else while (next + step < now) next += step;   // after a stall: skip, the lateness is already recorded
    }
    fprintf(rec, "=== end\n%s\n", get("debug.hphwp.unplug"));
    gStop = 1; pthread_join(th, NULL); fclose(f); fclose(rec); return 0;
}
