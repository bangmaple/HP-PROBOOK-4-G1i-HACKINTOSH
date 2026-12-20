// stb: single-thread placement / speed / memory microbenchmarks for the HP ProBook 4 G1i (255H).
// No root, no sysctl, no MSR. CPU identity comes from CPUID leaf 0xB (x2APIC id of the running core),
// because XNU leaves TSC_AUX at 0 (rdpid always 0 here).
//
//   stb place <imul|fma|zlib|chase|stream> <seconds> [qos: def|ui|in|ut|bg] [chunk_us]
//        one thread runs the kernel in ~chunk_us pieces; per piece it records the APIC id and TSC time.
//        Prints per-CPU share of wall time, work rate (relative speed), and migrations.
//   stb lat                     pointer-chase latency sweep 16 KiB .. 1 GiB (random cycle, 64 B lines)
//   stb bw [threads]            read / copy / triad bandwidth on 1 GiB buffers
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <pthread.h>
#include <immintrin.h>
#include <mach/mach_time.h>
#include <sys/qos.h>
#include <zlib.h>
#include <mach/mach.h>
#include <mach/processor_info.h>

static double now_s(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1e9;
}
static inline unsigned apic_id(void) {
    unsigned a, b, c, d;
    __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(0xB), "c"(0));
    return d;
}
// APIC -> logical CPU, from `sysctl debug.hphwp.status` on this machine.
static int apic2cpu(unsigned a) {
    static const int map[] = {0, 8, 16, 18, 20, 22, 24, 26, 28, 30, 32, 40, 48, 56, 64, 66};
    for (int i = 0; i < 16; i++) if ((unsigned)map[i] == a) return i;
    return -1;
}
static const char *cls(int cpu) {
    if (cpu == 0 || cpu == 1 || (cpu >= 10 && cpu <= 13)) return "P";
    if (cpu >= 2 && cpu <= 9) return "E";
    if (cpu == 14 || cpu == 15) return "LP";
    return "?";
}

// ---- kernels: each returns a work count for `iters` iterations ----
static volatile uint64_t sink;
static uint64_t k_imul(uint64_t iters) {          // dependent IMUL chain: 3-cycle latency per op
    uint64_t x = 0x9E3779B97F4A7C15ull | 1;
    for (uint64_t i = 0; i < iters; i++) {
        __asm__ volatile("imul %0, %0\n imul %0, %0\n imul %0, %0\n imul %0, %0" : "+r"(x));
    }
    sink = x; return iters * 4;
}
__attribute__((target("avx2,fma")))
static uint64_t k_fma(uint64_t iters) {           // 10 independent 256-bit FMA chains (throughput-bound)
    __m256 a0 = _mm256_set1_ps(1.0f), a1 = a0, a2 = a0, a3 = a0, a4 = a0, a5 = a0, a6 = a0, a7 = a0, a8 = a0, a9 = a0;
    const __m256 m = _mm256_set1_ps(0.999999f), c = _mm256_set1_ps(1e-7f);
    for (uint64_t i = 0; i < iters; i++) {
        a0 = _mm256_fmadd_ps(a0, m, c); a1 = _mm256_fmadd_ps(a1, m, c); a2 = _mm256_fmadd_ps(a2, m, c);
        a3 = _mm256_fmadd_ps(a3, m, c); a4 = _mm256_fmadd_ps(a4, m, c); a5 = _mm256_fmadd_ps(a5, m, c);
        a6 = _mm256_fmadd_ps(a6, m, c); a7 = _mm256_fmadd_ps(a7, m, c); a8 = _mm256_fmadd_ps(a8, m, c);
        a9 = _mm256_fmadd_ps(a9, m, c);
        __asm__ volatile("" : "+x"(a0), "+x"(a1), "+x"(a2), "+x"(a3), "+x"(a4), "+x"(a5), "+x"(a6), "+x"(a7), "+x"(a8), "+x"(a9));
    }
    __m256 s = _mm256_add_ps(_mm256_add_ps(_mm256_add_ps(a0, a1), _mm256_add_ps(a2, a3)),
                             _mm256_add_ps(_mm256_add_ps(a4, a5), _mm256_add_ps(_mm256_add_ps(a6, a7), _mm256_add_ps(a8, a9))));
    float f[8]; _mm256_storeu_ps(f, s); sink = (uint64_t)f[0]; return iters * 10;
}
static uint64_t *chase_buf; static size_t chase_n; static uint64_t chase_pos;
static void chase_init(size_t bytes) {            // random single cycle over 64 B lines
    size_t n = bytes / 64; chase_n = n;
    chase_buf = aligned_alloc(4096, n * 64);
    size_t *perm = malloc(n * sizeof(size_t));
    for (size_t i = 0; i < n; i++) perm[i] = i;
    srandom(12345);
    for (size_t i = n - 1; i > 0; i--) { size_t j = ((size_t)random() << 31 ^ random()) % (i + 1); size_t t = perm[i]; perm[i] = perm[j]; perm[j] = t; }
    for (size_t i = 0; i < n; i++) chase_buf[perm[i] * 8] = perm[(i + 1) % n] * 8;
    free(perm); chase_pos = 0;
}
static uint64_t k_chase(uint64_t iters) {
    uint64_t p = chase_pos;
    for (uint64_t i = 0; i < iters; i++) p = chase_buf[p];
    chase_pos = p; return iters;
}
static double *sa, *sb, *sc; static size_t sn;
static uint64_t k_stream(uint64_t iters) {        // triad over a 64 MiB set (DRAM-bound), iters = elements
    static size_t off;
    for (uint64_t i = 0; i < iters; i++) { size_t j = (off + i) % sn; sa[j] = sb[j] + 3.0 * sc[j]; }
    off = (off + iters) % sn; return iters;
}

