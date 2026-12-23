// acsample2: read-only, no-root sampler for the charger plug/unplug slowdown. No sysctl is ever written.
// Usage: acsample2 <outdir> <seconds 1..60>
// Reads by exact name only (the debug tree is never enumerated): debug.xegfx_gt, debug.hphwp.edp, debug.hphwp.status,
// debug.hphwp.unplug, debug.hpecwake.status.
// Every 25 ms: CPU clock (short multiply chain on the current CPU), GPU clock, AC notify count.
// Every 50 ms: limit reasons, PROCHOT# (0x1B1), PL4, MMIO PL1/PL2, PSys limit (0x65C), watts from the energy counters.
// Every 500 ms: HWP requests of all CPUs (hwp.txt).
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
int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: acsample2 <outdir> <seconds 1..60>\n"); return 2; }
    int secs = atoi(argv[2]); if (secs < 1 || secs > 60) { fprintf(stderr, "seconds must be 1..60\n"); return 2; }
    char path[1200], s[32];
    snprintf(path, sizeof path, "%s/samples.csv", argv[1]); FILE *f = fopen(path, "w");
    snprintf(path, sizeof path, "%s/recorder.txt", argv[1]); FILE *rec = fopen(path, "w");
    snprintf(path, sizeof path, "%s/hwp.txt", argv[1]); FILE *hw = fopen(path, "w");
    if (!f || !rec || !hw) { perror("open"); return 1; }
    fprintf(f, "time,ms,late_ms,cpu,cpu_mhz,cpu_busy_pct,gt_act,gt_req,gt_min,gt_idle,ac_notifies,lim64F,gt0_limits,therm1B1,psys65C,pl4_w,mmio_pl1_w,mmio_pl2_w,pkg_w,ia_w,gt_w,psys_w\n");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    const uint64_t t0 = ns(), step = 25000000ULL; uint64_t next = t0, dump = 0; long ac = -1; char tail[320];
    for (int i = 0; next < t0 + (uint64_t)secs * 1000000000ULL; i++) {
        uint64_t now = ns(); double late = (double)(now - next) / 1e6; int cpu, mhz = cpu_mhz(&cpu), busy = cpu_busy(); stamp(s, sizeof s);
        const char *g = get("debug.xegfx_gt"); char *nl = strchr(B, '\n'); if (nl) *nl = 0;
        long act = after(g, "act ", 10), req = after(g, "req ", 10), min = after(g, "min ", 10);
        size_t gl0 = strlen(g); while (gl0 && g[gl0 - 1] == ' ') gl0--;
        int idle = gl0 > 1 && g[gl0 - 1] == 'r' && g[gl0 - 2] == ' ';
        get("debug.hpecwake.status"); const char *q = strstr(B, "notify totals"); q = q ? strstr(q, " AC ") : NULL;
        long n = q ? strtol(q + 4, NULL, 10) : -1;
        if (ac >= 0 && n > ac) { printf("%s AC event seen\n", s); fflush(stdout); dump = now + 3600000000ULL; }
        ac = n;
        if (i % 2 == 0) {
            const char *e = get("debug.hphwp.edp"); unsigned a = 0, b = 0; long w1 = -1, w2 = -1;
            const char *m = strstr(e, " 59A0: "); if (m && sscanf(m + 7, "%x %x", &a, &b) == 2) { w1 = (long)(a & 0x7FFF) / 8; w2 = (long)(b & 0x7FFF) / 8; }
            double pk = -1, ia = -1, gt = -1, ps = -1; const char *p = strstr(e, "POWER(over "); if (p && (p = strstr(p, "pkg="))) sscanf(p, "pkg=%lfW ia=%lfW gt=%lfW psys=%lfW", &pk, &ia, &gt, &ps);
            unsigned long long psl = 0; p = strstr(e, " 65C=0x"); if (p) psl = strtoull(p + 7, NULL, 16);
            snprintf(tail, sizeof tail, "0x%lx,0x%lx,0x%lx,0x%llx,%ld,%ld,%ld,%.1f,%.1f,%.1f,%.1f", after(e, " 64F=0x", 16), after(e, "(1381A8)=0x", 16),
                     after(e, " 1B1=0x", 16), psl, after(e, "PL4(601)=", 10), w1, w2, pk, ia, gt, ps);
        } else snprintf(tail, sizeof tail, ",,,,,,,,,,");
        fprintf(f, "%s,%llu,%.1f,%d,%d,%d,%ld,%ld,%ld,%d,%ld,%s\n", s, (now - t0) / 1000000ULL, late, cpu, mhz, busy, act, req, min, idle, n, tail);
        if (i % 20 == 5) {
            fprintf(hw, "=== %s\n", s); get("debug.hphwp.status");
            for (char *l = strtok(B, "\n"); l; l = strtok(NULL, "\n")) if (!strncmp(l, "CPU", 3) || !strncmp(l, "HWP_PKG", 7)) fprintf(hw, "%s\n", l);
        }
        if (dump && now >= dump) { dump = 0; fprintf(rec, "=== %s\n%s\n", s, get("debug.hphwp.unplug")); fflush(rec); }
        next += step; now = ns(); if (now < next) usleep((useconds_t)((next - now) / 1000));
        else while (next + step < now) next += step;   // after a stall: skip, the lateness is already recorded
    }
    if (dump) fprintf(rec, "=== end\n%s\n", get("debug.hphwp.unplug"));
    fclose(f); fclose(rec); fclose(hw); return 0;
}
