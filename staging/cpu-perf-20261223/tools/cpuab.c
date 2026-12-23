// cpuab: small CPU work/latency benchmark with a built-in temperature stop. User space only, no root, no MSR.
//   cpuab burst <seconds>             8 ms of work every 150 ms: wall time per burst (shows clock ramp / EPP effect)
//   cpuab run <threads> <seconds>     throughput in Mops/s
//   options: --stop C (default 100, max 103), hard limit 60 s
// Temperature = package sensor from sysctl debug.hphwp.status ("pkg=NNC"), read every 250 ms. Unreadable -> no load.
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>
#include <sys/qos.h>

static atomic_int gStop;
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static int pkgTemp(void) {
    static char b[16384];
    size_t n = sizeof b - 1;
    if (sysctlbyname("debug.hphwp.status", b, &n, NULL, 0)) return -1;
    b[n] = 0;
    char *p = strstr(b, " pkg=");
    int t = p ? atoi(p + 5) : -1;
    return (t > 0 && t < 130) ? t : -1;
}
// integer mix with L1/L2 loads; returns a value so it can't be dropped
static uint64_t work(uint64_t x, unsigned iters, const uint64_t *m) {
    for (unsigned i = 0; i < iters; i++) {
        x = x * 0x9E3779B97F4A7C15ULL + m[(x >> 40) & 0xFFFF];
        x ^= x >> 29;
    }
    return x;
}
static uint64_t *mem(void) {
    uint64_t *m = malloc(65536 * 8);
    if (!m) exit(1);
    for (int i = 0; i < 65536; i++) m[i] = (uint64_t)i * 0x2545F4914F6CDD1DULL;
    return m;
}
typedef struct { uint64_t n, sink; char pad[112]; } W;
static void *worker(void *a) {
    W *w = a;
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    uint64_t *m = mem(), x = (uintptr_t)a;
    while (!atomic_load_explicit(&gStop, memory_order_relaxed)) { x = work(x, 100000, m); w->n++; }
    w->sink = x;
    free(m);
    return NULL;
}
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return (x > y) - (x < y); }

int main(int c, char **v) {
    int stopC = 100, th = 1, k = 0;
    char *pos[4] = {0};
    for (int i = 1; i < c; i++) {
        if (!strcmp(v[i], "--stop") && i + 1 < c) stopC = atoi(v[++i]);
        else if (k < 4) pos[k++] = v[i];
    }
    const int burst = k == 2 && !strcmp(pos[0], "burst"), run = k == 3 && !strcmp(pos[0], "run");
    double secs = burst ? atof(pos[1]) : run ? atof(pos[2]) : 0;
    if (run) th = atoi(pos[1]);
    if ((!burst && !run) || secs <= 0 || secs > 60 || th < 1 || th > 16 || stopC < 30 || stopC > 103) {
        fprintf(stderr, "usage: cpuab burst <s> | run <threads 1..16> <s 1..60> [--stop 30..103]\n");
        return 2;
    }
    int t0 = pkgTemp();
    if (t0 < 0) { fprintf(stderr, "no package temperature, refusing to load the CPU\n"); return 3; }
    int peak = t0, hot = 0, why = 0;
    const double s = now();
    if (burst) {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
        static double d[512];
        uint64_t *m = mem(), x = 1;
        int n = 0;
        while (now() - s < secs && n < 512) {
            usleep(142000);
            double a = now();
            x = work(x, 2000000, m);
            d[n++] = (now() - a) * 1e3;
            if (n % 2 == 0) {
                int t = pkgTemp();
                if (t > peak) peak = t;
                if (t < 0 || t >= stopC) { if (++hot >= 2) { why = t < 0 ? 2 : 1; break; } } else hot = 0;
            }
        }
        qsort(d, n, sizeof *d, cmp);
        printf("burst n=%d median_ms=%.3f p90_ms=%.3f start=%dC peak=%dC stop=%s%s\n", n, d[n / 2], d[n * 9 / 10], t0, peak,
               why == 1 ? "TEMP" : why ? "NOTEMP" : "time", x ? "" : " ");
        return 0;
    }
    static W w[16];
    pthread_t p[16];
    for (int i = 0; i < th; i++) if (pthread_create(&p[i], NULL, worker, &w[i])) { th = i; break; }
    while (now() - s < secs) {
        usleep(250000);
        int t = pkgTemp();
        if (t > peak) peak = t;
        if (t < 0 || t >= stopC) { if (++hot >= 2) { why = t < 0 ? 2 : 1; break; } } else hot = 0;
    }
    atomic_store(&gStop, 1);
    const double el = now() - s;
    uint64_t n = 0;
    for (int i = 0; i < th; i++) { pthread_join(p[i], NULL); n += w[i].n; }
    printf("run threads=%d Mops_s=%.1f secs=%.2f start=%dC peak=%dC stop=%s\n", th, n * 0.1 / el, el, t0, peak,
           why == 1 ? "TEMP" : why ? "NOTEMP" : "time");
    return 0;
}