static unsigned char zin[1 << 20], zout[(1 << 20) + 4096];
static uint64_t k_zlib(uint64_t iters) {          // GB-like integer work: deflate level 6 of 64 KiB text-ish blocks
    static int init; static size_t off;
    if (!init) { const char *w[] = {"the ", "quick ", "brown ", "fox ", "jumps ", "over ", "lazy ", "dog ", "1234 ", "\n"};
        srandom(7); for (size_t i = 0; i < sizeof zin;) { const char *x = w[random() % 10]; size_t l = strlen(x);
            for (size_t j = 0; j < l && i < sizeof zin; j++) zin[i++] = x[j]; } init = 1; }
    for (uint64_t i = 0; i < iters; i++) { uLongf ol = sizeof zout; compress2(zout, &ol, zin + off, 65536, 6); off = (off + 65536) % (sizeof zin - 65536); }
    return iters;
}

static void set_qos(const char *q) {
    qos_class_t c = QOS_CLASS_DEFAULT;
    if (!q || !strcmp(q, "def")) return;           // leave inherited (what a CLI benchmark gets)
    if (!strcmp(q, "ui")) c = QOS_CLASS_USER_INTERACTIVE;
    else if (!strcmp(q, "in")) c = QOS_CLASS_USER_INITIATED;
    else if (!strcmp(q, "ut")) c = QOS_CLASS_UTILITY;
    else if (!strcmp(q, "bg")) c = QOS_CLASS_BACKGROUND;
    pthread_set_qos_class_self_np(c, 0);
}

// STB_TR=1 (v054): per class-transition stats. gap = off-CPU time between the last whole chunk on the old core and the
// first whole chunk on the new one (includes the chunk split by the migration). Also counts same-core stalls (chunk
// > 3x expected: preempted and resumed on the same core) and, once per second, how many P cores were idle (ticks).
static int pidle_now(double *idleP) {   // idle fraction summed over P cores since the last call
    static unsigned prev[16][CPU_STATE_MAX]; static int have;
    natural_t n; processor_info_array_t a; mach_msg_type_number_t cnt;
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &n, &a, &cnt)) return -1;
    processor_cpu_load_info_t l = (processor_cpu_load_info_t)a; double s = 0;
    for (unsigned i = 0; i < n && i < 16; i++) {
        unsigned d[CPU_STATE_MAX], tot = 0;
        for (int k = 0; k < CPU_STATE_MAX; k++) { d[k] = l[i].cpu_ticks[k] - prev[i][k]; prev[i][k] = l[i].cpu_ticks[k]; tot += d[k]; }
        if (cls(i)[0] == 'P' && tot) s += (double)d[CPU_STATE_IDLE] / tot;
    }
    vm_deallocate(mach_task_self(), (vm_address_t)a, cnt * sizeof(int));
    int r = have; have = 1; *idleP = s; return r;
}
static int place(int argc, char **argv) {
    const char *k = argc > 2 ? argv[2] : "imul";
    double secs = argc > 3 ? atof(argv[3]) : 10;
    set_qos(argc > 4 ? argv[4] : "def");
    double chunk = (argc > 5 ? atof(argv[5]) : 1000) * 1e-6;
    uint64_t (*fn)(uint64_t) = k_imul;
    if (!strcmp(k, "fma")) fn = k_fma;
    else if (!strcmp(k, "zlib")) fn = k_zlib;
    else if (!strcmp(k, "chase")) { chase_init(8u << 20); fn = k_chase; }   // 8 MiB: L3-resident on P, misses E L2
    else if (!strcmp(k, "stream")) { sn = 64u << 17; sa = malloc(sn * 8); sb = malloc(sn * 8); sc = malloc(sn * 8);
        for (size_t i = 0; i < sn; i++) { sa[i] = 0; sb[i] = 1; sc[i] = 2; } fn = k_stream; }
    // calibrate iters per chunk
    uint64_t it = 1000; double t0, t1;
    for (;;) { t0 = now_s(); fn(it); t1 = now_s(); if (t1 - t0 > chunk / 4) break; it *= 2; }
    it = (uint64_t)(it * chunk / (t1 - t0)); if (!it) it = 1;
    double tcpu[16] = {0}, wcpu[16] = {0}; long ncpu[16] = {0}; long mig = 0, other = 0; int last = -1;
    double st_len[3] = {0}, st_max[3] = {0}, st_start = 0; long st_n[3] = {0}; int st_cls = -1;   // stints per class
    double start = now_s(), end = start + secs, tot_w = 0;
    const int tr = getenv("STB_TR") != NULL; double last_end = 0; int last_k = -1, last_c = -1;
    long tn[3][3] = {{0}}; double tg[3][3] = {{0}}; long th[3][3][5] = {{{0}}};   // from x to: count, gap sum, gap histogram
    long stall_n = 0; double stall_t = 0, pidle_sum = 0, pidle_min = 99; int pidle_n = 0; double pidle_next = start + 1, pi;
    if (tr) pidle_now(&pi);
    while ((t0 = now_s()) < end) {
        int c0 = apic2cpu(apic_id());
        uint64_t w = fn(it);
        int c1 = apic2cpu(apic_id());
        t1 = now_s();
        if (c0 < 0 || c0 != c1) { other++; if (c1 != last) mig++; last = c1; continue; }   // migrated mid-chunk
        if (c0 != last && last >= 0) mig++;
        if (tr) { int k = cls(c0)[0] == 'P' ? 0 : cls(c0)[0] == 'E' ? 1 : 2;
            if (last_c >= 0 && c0 != last_c) { double g = t0 - last_end; tn[last_k][k]++; tg[last_k][k] += g;
                th[last_k][k][g < 1e-4 ? 0 : g < 5e-4 ? 1 : g < 2e-3 ? 2 : g < 1e-2 ? 3 : 4]++; }
            else if (last_c == c0 && t1 - t0 > 3 * chunk) { stall_n++; stall_t += t1 - t0 - chunk; }
            last_k = k; last_c = c0; last_end = t1;
            if (t1 >= pidle_next) { if (pidle_now(&pi) > 0) { pidle_sum += pi; pidle_n++; if (pi < pidle_min) pidle_min = pi; } pidle_next += 1; } }
        { int k = cls(c0)[0] == 'P' ? 0 : cls(c0)[0] == 'E' ? 1 : 2;
          if (k != st_cls) { if (st_cls >= 0) { double l = t0 - st_start; st_len[st_cls] += l; st_n[st_cls]++; if (l > st_max[st_cls]) st_max[st_cls] = l; }
                             st_cls = k; st_start = t0; } }
        if (getenv("STB_TL")) {   // timeline: per-second ms on P/E/LP
            static double tl[3], tl_next; static int sec;
            if (!tl_next) tl_next = start + 1;
            tl[cls(c0)[0] == 'P' ? 0 : cls(c0)[0] == 'E' ? 1 : 2] += t1 - t0;
            if (t1 >= tl_next) { printf("t=%2d P %4.0f E %4.0f LP %4.0f ms\n", sec++, tl[0] * 1e3, tl[1] * 1e3, tl[2] * 1e3); tl[0] = tl[1] = tl[2] = 0; tl_next += 1; }
        }
        last = c0; tcpu[c0] += t1 - t0; wcpu[c0] += w; ncpu[c0]++; tot_w += w;
    }
    double wall = now_s() - start, ttot = 0, pk = 0;
    for (int i = 0; i < 16; i++) { ttot += tcpu[i]; if (tcpu[i] > 0.05 && strcmp(cls(i), "P") == 0 && wcpu[i] / tcpu[i] > pk) pk = wcpu[i] / tcpu[i]; }
    printf("kernel=%s qos=%s wall=%.1fs chunk=%.0fus migrations=%ld split_chunks=%ld total_rate=%.4g/s\n",
           k, argc > 4 ? argv[4] : "def", wall, chunk * 1e6, mig, other, tot_w / wall);
    double sh[3] = {0};
    for (int i = 0; i < 16; i++) if (ncpu[i]) {
        double r = wcpu[i] / tcpu[i];
        printf("  cpu%-2d %-2s time %5.1f%%  rate %.4g/s  (%.0f%% of best P)\n", i, cls(i), 100 * tcpu[i] / wall, r, pk ? 100 * r / pk : 0);
        sh[cls(i)[0] == 'P' ? 0 : cls(i)[0] == 'E' ? 1 : 2] += tcpu[i];
    }
    printf("  share: P %.1f%%  E %.1f%%  LP %.1f%%  lost(off-cpu/migrating) %.1f%%  throughput vs all-on-best-P %.1f%%\n",
           100 * sh[0] / wall, 100 * sh[1] / wall, 100 * sh[2] / wall, 100 * (wall - ttot) / wall, pk ? 100 * tot_w / wall / pk : 0);
    const char *cn[] = {"P", "E", "LP"};
    for (int k = 0; k < 3; k++) if (st_n[k]) printf("  stints on %-2s: %ld, mean %.1f ms, max %.0f ms\n", cn[k], st_n[k], 1e3 * st_len[k] / st_n[k], 1e3 * st_max[k]);
    if (tr) {
        printf("  core changes by class (gap = off-cpu incl. split chunk; buckets <0.1 / <0.5 / <2 / <10 / >=10 ms):\n");
        for (int a = 0; a < 3; a++) for (int b = 0; b < 3; b++) if (tn[a][b])
            printf("    %-2s->%-2s %5ld  mean gap %.3f ms  [%ld %ld %ld %ld %ld]\n", cn[a], cn[b], tn[a][b], 1e3 * tg[a][b] / tn[a][b],
                   th[a][b][0], th[a][b][1], th[a][b][2], th[a][b][3], th[a][b][4]);
        printf("  same-core stalls (chunk > 3x): %ld, %.1f ms total\n", stall_n, 1e3 * stall_t);
        if (pidle_n) printf("  idle P cores (per-second avg over the run): mean %.2f of 6, min %.2f\n", pidle_sum / pidle_n, pidle_min);
    }
    return 0;
}

static int lat(void) {
    size_t sizes[] = {16 << 10, 32 << 10, 40 << 10, 64 << 10, 256 << 10, 1 << 20, 2 << 20, 3 << 20, 8 << 20, 16 << 20, 22 << 20, 32 << 20, 64 << 20, 256 << 20, 1024u << 20};
    for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; i++) {
        chase_init(sizes[i]);
        uint64_t n = chase_n * 4 < 20000000 ? 20000000 : chase_n * 4;
        k_chase(chase_n);                                   // warm
        int c0 = apic2cpu(apic_id()); double t0 = now_s(); k_chase(n); double t1 = now_s(); int c1 = apic2cpu(apic_id());
        printf("%8zu KiB  %7.2f ns/load  (cpu %d%s -> %d)\n", sizes[i] >> 10, (t1 - t0) * 1e9 / n, c0, cls(c0), c1);
        free(chase_buf);
    }
    return 0;
}

typedef struct { double *a, *b, *c; size_t n; int op; double gbs; } bwarg;
static void *bw_thr(void *p) {
    bwarg *x = p; double best = 0;
    for (int r = 0; r < 5; r++) {
        double t0 = now_s(), s = 0; size_t n = x->n;
        if (x->op == 0) { for (size_t i = 0; i < n; i++) s += x->a[i]; sink = (uint64_t)s; }
        else if (x->op == 1) memcpy(x->b, x->a, n * 8);
        else for (size_t i = 0; i < n; i++) x->a[i] = x->b[i] + 3.0 * x->c[i];
        double t = now_s() - t0, bytes = n * 8.0 * (x->op == 0 ? 1 : x->op == 1 ? 2 : 3);
        if (bytes / t > best) best = bytes / t;
    }
    x->gbs = best / 1e9; return 0;
}
static int bw(int nt) {
    const char *nm[] = {"read", "copy(memcpy)", "triad"};
    size_t per = (512u << 20) / 8 / nt;
    bwarg *args = calloc(nt, sizeof *args); pthread_t *th = calloc(nt, sizeof *th);
    for (int t = 0; t < nt; t++) { args[t].n = per; args[t].a = malloc(per * 8); args[t].b = malloc(per * 8); args[t].c = malloc(per * 8);
        for (size_t i = 0; i < per; i++) { args[t].a[i] = 1; args[t].b[i] = 2; args[t].c[i] = 3; } }
    for (int op = 0; op < 3; op++) {
        for (int t = 0; t < nt; t++) { args[t].op = op; pthread_create(&th[t], 0, bw_thr, &args[t]); }
        double sum = 0; for (int t = 0; t < nt; t++) { pthread_join(th[t], 0); sum += args[t].gbs; }
        printf("threads=%d %-13s %.1f GB/s\n", nt, nm[op], sum);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "place")) return place(argc, argv);
    if (argc > 1 && !strcmp(argv[1], "lat")) return lat();
    if (argc > 1 && !strcmp(argv[1], "bw")) return bw(argc > 2 ? atoi(argv[2]) : 1);
    fprintf(stderr, "usage: stb place <imul|fma|zlib|chase|stream> <sec> [def|ui|in|ut|bg] [chunk_us] | stb lat | stb bw [threads]\n");
    return 1;
}
