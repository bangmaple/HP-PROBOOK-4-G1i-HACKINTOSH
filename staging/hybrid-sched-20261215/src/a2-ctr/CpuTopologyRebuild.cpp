#define P_CORE_MAX_COUNT 32
#define E_CORE_MAX_COUNT 64
#define MAX_CPUS_TRACKED 64
#define MAX_DIES_TRACKED 8

#define APIC_MAX 256
#define APIC_ID_UNIT 8

#include "CpuTopologyRebuild.h"
#include <i386/cpu_topology.h>
#include <i386/cpuid.h>
#include <kern/thread_call.h>
#include <kern/clock.h>
#include <stddef.h>
#include <stdint.h>
#include <Headers/kern_api.hpp>
#include <Headers/kern_efi.hpp>
#include <Headers/kern_patcher.hpp>
#include <Headers/kern_version.hpp>

// Compile-time verification against Darwin 25.5.0 (xnu-12377.121.10) offsets
static_assert(offsetof(x86_lcpu_t, next_in_core) == 0x00, "x86_lcpu.next_in_core");
static_assert(offsetof(x86_lcpu_t, next_in_die)  == 0x08, "x86_lcpu.next_in_die");
static_assert(offsetof(x86_lcpu_t, next_in_pkg)  == 0x10, "x86_lcpu.next_in_pkg");
static_assert(offsetof(x86_lcpu_t, core)         == 0x20, "x86_lcpu.core");
static_assert(offsetof(x86_lcpu_t, die)          == 0x28, "x86_lcpu.die");
static_assert(offsetof(x86_lcpu_t, package)      == 0x30, "x86_lcpu.package");
static_assert(offsetof(x86_lcpu_t, cpu)          == 0x38, "x86_lcpu.cpu");
static_assert(offsetof(x86_lcpu_t, cpu_num)      == 0x44, "x86_lcpu.cpu_num");
static_assert(offsetof(x86_lcpu_t, lnum)         == 0x48, "x86_lcpu.lnum");
static_assert(offsetof(x86_lcpu_t, pnum)         == 0x4c, "x86_lcpu.pnum");
static_assert(offsetof(x86_lcpu_t, master)       == 0x50, "x86_lcpu.master");
static_assert(offsetof(x86_lcpu_t, primary)      == 0x54, "x86_lcpu.primary");
static_assert(offsetof(x86_lcpu_t, caches)       == 0x70, "x86_lcpu.caches");

static_assert(offsetof(x86_core_t, next_in_die)  == 0x00, "x86_core.next_in_die");
static_assert(offsetof(x86_core_t, next_in_pkg)  == 0x08, "x86_core.next_in_pkg");
static_assert(offsetof(x86_core_t, die)          == 0x10, "x86_core.die");
static_assert(offsetof(x86_core_t, package)      == 0x18, "x86_core.package");
static_assert(offsetof(x86_core_t, lcpus)        == 0x20, "x86_core.lcpus");
static_assert(offsetof(x86_core_t, lcore_num)    == 0x2c, "x86_core.lcore_num");
static_assert(offsetof(x86_core_t, pcore_num)    == 0x30, "x86_core.pcore_num");
static_assert(offsetof(x86_core_t, num_lcpus)    == 0x34, "x86_core.num_lcpus");
static_assert(offsetof(x86_core_t, active_lcpus) == 0x38, "x86_core.active_lcpus");

static_assert(offsetof(x86_die_t, next_in_pkg)   == 0x00, "x86_die.next_in_pkg");
static_assert(offsetof(x86_die_t, lcpus)         == 0x08, "x86_die.lcpus");
static_assert(offsetof(x86_die_t, cores)         == 0x10, "x86_die.cores");
static_assert(offsetof(x86_die_t, package)       == 0x18, "x86_die.package");
static_assert(offsetof(x86_die_t, ldie_num)      == 0x24, "x86_die.ldie_num");
static_assert(offsetof(x86_die_t, pdie_num)      == 0x28, "x86_die.pdie_num");
static_assert(offsetof(x86_die_t, num_cores)     == 0x2c, "x86_die.num_cores");

static_assert(offsetof(x86_pkg_t, next)          == 0x00, "x86_pkg.next");
static_assert(offsetof(x86_pkg_t, lcpus)         == 0x08, "x86_pkg.lcpus");
static_assert(offsetof(x86_pkg_t, cores)         == 0x10, "x86_pkg.cores");
static_assert(offsetof(x86_pkg_t, dies)          == 0x18, "x86_pkg.dies");
static_assert(offsetof(x86_pkg_t, lpkg_num)      == 0x24, "x86_pkg.lpkg_num");
static_assert(offsetof(x86_pkg_t, ppkg_num)      == 0x28, "x86_pkg.ppkg_num");
static_assert(offsetof(x86_pkg_t, num_dies)      == 0x2c, "x86_pkg.num_dies");

// Verified Darwin 25.5.0 (xnu-12377.121.10 / 25F84) private offsets
static constexpr size_t kCpuDataThreadTypeOff    = 0x1580;
static constexpr size_t kCpuDataPhysNumOff       = 0x1628;
static constexpr size_t kProcIsSMTOff            = 0x004;
static constexpr size_t kProcPsetOff             = 0x028;
static constexpr size_t kProcCpuIdOff            = 0x048;
static constexpr size_t kProcPrimaryOff          = 0x618;
static constexpr size_t kProcSecondaryOff        = 0x620;
static constexpr size_t kPsetIdOff               = 0x000;
static constexpr size_t kPsetCpuMaskOff          = 0x028;
static constexpr size_t kPsetRecMaskOff          = 0x030;
static constexpr size_t kPsetPrimaryMapOff       = 0x070;
static constexpr size_t kPsetIsSMTOff            = 0x8b4;

// Offsets relative to _x86_validate_topology (0xffffff80003d76e0 in 25F84)
static constexpr ptrdiff_t kRelCallValidate      = 0x0b2a; // 0x3d820a
static constexpr ptrdiff_t kRelLeaCpuDataPtr     = 0x0c03; // 0x3d82e3
static constexpr ptrdiff_t kRelMovTopoParms      = 0x0c1c; // 0x3d82fc
static constexpr ptrdiff_t kRelLeaProcArray      = 0x0e11; // 0x3d84f1
static constexpr ptrdiff_t kRelCallProcSetPri    = 0x0e45; // 0x3d8525
static constexpr ptrdiff_t kRelStartCpu          = 0x0f00; // 0x3d85e0

OSDefineMetaClassAndStructors(CpuTopologyRebuild, IOService)

bool ADDPR(debugEnabled) = false;
uint32_t ADDPR(debugPrintDelay) = 0;

enum A2Mode : uint8_t {
    MODE_PERDIE    = 0, // Rebuild P+E per die; keep LPE die completely separate
    MODE_PSETONLY  = 1, // Leave x86_pkg/die/core untouched; only pair processor_set_primary in P+E pset
    MODE_UNIFYPSET = 2, // Keep LPE x86_core/die unmerged; temporarily unify L3 ptr so P->E->LPE share pset 0
    MODE_PRINTONLY = 3, // Read-only diagnostic dump (-ctrprt)
};

struct PrimaryPair {
    uint32_t sec_cpu;
    uint32_t pri_cpu;
};

struct SavedCachePtr {
    x86_lcpu_t *lcpu;
    uint32_t depth;
    x86_cpu_cache_t *orig_cache;
};

static A2Mode g_mode = MODE_PERDIE;
static bool g_smt_spoof = true;
static bool g_hide_e_core = false;
// 2.2.1 (hybrid-sched, opt-in): ctrsmt=off is honoured on CPUs without real HT (Arrow Lake).
// Then no E/LPE core is paired as an SMT secondary: all CPUs are primaries in one pset, so XNU
// places work on any idle CPU instead of only on P-cores. Default (no ctrsmt=off) = 2.2.0 behaviour.
static bool g_smt_off_req = false;
static bool g_fix_core_count = false;
static bool g_targets_ok = false;
static bool g_validate_ran = false;
static bool g_post_ran = false;
static bool g_invariants_ok = false;

static uint8_t g_orig_validate[16] {};
static uint8_t g_orig_start_cpu[14] {};
static void *g_start_cpu_addr = nullptr;
static x86_topology_parameters_t *g_topo_parms = nullptr;
static uint8_t **g_cpu_data_ptr = nullptr;
static uint8_t **g_processor_array = nullptr;
using proc_set_primary_fn_t = void (*)(void *processor, void *primary);
static proc_set_primary_fn_t g_processor_set_primary = nullptr;

// Read-only HWP/RAPL MSR diagnostic helpers (Darwin 25.6.0 / 26.7.3, strictly prologue-verified)
static constexpr intptr_t kRelCpuNumber    = +0x21410;   // _cpu_number
static constexpr intptr_t kRelMpRendezvous = +0x21420;   // _mp_rendezvous_no_intrs
static constexpr intptr_t kRelRdmsrSafe    = -0x1d5ea0;  // _rdmsr_carefully
static constexpr intptr_t kRelHwpPack      = +0x2e0ed;   // xcpm_set_pstate 27B HWP pack block

static bool g_hwp_auto_req = false;
static bool g_hwp_patched  = false;
static uint8_t g_hwp_refreshed_cpu[MAX_CPUS_TRACKED] {};

static const uint8_t kHwpPackOrig[27] = {
    0xc1, 0xe3, 0x10,             // shll   $0x10, %ebx
    0x0f, 0xb6, 0xf0,             // movzbl %al, %esi
    0xc1, 0xe6, 0x18,             // shll   $0x18, %esi
    0x48, 0x89, 0xd0,             // movq   %rdx, %rax
    0x48, 0xc1, 0xe0, 0x08,       // shlq   $0x8, %rax
    0x09, 0xde,                   // orl    %ebx, %esi
    0x48, 0x89, 0xcf,             // movq   %rcx, %rdi
    0x48, 0x09, 0xc7,             // orq    %rax, %rdi
    0x48, 0x09, 0xf7              // orq    %rsi, %rdi
};

static const uint8_t kHwpPackAuto[27] = {
    0x31, 0xdb,                   // xorl   %ebx, %ebx        (desired = 0: autonomous HWP)
    0x0f, 0xb6, 0xf0,             // movzbl %al, %esi         (esi = epp)
    0xc1, 0xe6, 0x18,             // shll   $0x18, %esi       (esi = epp << 24)
    0x83, 0xfa, 0x33,             // cmpl   $0x33, %edx       (raw_max >= 51?)
    0x72, 0x02,                   // jb     +2                (preserve LPM/thermal throttle < 51)
    0xb2, 0xff,                   // movb   $0xff, %dl        (max = 0xFF: P=82/5.1G, E=62/4.4G, LPE=25/2.5G)
    0x89, 0xd0,                   // movl   %edx, %eax        (rax = zero-extended max)
    0xc1, 0xe0, 0x08,             // shll   $0x08, %eax       (rax = max << 8)
    0x89, 0xcf,                   // movl   %ecx, %edi        (rdi = zero-extended min)
    0x09, 0xc7,                   // orl    %eax, %edi        (edi |= max << 8)
    0x09, 0xf7,                   // orl    %esi, %edi        (edi |= epp << 24)
    0x90                          // nop
};

using cpu_number_fn_t    = int (*)(void);
using mp_rendezvous_fn_t = void (*)(void (*action_func)(void *), void *arg);
using rdmsr_safe_fn_t    = int (*)(uint32_t msr, uint32_t *lo, uint32_t *hi);

static cpu_number_fn_t    g_cpu_number_fn    = nullptr;
static mp_rendezvous_fn_t g_mp_rendezvous_fn = nullptr;
static rdmsr_safe_fn_t    g_rdmsr_safe_fn    = nullptr;

struct HwpSample {
    uint32_t valid;
    uint32_t cpu;
    uint32_t apic;
    uint32_t ctype;
    uint32_t ok_mask;
    uint64_t cap771;
    uint64_t req774;
    uint64_t stat777;
    uint64_t clk19a;
};

static HwpSample g_hwp_samples[MAX_CPUS_TRACKED] {};
static char g_hwp_buf[2048] {};

static PrimaryPair g_pairs[MAX_CPUS_TRACKED] {};
static uint32_t g_pair_count = 0;
static SavedCachePtr g_saved_caches[MAX_CPUS_TRACKED] {};
static uint32_t g_saved_cache_count = 0;
static uint32_t g_total_lcpus_seen = 0;

// Static buffers & simple formatters (zero snprintf / dynamic allocation under cli)
static char g_status_buf[1024] {};
static char g_before_buf[4096] {};
static char g_after_buf[4096] {};
static char g_pset_buf[4096] {};

struct DiagBuf {
    char *buf;
    size_t cap;
    size_t len;

    void reset(char *b, size_t c) {
        buf = b;
        cap = c;
        len = 0;
        if (cap > 0) buf[0] = '\0';
    }
    void ch(char c) {
        if (len + 1 < cap) {
            buf[len++] = c;
            buf[len] = '\0';
        }
    }
    void str(const char *s) {
        if (!s) return;
        while (*s && len + 1 < cap) {
            buf[len++] = *s++;
        }
        if (cap > 0) buf[len] = '\0';
    }
    void udec(uint64_t v) {
        char tmp[24];
        size_t n = 0;
        if (v == 0) {
            ch('0');
            return;
        }
        while (v > 0 && n < sizeof(tmp)) {
            tmp[n++] = static_cast<char>('0' + (v % 10));
            v /= 10;
        }
        while (n > 0) ch(tmp[--n]);
    }
    void hex(uint64_t v, int min_digits = 1) {
        static const char kHex[] = "0123456789abcdef";
        char tmp[16];
        int n = 0;
        while (v > 0 && n < 16) {
            tmp[n++] = kHex[v & 0xf];
            v >>= 4;
        }
        while (n < min_digits && n < 16) tmp[n++] = '0';
        while (n > 0) ch(tmp[--n]);
    }
};

static DiagBuf g_sbuf {};
static DiagBuf g_bbuf {};
static DiagBuf g_abuf {};
static DiagBuf g_pbuf {};

static inline bool is_kern_ptr(const void *p) {
    return reinterpret_cast<uintptr_t>(p) >= 0xffffff8000000000ULL;
}

static inline int32_t read_le32(const uint8_t *p) {
    uint32_t v = static_cast<uint32_t>(p[0])
               | (static_cast<uint32_t>(p[1]) << 8)
               | (static_cast<uint32_t>(p[2]) << 16)
               | (static_cast<uint32_t>(p[3]) << 24);
    return static_cast<int32_t>(v);
}

static bool match_bytes(const uint8_t *p, const uint8_t *pat, size_t n) {
    for (size_t i = 0; i < n; ++i) {
        if (p[i] != pat[i]) return false;
    }
    return true;
}

extern "C" void x86_validate_topology(void);

static bool resolve_kernel_targets(void) {
    const uint8_t *base = reinterpret_cast<const uint8_t *>(reinterpret_cast<uintptr_t>(&x86_validate_topology));
    lilu_os_memcpy(g_orig_validate, base, sizeof(g_orig_validate));

    g_sbuf.str("a2=2.2.0-hwp orig_val=");
    for (size_t i = 0; i < 8; ++i) g_sbuf.hex(g_orig_validate[i], 2);

    // 1. Verify callq _x86_validate_topology inside _cpu_topology_sort
    const uint8_t *cv = base + kRelCallValidate;
    if (cv[0] != 0xe8) {
        g_sbuf.str(" FAIL:cv_op=");
        g_sbuf.hex(cv[0], 2);
        return false;
    }
    const uint8_t *cv_tgt = cv + 5 + read_le32(cv + 1);
    if (cv_tgt != base) {
        g_sbuf.str(" FAIL:cv_tgt");
        return false;
    }

    // 2. Decode _cpu_data_ptr
    const uint8_t *lcd = base + kRelLeaCpuDataPtr;
    static const uint8_t kLeaRax[] = {0x48, 0x8d, 0x05};
    if (!match_bytes(lcd, kLeaRax, 3)) {
        g_sbuf.str(" FAIL:lcd");
        return false;
    }
    g_cpu_data_ptr = reinterpret_cast<uint8_t **>(
        reinterpret_cast<uintptr_t>(lcd + 7 + read_le32(lcd + 3)));

    // 3. Decode _topoParms
    const uint8_t *mtp = base + kRelMovTopoParms;
    static const uint8_t kMovEax[] = {0x8b, 0x05};
    if (!match_bytes(mtp, kMovEax, 2)) {
        g_sbuf.str(" FAIL:mtp");
        return false;
    }
    g_topo_parms = reinterpret_cast<x86_topology_parameters_t *>(
        reinterpret_cast<uintptr_t>(mtp + 6 + read_le32(mtp + 2)));

    // 4. Decode _processor_array
    const uint8_t *lpa = base + kRelLeaProcArray;
    if (!match_bytes(lpa, kLeaRax, 3)) {
        g_sbuf.str(" FAIL:lpa");
        return false;
    }
    g_processor_array = reinterpret_cast<uint8_t **>(
        reinterpret_cast<uintptr_t>(lpa + 7 + read_le32(lpa + 3)));

    // 5. Decode _processor_set_primary
    const uint8_t *cpsp = base + kRelCallProcSetPri;
    static const uint8_t kCpspPat[] = {0x48, 0x0f, 0x44, 0xf7, 0x48, 0x89, 0x75, 0xd0, 0xe8};
    if (!match_bytes(cpsp, kCpspPat, sizeof(kCpspPat))) {
        g_sbuf.str(" FAIL:cpsp");
        return false;
    }
    g_processor_set_primary = reinterpret_cast<proc_set_primary_fn_t>(
        reinterpret_cast<uintptr_t>(cpsp + 13 + read_le32(cpsp + 9)));

    // 6. Verify _cpu_topology_start_cpu prologue
    const uint8_t *sc = base + kRelStartCpu;
    static const uint8_t kScPat[] = {0x55, 0x48, 0x89, 0xe5, 0x41, 0x56, 0x53, 0x89, 0xfb, 0x44, 0x8b, 0x35};
    if (!match_bytes(sc, kScPat, sizeof(kScPat))) {
        g_sbuf.str(" FAIL:sc");
        return false;
    }
    g_start_cpu_addr = const_cast<uint8_t *>(sc);
    lilu_os_memcpy(g_orig_start_cpu, sc, sizeof(g_orig_start_cpu));

    // 7. Optionally resolve read-only MSR diagnostic helpers (never aborts topology)
    const uint8_t *cn = base + kRelCpuNumber;
    static const uint8_t kCnPat[] = {0x55, 0x48, 0x89, 0xe5, 0x65, 0x8b, 0x04, 0x25, 0x20, 0x00, 0x00, 0x00, 0x5d, 0xc3};
    if (match_bytes(cn, kCnPat, sizeof(kCnPat))) {
        g_cpu_number_fn = reinterpret_cast<cpu_number_fn_t>(const_cast<uint8_t *>(cn));
    }
    const uint8_t *mp = base + kRelMpRendezvous;
    static const uint8_t kMpPat[] = {0x55, 0x48, 0x89, 0xe5, 0x48, 0x89, 0xf1, 0x48, 0x89, 0xfe, 0x48, 0x8d, 0x3d};
    if (match_bytes(mp, kMpPat, sizeof(kMpPat))) {
        g_mp_rendezvous_fn = reinterpret_cast<mp_rendezvous_fn_t>(const_cast<uint8_t *>(mp));
    }
    const uint8_t *rc = base + kRelRdmsrSafe;
    static const uint8_t kRcPat[] = {0x89, 0xf9, 0x48, 0x89, 0xd7, 0x0f, 0x32, 0x89, 0x06, 0x89, 0x17, 0x31, 0xc0, 0xc3};
    if (match_bytes(rc, kRcPat, sizeof(kRcPat))) {
        g_rdmsr_safe_fn = reinterpret_cast<rdmsr_safe_fn_t>(const_cast<uint8_t *>(rc));
    }

    g_sbuf.str(" targets=OK tp_delta=");
    g_sbuf.udec(reinterpret_cast<uintptr_t>(g_topo_parms) - reinterpret_cast<uintptr_t>(&x86_pkgs));
    return true;
}

static void dump_topology(DiagBuf &db, const char *tag) {
    db.str(tag);
    i386_cpu_info_t *info = cpuid_info();
    if (info) {
        db.str(" ci(c="); db.udec(info->core_count);
        db.str(",t="); db.udec(info->thread_count);
        db.str(",cpp="); db.udec(info->cpuid_cores_per_package);
        db.str(",lpp="); db.udec(info->cpuid_logical_per_package);
        db.str(",cs=");
        for (int i = 0; i < 4; ++i) {
            if (i) db.ch('/');
            db.udec(info->cache_sharing[i]);
        }
        db.ch(')');
    }
    db.str(" mi(p="); db.udec(machine_info.physical_cpu);
    db.ch('/'); db.udec(machine_info.physical_cpu_max);
    db.str(",l="); db.udec(machine_info.logical_cpu);
    db.ch('/'); db.udec(machine_info.logical_cpu_max);
    db.ch(')');

    uint32_t llc = 2;
    if (g_topo_parms && is_kern_ptr(g_topo_parms)) {
        llc = g_topo_parms->LLCDepth;
        if (llc >= MAX_CACHE_DEPTH) llc = 2;
        db.str(" tp(llc="); db.udec(g_topo_parms->LLCDepth);
        db.str(",sh="); db.udec(g_topo_parms->nCoresSharingLLC);
        db.ch('/'); db.udec(g_topo_parms->maxSharingLLC);
        db.str(",ltc="); db.udec(g_topo_parms->nLThreadsPerCore);
        db.str(",ptc="); db.udec(g_topo_parms->nPThreadsPerCore);
        db.str(",lcd="); db.udec(g_topo_parms->nLCoresPerDie);
        db.str(",pcd="); db.udec(g_topo_parms->nPCoresPerDie);
        db.str(",ldp="); db.udec(g_topo_parms->nLDiesPerPackage);
        db.str(",pdp="); db.udec(g_topo_parms->nPDiesPerPackage);
        db.str(",ptd="); db.udec(g_topo_parms->nPThreadsPerDie);
        db.str(",pkg="); db.udec(g_topo_parms->nPackages);
        db.ch(')');
    }
    db.ch('\n');

    int pkg_guard = 0;
    for (x86_pkg_t *pkg = x86_pkgs; pkg && pkg_guard < 8; pkg = pkg->next, ++pkg_guard) {
        db.str("PKG p="); db.udec(pkg->ppkg_num);
        db.str(" l="); db.udec(pkg->lpkg_num);
        db.str(" nd="); db.udec(pkg->num_dies);
        db.ch('\n');
        int die_guard = 0;
        for (x86_die_t *die = pkg->dies; die && die_guard < 16; die = die->next_in_pkg, ++die_guard) {
            db.str(" DIE#"); db.udec(die_guard);
            db.str(" ptr="); db.hex(reinterpret_cast<uintptr_t>(die) & 0xffff, 4);
            db.str(" p="); db.udec(die->pdie_num);
            db.str(" l="); db.udec(die->ldie_num);
            db.str(" nc="); db.udec(die->num_cores);
            db.ch('\n');
            int core_guard = 0;
            for (x86_core_t *core = die->cores; core && core_guard < 128; core = core->next_in_die, ++core_guard) {
                db.str("  C(p="); db.udec(core->pcore_num);
                db.str(",l="); db.udec(core->lcore_num);
                db.str(",n="); db.udec(core->num_lcpus);
                db.str(",a="); db.udec(core->active_lcpus);
                db.str("):");
                int l_guard = 0;
                for (x86_lcpu_t *lc = core->lcpus; lc && l_guard < 32; lc = lc->next_in_core, ++l_guard) {
                    x86_cpu_cache_t *c = lc->caches[llc];
                    uint32_t tt = 0;
                    if (is_kern_ptr(lc->cpu)) {
                        tt = *reinterpret_cast<const uint32_t *>(
                            reinterpret_cast<const uint8_t *>(lc->cpu) + kCpuDataThreadTypeOff);
                    }
                    db.str(" [c"); db.udec(lc->cpu_num);
                    db.str(" ap="); db.udec(lc->pnum);
                    db.str(" ln="); db.udec(lc->lnum);
                    if (lc->master) db.str(" M");
                    if (lc->primary) db.str(" P");
                    db.str(" tt="); db.udec(tt);
                    db.str(" llc=");
                    if (c && is_kern_ptr(c)) {
                        db.hex(reinterpret_cast<uintptr_t>(c) & 0xffff, 4);
                        db.ch(':');
                        db.udec(c->nlcpus);
                    } else {
                        db.str("0");
                    }
                    db.ch(']');
                }
                db.ch('\n');
            }
        }
    }
}

static bool verify_topology_invariants(x86_pkg_t *pkg, uint32_t expected_lcpus, uint32_t llc_depth) {
    if (!pkg || expected_lcpus == 0 || expected_lcpus > MAX_CPUS_TRACKED) return false;

    uint64_t seen_pkg = 0;
    uint32_t cnt_pkg = 0;
    uint32_t masters = 0;
    uint32_t primaries = 0;
    for (x86_lcpu_t *lc = pkg->lcpus; lc; lc = lc->next_in_pkg) {
        if (++cnt_pkg > expected_lcpus) { g_sbuf.str(" INV:pkg_lcpu_cycle"); return false; }
        if (lc->package != pkg || !lc->die || !lc->core) { g_sbuf.str(" INV:pkg_backptr"); return false; }
        if (lc->cpu_num >= MAX_CPUS_TRACKED) { g_sbuf.str(" INV:cpunum"); return false; }
        uint64_t bit = 1ULL << lc->cpu_num;
        if (seen_pkg & bit) { g_sbuf.str(" INV:pkg_dup"); return false; }
        seen_pkg |= bit;
        if (lc->master) ++masters;
        if (lc->primary) ++primaries;
    }
    if (cnt_pkg != expected_lcpus) { g_sbuf.str(" INV:pkg_cnt"); return false; }
    if (masters != 1 || primaries != 1) { g_sbuf.str(" INV:mp_cnt"); return false; }

    uint64_t seen_die = 0;
    uint64_t seen_core = 0;
    uint32_t die_cnt = 0;
    uint32_t core_sum = 0;
    for (x86_die_t *die = pkg->dies; die; die = die->next_in_pkg) {
        if (++die_cnt > MAX_DIES_TRACKED) { g_sbuf.str(" INV:die_cycle"); return false; }
        if (die->package != pkg) { g_sbuf.str(" INV:die_pkg"); return false; }

        uint32_t dl_cnt = 0;
        for (x86_lcpu_t *lc = die->lcpus; lc; lc = lc->next_in_die) {
            if (++dl_cnt > expected_lcpus) { g_sbuf.str(" INV:die_lcpu_cycle"); return false; }
            if (lc->die != die) { g_sbuf.str(" INV:lcpu_die"); return false; }
            uint64_t bit = 1ULL << lc->cpu_num;
            if (seen_die & bit) { g_sbuf.str(" INV:die_dup"); return false; }
            seen_die |= bit;
        }

        uint32_t dc_cnt = 0;
        for (x86_core_t *core = die->cores; core; core = core->next_in_die) {
            if (++dc_cnt > expected_lcpus) { g_sbuf.str(" INV:die_core_cycle"); return false; }
            if (core->die != die || core->package != pkg) { g_sbuf.str(" INV:core_backptr"); return false; }
            uint32_t cl_cnt = 0;
            uint32_t lnum0_cnt = 0;
            x86_cpu_cache_t *first_llc = nullptr;
            for (x86_lcpu_t *lc = core->lcpus; lc; lc = lc->next_in_core) {
                if (++cl_cnt > expected_lcpus) { g_sbuf.str(" INV:core_lcpu_cycle"); return false; }
                if (lc->core != core || lc->die != die || lc->package != pkg) {
                    g_sbuf.str(" INV:cl_backptr");
                    return false;
                }
                if (cl_cnt == 1) first_llc = lc->caches[llc_depth];
                else if (lc->caches[llc_depth] != first_llc) {
                    g_sbuf.str(" INV:cross_llc_core");
                    return false;
                }
                if (lc->lnum == 0) ++lnum0_cnt;
                uint64_t bit = 1ULL << lc->cpu_num;
                if (seen_core & bit) { g_sbuf.str(" INV:core_dup"); return false; }
                seen_core |= bit;
            }
            if (cl_cnt == 0 || cl_cnt != core->num_lcpus || lnum0_cnt != 1) {
                g_sbuf.str(" INV:core_lnum");
                return false;
            }
        }
        if (dc_cnt != die->num_cores) { g_sbuf.str(" INV:die_ncores"); return false; }
        core_sum += dc_cnt;
    }

    uint32_t pkg_core_cnt = 0;
    for (x86_core_t *core = pkg->cores; core; core = core->next_in_pkg) {
        if (++pkg_core_cnt > expected_lcpus) { g_sbuf.str(" INV:pkg_core_cycle"); return false; }
        if (core->package != pkg) { g_sbuf.str(" INV:pcore_pkg"); return false; }
    }
    if (pkg_core_cnt != core_sum || die_cnt != pkg->num_dies) {
        g_sbuf.str(" INV:sum_mismatch");
        return false;
    }
    if (seen_die != seen_pkg || seen_core != seen_pkg) {
        g_sbuf.str(" INV:mask_mismatch");
        return false;
    }
    return true;
}

static void record_pair(uint32_t sec_cpu, uint32_t pri_cpu) {
    if (g_pair_count < MAX_CPUS_TRACKED) {
        g_pairs[g_pair_count].sec_cpu = sec_cpu;
        g_pairs[g_pair_count].pri_cpu = pri_cpu;
        ++g_pair_count;
    }
}

static void append_core_lcpus_to_die(x86_core_t *core, x86_lcpu_t **head, x86_lcpu_t **tail) {
    for (x86_lcpu_t *lc = core->lcpus; lc; lc = lc->next_in_core) {
        lc->next_in_die = nullptr;
        if (!*head) {
            *head = *tail = lc;
        } else {
            (*tail)->next_in_die = lc;
            *tail = lc;
        }
    }
}

static void rebuild_cpu_topology_a2(void) {
    x86_pkg_t *pkg = x86_pkgs;
    if (!pkg || !pkg->dies || !pkg->lcpus) {
        g_sbuf.str(" ABORT:no_pkg");
        return;
    }

    uint32_t llc_depth = 2;
    if (g_topo_parms && is_kern_ptr(g_topo_parms) && g_topo_parms->LLCDepth < MAX_CACHE_DEPTH) {
        llc_depth = g_topo_parms->LLCDepth;
    }

    // Count total native lcpus in package
    uint32_t total_lcpus = 0;
    for (x86_lcpu_t *lc = pkg->lcpus; lc && total_lcpus <= MAX_CPUS_TRACKED; lc = lc->next_in_pkg) {
        ++total_lcpus;
    }
    g_total_lcpus_seen = total_lcpus;
    if (total_lcpus == 0 || total_lcpus > MAX_CPUS_TRACKED) {
        g_sbuf.str(" ABORT:bad_total=");
        g_sbuf.udec(total_lcpus);
        return;
    }

    // Collect dies in stable array
    x86_die_t *dies[MAX_DIES_TRACKED] {};
    uint32_t ndies = 0;
    for (x86_die_t *d = pkg->dies; d && ndies < MAX_DIES_TRACKED; d = d->next_in_pkg) {
        dies[ndies++] = d;
    }

    g_pair_count = 0;
    g_saved_cache_count = 0;

    // Remember primary P-cores and their LLC (for optional MODE_UNIFYPSET)
    static x86_lcpu_t *main_p0[P_CORE_MAX_COUNT];
    uint32_t main_p0_count = 0;
    x86_cpu_cache_t *main_llc = nullptr;
    static x86_lcpu_t *lpe_list[MAX_CPUS_TRACKED];
    uint32_t lpe_count = 0;
    uint32_t pcore_global_idx = 0;
    uint32_t total_cores_after = 0;

    static x86_lcpu_t *by_apic[APIC_MAX];
    static x86_lcpu_t *p0[P_CORE_MAX_COUNT];
    static x86_lcpu_t *p1[P_CORE_MAX_COUNT];
    static x86_lcpu_t *e0[E_CORE_MAX_COUNT];
    static x86_lcpu_t *extra_unmerged[MAX_CPUS_TRACKED];

    // Process each die strictly independently
    for (uint32_t di = 0; di < ndies; ++di) {
        x86_die_t *die = dies[di];
        for (int a = 0; a < APIC_MAX; ++a) by_apic[a] = nullptr;

        uint32_t d_lcpus = 0;
        for (x86_lcpu_t *lc = die->lcpus; lc && d_lcpus <= MAX_CPUS_TRACKED; lc = lc->next_in_die) {
            if (lc->pnum < APIC_MAX) by_apic[lc->pnum] = lc;
            ++d_lcpus;
        }

        uint32_t p0_cnt = 0, p1_cnt = 0, e0_cnt = 0, extra_cnt = 0;
        for (int blk = 0; blk < APIC_MAX / APIC_ID_UNIT; ++blk) {
            int base_apic = blk * APIC_ID_UNIT;
            if (!by_apic[base_apic]) {
                // Also pick up any odd/non-aligned APICs safely
                for (int j = 1; j < APIC_ID_UNIT; ++j) {
                    if (by_apic[base_apic + j] && extra_cnt < MAX_CPUS_TRACKED) {
                        extra_unmerged[extra_cnt++] = by_apic[base_apic + j];
                    }
                }
                continue;
            }
            bool is_e_blk = (by_apic[base_apic + 2] != nullptr);
            for (int j = 0; j < APIC_ID_UNIT; ++j) {
                x86_lcpu_t *lc = by_apic[base_apic + j];
                if (!lc) continue;
                if (is_e_blk) {
                    if (e0_cnt < E_CORE_MAX_COUNT) e0[e0_cnt++] = lc;
                } else if ((lc->pnum % 2) == 0) {
                    if (p0_cnt < P_CORE_MAX_COUNT) p0[p0_cnt++] = lc;
                } else {
                    if (p1_cnt < P_CORE_MAX_COUNT) p1[p1_cnt++] = lc;
                }
            }
        }

        // Filter out any E-core that does NOT share the P-cores' LLC or has active_lcpus != 0
        if (p0_cnt > 0) {
            x86_cpu_cache_t *p_llc = p0[0]->caches[llc_depth];
            uint32_t kept_e = 0;
            for (uint32_t i = 0; i < e0_cnt; ++i) {
                if (e0[i]->caches[llc_depth] == p_llc && e0[i]->core && e0[i]->core->active_lcpus == 0) {
                    e0[kept_e++] = e0[i];
                } else if (extra_cnt < MAX_CPUS_TRACKED) {
                    extra_unmerged[extra_cnt++] = e0[i];
                }
            }
            e0_cnt = kept_e;
            if (main_p0_count == 0) {
                main_llc = p_llc;
                for (uint32_t i = 0; i < p0_cnt; ++i) main_p0[main_p0_count++] = p0[i];
            }
        } else {
            // Die without P-cores (e.g. Arrow Lake-H SoC-tile LPE die, APIC 64/66)
            for (uint32_t i = 0; i < e0_cnt; ++i) {
                if (extra_cnt < MAX_CPUS_TRACKED) extra_unmerged[extra_cnt++] = e0[i];
                if (lpe_count < MAX_CPUS_TRACKED) lpe_list[lpe_count++] = e0[i];
            }
            e0_cnt = 0;
        }

        g_sbuf.str(" d"); g_sbuf.udec(di);
        g_sbuf.str("="); g_sbuf.udec(p0_cnt); g_sbuf.str("P+");
        g_sbuf.udec(p1_cnt); g_sbuf.str("H+");
        g_sbuf.udec(e0_cnt); g_sbuf.str("E+");
        g_sbuf.udec(extra_cnt); g_sbuf.ch('X');

        if (p1_cnt == 0 && p0_cnt > 0) {
            // No real SMT on P-cores (Arrow Lake); 2.2.1: keep it off if the user asked for ctrsmt=off
            g_smt_spoof = !g_smt_off_req;
        } else if (p1_cnt != 0 && p1_cnt != p0_cnt) {
            g_sbuf.str(" ABORT:ht_mismatch");
            return;
        }

        // Compute pairs for this die (used by all active modes)
        if (p0_cnt > 0 && (p1_cnt > 0 || (g_smt_spoof && e0_cnt > 0))) {
            for (uint32_t i = 0; i < p1_cnt; ++i) {
                record_pair(p1[i]->cpu_num, p0[i]->cpu_num);
            }
            if (g_smt_spoof && e0_cnt > 0) {
                uint32_t per = e0_cnt / p0_cnt;
                uint32_t mod = e0_cnt % p0_cnt;
                uint32_t idx = 0;
                for (uint32_t i = 0; i < p0_cnt; ++i) {
                    uint32_t cnt = (i < mod) ? (per + 1) : per;
                    for (uint32_t j = 0; j < cnt; ++j) {
                        record_pair(e0[idx++]->cpu_num, p0[i]->cpu_num);
                    }
                }
            }
        }

        // MODE_PSETONLY skips x86_core/die/lcpu mutation entirely
        if (g_mode == MODE_PSETONLY) {
            total_cores_after += die->num_cores;
            continue;
        }

        // Rebuild x86_core / x86_lcpu chains for this die
        x86_core_t *die_cores_head = nullptr;
        uint32_t die_lcore_idx = 0;

        if (p0_cnt > 0) {
            // Initialize P-cores (preserve active_lcpus!)
            for (uint32_t i = 0; i < p0_cnt; ++i) {
                x86_core_t *c = p0[i]->core;
                p0[i]->core = c;
                p0[i]->die = die;
                p0[i]->package = pkg;
                p0[i]->lnum = 0;
                p0[i]->next_in_core = nullptr;
                c->lcpus = p0[i];
                c->num_lcpus = 1;
                c->die = die;
                c->package = pkg;
                c->lcore_num = die_lcore_idx++;
                c->pcore_num = pcore_global_idx++;
                c->next_in_die = die_cores_head;
                die_cores_head = c;
            }
            // Attach real HT siblings if present
            for (uint32_t i = 0; i < p1_cnt; ++i) {
                x86_core_t *c = p0[i]->core;
                x86_lcpu_t *lc = p1[i];
                lc->core = c;
                lc->die = die;
                lc->package = pkg;
                lc->lnum = c->num_lcpus++;
                lc->next_in_core = c->lcpus;
                c->lcpus = lc;
            }
            // Attach E-cores sharing LLC onto P-cores (or keep separate if smt_spoof == false)
            if (g_smt_spoof) {
                uint32_t per = e0_cnt / p0_cnt;
                uint32_t mod = e0_cnt % p0_cnt;
                uint32_t idx = 0;
                for (uint32_t i = 0; i < p0_cnt; ++i) {
                    x86_core_t *c = p0[i]->core;
                    uint32_t cnt = (i < mod) ? (per + 1) : per;
                    for (uint32_t j = 0; j < cnt; ++j) {
                        x86_lcpu_t *lc = e0[idx++];
                        lc->core = c;
                        lc->die = die;
                        lc->package = pkg;
                        lc->lnum = c->num_lcpus++;
                        lc->next_in_core = c->lcpus;
                        c->lcpus = lc;
                    }
                }
            } else {
                for (uint32_t i = 0; i < e0_cnt; ++i) {
                    x86_lcpu_t *lc = e0[i];
                    x86_core_t *c = lc->core;
                    lc->die = die;
                    lc->package = pkg;
                    lc->lnum = 0;
                    lc->next_in_core = nullptr;
                    c->lcpus = lc;
                    c->num_lcpus = 1;
                    c->die = die;
                    c->package = pkg;
                    c->lcore_num = die_lcore_idx++;
                    c->pcore_num = pcore_global_idx++;
                    c->next_in_die = die_cores_head;
                    die_cores_head = c;
                }
            }
        }

        // Standalone cores (always includes LPE cores in Die 1 — NEVER merged into P-cores!)
        for (uint32_t i = 0; i < extra_cnt; ++i) {
            x86_lcpu_t *lc = extra_unmerged[i];
            x86_core_t *c = lc->core;
            lc->die = die;
            lc->package = pkg;
            lc->lnum = 0;
            lc->next_in_core = nullptr;
            c->lcpus = lc;
            c->num_lcpus = 1;
            c->die = die;
            c->package = pkg;
            c->lcore_num = die_lcore_idx++;
            c->pcore_num = pcore_global_idx++;
            c->next_in_die = die_cores_head;
            die_cores_head = c;
        }

        die->cores = die_cores_head;
        die->num_cores = die_lcore_idx;
        die->package = pkg;
        die->ldie_num = di;

        x86_lcpu_t *dl_head = nullptr;
        x86_lcpu_t *dl_tail = nullptr;
        for (x86_core_t *c = die->cores; c; c = c->next_in_die) {
            append_core_lcpus_to_die(c, &dl_head, &dl_tail);
        }
        die->lcpus = dl_head;
        total_cores_after += die->num_cores;
    }

    if (g_mode != MODE_PSETONLY) {
        // Rebuild pkg->cores and pkg->lcpus by concatenating all dies cleanly
        x86_core_t *pc_head = nullptr, *pc_tail = nullptr;
        x86_lcpu_t *pl_head = nullptr, *pl_tail = nullptr;
        for (uint32_t di = 0; di < ndies; ++di) {
            x86_die_t *die = dies[di];
            for (x86_core_t *c = die->cores; c; c = c->next_in_die) {
                c->next_in_pkg = nullptr;
                if (!pc_head) pc_head = pc_tail = c;
                else { pc_tail->next_in_pkg = c; pc_tail = c; }
            }
            for (x86_lcpu_t *lc = die->lcpus; lc; lc = lc->next_in_die) {
                lc->next_in_pkg = nullptr;
                // Preserve exact XNU package-primary invariant (cpu 0 only)
                lc->master  = (lc->cpu_num == 0) ? 1 : 0;
                lc->primary = (lc->cpu_num == 0) ? 1 : 0;
                if (!pl_head) pl_head = pl_tail = lc;
                else { pl_tail->next_in_pkg = lc; pl_tail = lc; }
            }
        }
        pkg->cores = pc_head;
        pkg->lcpus = pl_head;
        pkg->num_dies = ndies;

        machine_info.physical_cpu_max = g_hide_e_core ? total_cores_after : total_lcpus;
        if (g_fix_core_count) {
            cpuid_info()->core_count = machine_info.physical_cpu_max;
        }
    }

    // Opt-in MODE_UNIFYPSET: keep LPE x86_core/die unmerged, only temporarily point
    // LPE caches[llc_depth] to main_llc so cpu_topology_sort places all 16 CPUs in pset 0,
    // and pair LPE onto the tail P-cores so scheduler priority is strictly P -> E -> LPE.
    // Original caches[llc_depth] pointers are restored in my_cpu_topology_start_cpu().
    if (g_mode == MODE_UNIFYPSET && main_llc && main_p0_count > 0 && lpe_count > 0) {
        for (uint32_t i = 0; i < lpe_count; ++i) {
            x86_lcpu_t *lc = lpe_list[i];
            if (g_saved_cache_count < MAX_CPUS_TRACKED) {
                g_saved_caches[g_saved_cache_count].lcpu = lc;
                g_saved_caches[g_saved_cache_count].depth = llc_depth;
                g_saved_caches[g_saved_cache_count].orig_cache = lc->caches[llc_depth];
                ++g_saved_cache_count;
            }
            lc->caches[llc_depth] = main_llc;
            // Attach to highest-indexed P-cores (which only got 1 E-core each on 6P+8E)
            // 2.2.1: with ctrsmt=off the LPE cores only join pset 0, as primaries (no pairing)
            if (g_smt_spoof) {
                uint32_t target_p = (main_p0_count - 1) - (i % main_p0_count);
                record_pair(lc->cpu_num, main_p0[target_p]->cpu_num);
            }
        }
        g_sbuf.str(" unify_lpe="); g_sbuf.udec(lpe_count);
    }

    g_invariants_ok = verify_topology_invariants(pkg, total_lcpus, llc_depth);
    g_sbuf.str(g_invariants_ok ? " inv=OK" : " inv=FAIL");
    g_sbuf.str(" pairs="); g_sbuf.udec(g_pair_count);
}

static void count_override(void) {
    int phys = 0, ccnt = 0;
    PE_parse_boot_argn("ctrphys", &phys, sizeof(phys));
    PE_parse_boot_argn("ctrccnt", &ccnt, sizeof(ccnt));
    if (phys > 0) machine_info.physical_cpu_max = phys;
    if (ccnt > 0) cpuid_info()->core_count = ccnt;
}

static void my_x86_validate_topology(void) {
    g_validate_ran = true;
    dump_topology(g_bbuf, "BEFORE");

    if (g_mode == MODE_PRINTONLY || !g_targets_ok) {
        g_sbuf.str(g_mode == MODE_PRINTONLY ? " action=printonly" : " action=skip_bad_targets");
        return;
    }

    rebuild_cpu_topology_a2();
    count_override();
    dump_topology(g_abuf, "AFTER");
}

static void dump_psets(DiagBuf &db, const char *tag, uint32_t ncpus) {
    db.str(tag);
    db.ch('\n');
    if (!g_processor_array || !is_kern_ptr(g_processor_array)) {
        db.str("  no processor_array\n");
        return;
    }
    uint8_t *seen_psets[8] {};
    uint32_t np = 0;
    for (uint32_t c = 0; c < ncpus && c < MAX_CPUS_TRACKED; ++c) {
        uint8_t *proc = g_processor_array[c];
        if (!is_kern_ptr(proc)) continue;
        uint8_t *pset = *reinterpret_cast<uint8_t **>(proc + kProcPsetOff);
        uint8_t *pri  = *reinterpret_cast<uint8_t **>(proc + kProcPrimaryOff);
        uint8_t *sec  = *reinterpret_cast<uint8_t **>(proc + kProcSecondaryOff);
        uint8_t is_smt = *(proc + kProcIsSMTOff);
        uint32_t apic = 0;
        if (g_cpu_data_ptr && is_kern_ptr(g_cpu_data_ptr) && is_kern_ptr(g_cpu_data_ptr[c])) {
            apic = *reinterpret_cast<uint32_t *>(g_cpu_data_ptr[c] + kCpuDataPhysNumOff);
        }
        uint32_t ps_id = is_kern_ptr(pset) ? *(pset + kPsetIdOff) : 99;
        uint32_t pri_id = is_kern_ptr(pri) ? *reinterpret_cast<uint32_t *>(pri + kProcCpuIdOff) : 99;
        int32_t sec_id = is_kern_ptr(sec) ? *reinterpret_cast<int32_t *>(sec + kProcCpuIdOff) : -1;

        db.str(" c"); db.udec(c);
        db.str("(ap="); db.udec(apic);
        db.str(",ps="); db.udec(ps_id);
        db.str(",pri="); db.udec(pri_id);
        if (sec_id >= 0) { db.str(",sec="); db.udec(static_cast<uint32_t>(sec_id)); }
        if (is_smt) db.str(",S");
        db.ch(')');
        if ((c & 3) == 3 || c + 1 == ncpus) db.ch('\n');

        if (is_kern_ptr(pset)) {
            bool dup = false;
            for (uint32_t k = 0; k < np; ++k) if (seen_psets[k] == pset) dup = true;
            if (!dup && np < 8) seen_psets[np++] = pset;
        }
    }
    for (uint32_t k = 0; k < np; ++k) {
        uint8_t *ps = seen_psets[k];
        db.str(" PSET"); db.udec(*(ps + kPsetIdOff));
        db.str(" cpu=0x"); db.hex(*reinterpret_cast<uint64_t *>(ps + kPsetCpuMaskOff));
        db.str(" rec=0x"); db.hex(*reinterpret_cast<uint64_t *>(ps + kPsetRecMaskOff));
        db.str(" pri=0x"); db.hex(*reinterpret_cast<uint64_t *>(ps + kPsetPrimaryMapOff));
        db.str(" smt="); db.udec(*(ps + kPsetIsSMTOff));
        db.ch('\n');
    }
}

static void post_sort_sync_and_dump(void) {
    g_post_ran = true;

    // 1. Restore any temporarily unified L3 cache pointers (MODE_UNIFYPSET)
    for (uint32_t i = 0; i < g_saved_cache_count; ++i) {
        g_saved_caches[i].lcpu->caches[g_saved_caches[i].depth] = g_saved_caches[i].orig_cache;
    }

    uint32_t ncpus = g_total_lcpus_seen;
    if (ncpus == 0) ncpus = static_cast<uint32_t>(machine_info.logical_cpu_max);
    if (ncpus > MAX_CPUS_TRACKED) ncpus = MAX_CPUS_TRACKED;

    dump_psets(g_pbuf, "PSET_PRE", ncpus);

    // 2.2.1: with ctrsmt=off (flat) run the reset even with 0 pairs, so any pairing XNU derived on
    // its own (interleaved APIC order: E-cores c2..c9 under c1) is cleared and every CPU is a primary.
    if (g_mode != MODE_PRINTONLY && g_targets_ok && (g_pair_count > 0 || g_smt_off_req) &&
        is_kern_ptr(g_processor_array) && g_processor_set_primary) {
        // Reset processor_primary / processor_secondary / is_SMT / primary_map on all CPUs
        // (Safe: single-threaded on CPU 0 right after cpu_topology_sort, before any AP boots)
        for (uint32_t c = 0; c < ncpus; ++c) {
            uint8_t *proc = g_processor_array[c];
            if (!is_kern_ptr(proc)) continue;
            uint8_t *pset = *reinterpret_cast<uint8_t **>(proc + kProcPsetOff);
            *(proc + kProcIsSMTOff) = 0;
            *reinterpret_cast<uint8_t **>(proc + kProcPrimaryOff) = proc;
            *reinterpret_cast<uint8_t **>(proc + kProcSecondaryOff) = nullptr;
            if (is_kern_ptr(pset)) {
                *reinterpret_cast<uint64_t *>(pset + kPsetPrimaryMapOff) |= (1ULL << c);
                *(pset + kPsetIsSMTOff) = 0;
            }
        }

        uint32_t applied = 0, skipped = 0;
        for (uint32_t i = 0; i < g_pair_count; ++i) {
            uint32_t sc = g_pairs[i].sec_cpu;
            uint32_t pc = g_pairs[i].pri_cpu;
            if (sc >= ncpus || pc >= ncpus || sc == pc) { ++skipped; continue; }
            uint8_t *sproc = g_processor_array[sc];
            uint8_t *pproc = g_processor_array[pc];
            if (!is_kern_ptr(sproc) || !is_kern_ptr(pproc)) { ++skipped; continue; }
            uint8_t *spset = *reinterpret_cast<uint8_t **>(sproc + kProcPsetOff);
            uint8_t *ppset = *reinterpret_cast<uint8_t **>(pproc + kProcPsetOff);
            if (!is_kern_ptr(spset) || spset != ppset) {
                // NEVER allow cross-pset processor_primary!
                ++skipped;
                continue;
            }
            g_processor_set_primary(sproc, pproc);
            ++applied;
        }
        g_sbuf.str(" synced="); g_sbuf.udec(applied);
        g_sbuf.str(" skip="); g_sbuf.udec(skipped);

        dump_psets(g_pbuf, "PSET_POST", ncpus);
    }

    SYSLOG("ctr", "A2: %s", g_status_buf);
}

static kern_return_t my_cpu_topology_start_cpu(int cpunum) {
    static bool once = false;
    if (!once) {
        once = true;
        // Restore original _cpu_topology_start_cpu prologue immediately (only CPU 0 active)
        if (MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) == KERN_SUCCESS) {
            lilu_os_memcpy(g_start_cpu_addr, g_orig_start_cpu, sizeof(g_orig_start_cpu));
            MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
        }
        post_sort_sync_and_dump();
    }
    using start_fn_t = kern_return_t (*)(int);
    return reinterpret_cast<start_fn_t>(g_start_cpu_addr)(cpunum);
}

static inline void a2_cpuid(uint32_t leaf, uint32_t subleaf, uint32_t &a, uint32_t &b, uint32_t &c, uint32_t &d) {
    __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(leaf), "c"(subleaf));
}

static inline bool a2_safe_rdmsr(uint32_t msr, uint64_t *out) {
    if (!out) return false;
    *out = 0;
    if (g_rdmsr_safe_fn) {
        uint32_t lo = 0, hi = 0;
        if (g_rdmsr_safe_fn(msr, &lo, &hi) == 0) {
            *out = (static_cast<uint64_t>(hi) << 32) | lo;
            return true;
        }
        return false;
    }
    // Fallback only for CPUID.06H-gated HWP MSRs when rdmsr_carefully is unresolved
    uint32_t a = 0, b = 0, c = 0, d = 0;
    a2_cpuid(0x06, 0, a, b, c, d);
    bool has_hwp = ((a & (1u << 7)) != 0);
    bool has_pkg = ((a & (1u << 11)) != 0);
    if (msr == 0x770u) {
        if (!has_hwp) return false;
    } else if (msr == 0x771u || msr == 0x774u || msr == 0x777u || msr == 0x772u) {
        if (!has_hwp) return false;
        if (msr == 0x772u && !has_pkg) return false;
        uint32_t plo = 0, phi = 0;
        __asm__ volatile("rdmsr" : "=a"(plo), "=d"(phi) : "c"(0x770u));
        if ((plo & 1u) == 0) return false;
    } else {
        return false;
    }
    uint32_t lo = 0, hi = 0;
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(msr));
    *out = (static_cast<uint64_t>(hi) << 32) | lo;
    return true;
}

static void hwp_cpu_cb(void *) {
    int cpu = g_cpu_number_fn ? g_cpu_number_fn() : 0;
    if (cpu < 0 || cpu >= MAX_CPUS_TRACKED) return;
    HwpSample &ent = g_hwp_samples[cpu];
    ent.cpu = static_cast<uint32_t>(cpu);

    uint32_t a = 0, b = 0, c = 0, d = 0;
    a2_cpuid(0x1f, 0, a, b, c, d);
    ent.apic = d;
    a2_cpuid(0x1a, 0, a, b, c, d);
    ent.ctype = (a >> 24) & 0xffu;

    uint32_t c6a = 0, c6b = 0, c6c = 0, c6d = 0;
    a2_cpuid(0x06, 0, c6a, c6b, c6c, c6d);
    uint64_t pm770 = 0;
    bool hwp_on = ((c6a & (1u << 7)) != 0) && a2_safe_rdmsr(0x770u, &pm770) && ((pm770 & 1ULL) != 0);

    uint32_t mask = 0;
    if (hwp_on) {
        if (a2_safe_rdmsr(0x771u, &ent.cap771))  mask |= 1u;
        if (a2_safe_rdmsr(0x774u, &ent.req774))  mask |= 2u;
        if (a2_safe_rdmsr(0x777u, &ent.stat777)) mask |= 4u;
    }
    if (a2_safe_rdmsr(0x19au, &ent.clk19a)) mask |= 8u;
    ent.ok_mask = mask;
    ent.valid = 1;
}

static void sample_and_format_hwp(void) {
    for (uint32_t i = 0; i < MAX_CPUS_TRACKED; ++i) { g_hwp_samples[i].valid = 0; g_hwp_samples[i].ok_mask = 0; g_hwp_samples[i].cap771 = 0; g_hwp_samples[i].req774 = 0; g_hwp_samples[i].stat777 = 0; g_hwp_samples[i].clk19a = 0; }
    if (g_mp_rendezvous_fn) {
        g_mp_rendezvous_fn(hwp_cpu_cb, nullptr);
    } else {
        hwp_cpu_cb(nullptr);
    }

    uint32_t c6a = 0, c6b = 0, c6c = 0, c6d = 0;
    a2_cpuid(0x06, 0, c6a, c6b, c6c, c6d);

    uint64_t v_ce = 0, v_1aa = 0, v_1ad = 0, v_1b0 = 0, v_606 = 0, v_610 = 0;
    uint64_t v_770 = 0, v_772 = 0, v_199 = 0, v_19c = 0;
    bool ok_ce  = a2_safe_rdmsr(0xceu,  &v_ce);
    bool ok_1aa = a2_safe_rdmsr(0x1aau, &v_1aa);
    bool ok_1ad = a2_safe_rdmsr(0x1adu, &v_1ad);
    bool ok_1b0 = a2_safe_rdmsr(0x1b0u, &v_1b0);
    bool ok_606 = a2_safe_rdmsr(0x606u, &v_606);
    bool ok_610 = a2_safe_rdmsr(0x610u, &v_610);
    bool ok_770 = a2_safe_rdmsr(0x770u, &v_770);
    bool ok_772 = ((c6a & (1u << 11)) != 0) && ok_770 && ((v_770 & 1ULL) != 0) && a2_safe_rdmsr(0x772u, &v_772);
    bool ok_199 = a2_safe_rdmsr(0x199u, &v_199);
    bool ok_19c = a2_safe_rdmsr(0x19cu, &v_19c);

    DiagBuf hb {};
    hb.reset(g_hwp_buf, sizeof(g_hwp_buf));
    hb.str("rc="); hb.udec(g_rdmsr_safe_fn ? 1 : 0);
    hb.str(" mp="); hb.udec(g_mp_rendezvous_fn ? 1 : 0);
    hb.str(" cn="); hb.udec(g_cpu_number_fn ? 1 : 0);
    hb.str(" cpuid06="); hb.hex(c6a, 8);
    if (ok_ce)  { hb.str(" ce=");  hb.hex(v_ce, 1); }
    if (ok_1aa) { hb.str(" 1aa="); hb.hex(v_1aa, 1); }
    if (ok_1ad) { hb.str(" 1ad="); hb.hex(v_1ad, 1); }
    if (ok_1b0) { hb.str(" 1b0="); hb.hex(v_1b0, 1); }
    if (ok_606) { hb.str(" 606="); hb.hex(v_606, 1); }
    if (ok_610) { hb.str(" 610="); hb.hex(v_610, 1); }
    if (ok_770) { hb.str(" 770="); hb.hex(v_770, 1); }
    if (ok_772) { hb.str(" 772="); hb.hex(v_772, 1); }
    if (ok_199) { hb.str(" 199="); hb.hex(v_199, 1); }
    if (ok_19c) { hb.str(" 19c="); hb.hex(v_19c, 1); }
    hb.ch('\n');

    for (uint32_t i = 0; i < MAX_CPUS_TRACKED; ++i) {
        const HwpSample &e = g_hwp_samples[i];
        if (!e.valid) continue;
        hb.ch('c'); hb.udec(e.cpu);
        hb.str("(a"); hb.udec(e.apic);
        hb.str(",t"); hb.hex(e.ctype, 2);
        hb.str("):m="); hb.hex(e.ok_mask, 1);
        hb.str(",771="); hb.hex(e.cap771, 1);
        hb.str(",774="); hb.hex(e.req774, 1);
        hb.str(",777="); hb.hex(e.stat777, 1);
        hb.str(",19a="); hb.hex(e.clk19a, 1);
        hb.ch('\n');
    }
}

static void hwp_refresh_cb(void *) {
    int cpu = g_cpu_number_fn ? g_cpu_number_fn() : 0;
    if (cpu < 0 || cpu >= MAX_CPUS_TRACKED) return;
    uint32_t c6a = 0, c6b = 0, c6c = 0, c6d = 0;
    a2_cpuid(0x06, 0, c6a, c6b, c6c, c6d);
    if ((c6a & (1u << 7)) == 0) return;
    uint64_t pm770 = 0;
    if (!a2_safe_rdmsr(0x770u, &pm770) || (pm770 & 1ULL) == 0) return;
    uint64_t req = 0;
    if (!a2_safe_rdmsr(0x774u, &req)) return;
    if ((((req >> 8) & 0xffULL) == 0x33ULL) || (((req >> 16) & 0xffULL) != 0ULL)) {
        uint64_t nreq = (req & ~0x00ffff00ULL) | 0x0000ff00ULL;
        uint32_t lo = static_cast<uint32_t>(nreq & 0xffffffffULL);
        uint32_t hi = static_cast<uint32_t>(nreq >> 32);
        __asm__ volatile("wrmsr" :: "c"(0x774u), "a"(lo), "d"(hi));
        g_hwp_refreshed_cpu[cpu] = 1;
    }
}

static void apply_hwp_auto_patch(void) {
    if (!g_hwp_auto_req) {
        g_sbuf.str(" hwp=off");
        return;
    }
    uint32_t c6a = 0, c6b = 0, c6c = 0, c6d = 0;
    a2_cpuid(0x06, 0, c6a, c6b, c6c, c6d);
    if ((c6a & (1u << 7)) == 0) {
        g_sbuf.str(" hwp=no_cap");
        return;
    }
    uint8_t *hp = reinterpret_cast<uint8_t *>(reinterpret_cast<uintptr_t>(&x86_validate_topology)) + kRelHwpPack;
    if (!match_bytes(hp, kHwpPackOrig, sizeof(kHwpPackOrig))) {
        g_sbuf.str(" hwp=FAIL_PAT");
        return;
    }
    if (UNLIKELY(MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) != KERN_SUCCESS)) {
        g_sbuf.str(" hwp=FAIL_WP");
        return;
    }
    lilu_os_memcpy(hp, kHwpPackAuto, sizeof(kHwpPackAuto));
    MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
    if (match_bytes(hp, kHwpPackAuto, sizeof(kHwpPackAuto))) {
        g_hwp_patched = true;
        g_sbuf.str(" hwp=auto:OK");
    } else {
        g_sbuf.str(" hwp=FAIL_VERIFY");
    }
}

static void publish_diag_props(CpuTopologyRebuild *svc) {
    if (!svc) return;
    svc->setProperty("A2Status", g_status_buf);
    svc->setProperty("A2ValidateRan", g_validate_ran);
    svc->setProperty("A2PostRan", g_post_ran);
    svc->setProperty("A2InvariantsOK", g_invariants_ok);
    svc->setProperty("A2TopoBefore", g_before_buf);
    if (g_after_buf[0]) svc->setProperty("A2TopoAfter", g_after_buf);
    svc->setProperty("A2PsetDump", g_pset_buf);
}

static thread_call_t g_pub_call = nullptr;

static thread_call_t g_hwp_call = nullptr;

static void delayed_publish_cb(thread_call_param_t p0, thread_call_param_t) {
    auto *svc = static_cast<CpuTopologyRebuild *>(p0);
    if (!svc) return;
    publish_diag_props(svc);
    uint32_t refreshed = 0;
    if (g_hwp_patched && g_mp_rendezvous_fn) {
        for (uint32_t i = 0; i < MAX_CPUS_TRACKED; ++i) g_hwp_refreshed_cpu[i] = 0;
        g_mp_rendezvous_fn(hwp_refresh_cb, nullptr);
        for (uint32_t i = 0; i < MAX_CPUS_TRACKED; ++i) refreshed += g_hwp_refreshed_cpu[i];
    }
    sample_and_format_hwp();
    svc->setProperty("A2HwpPatched", g_hwp_patched);
    svc->setProperty("A2HwpRefreshed", static_cast<uint64_t>(refreshed), 32);
    svc->setProperty("A2HwpDump", g_hwp_buf);
    svc->release();
}

static void delayed_hwp_cb(thread_call_param_t p0, thread_call_param_t) {
    auto *svc = static_cast<CpuTopologyRebuild *>(p0);
    if (!svc) return;
    sample_and_format_hwp();
    svc->setProperty("A2HwpDump", g_hwp_buf);
    svc->release();
}

static void load_params(void) {
    static char ctrsmt[64] = "default";
    static char ctra2[64] = "perdie";

    auto rt = EfiRuntimeServices::get(true);
    if (rt) {
        uint32_t attr = 0;
        uint64_t size = sizeof(ctrsmt);
        rt->getVariable(u"ctrsmt", &EfiRuntimeServices::LiluVendorGuid, &attr, &size, ctrsmt);
        size = sizeof(g_fix_core_count);
        rt->getVariable(u"ctrfixcnt", &EfiRuntimeServices::LiluVendorGuid, &attr, &size, &g_fix_core_count);
        rt->put();
    }

    PE_parse_boot_argn("ctrsmt", ctrsmt, sizeof(ctrsmt));
    if (strstr(ctrsmt, "full") || checkKernelArgument("-ctrsmt")) {
        g_smt_spoof = true;
        g_hide_e_core = true;
    } else if (strstr(ctrsmt, "off")) {
        g_smt_spoof = false;
        g_hide_e_core = false;
        g_smt_off_req = true;
    }

    if (checkKernelArgument("-ctrfixcnt")) {
        g_fix_core_count = true;
    }

    PE_parse_boot_argn("ctra2", ctra2, sizeof(ctra2));
    if (checkKernelArgument("-ctrprt")) {
        g_mode = MODE_PRINTONLY;
    } else if (strstr(ctra2, "psetonly")) {
        g_mode = MODE_PSETONLY;
    } else if (strstr(ctra2, "unifypset")) {
        g_mode = MODE_UNIFYPSET;
    } else {
        g_mode = MODE_PERDIE;
    }

    g_sbuf.str(" mode=");
    switch (g_mode) {
        case MODE_PRINTONLY: g_sbuf.str("printonly"); break;
        case MODE_PSETONLY:  g_sbuf.str("psetonly");  break;
        case MODE_UNIFYPSET: g_sbuf.str("unifypset"); break;
        default:             g_sbuf.str("perdie");    break;
    }
    g_sbuf.str(" hide_e="); g_sbuf.udec(g_hide_e_core ? 1 : 0);
    g_sbuf.str(" flat="); g_sbuf.udec(g_smt_off_req ? 1 : 0);
    g_sbuf.str(" fixcnt="); g_sbuf.udec(g_fix_core_count ? 1 : 0);

    static char ctra2_hwp[32] = "off";
    PE_parse_boot_argn("ctra2_hwp", ctra2_hwp, sizeof(ctra2_hwp));
    g_hwp_auto_req = (strstr(ctra2_hwp, "auto") != nullptr);
}

static bool write_abs_jmp(void *target, void *dest) {
    uint8_t patch[14] = {0xFF, 0x25, 0, 0, 0, 0};
    uintptr_t addr = reinterpret_cast<uintptr_t>(dest);
    lilu_os_memcpy(&patch[6], &addr, sizeof(addr));

    if (UNLIKELY(MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) != KERN_SUCCESS)) {
        return false;
    }
    lilu_os_memcpy(target, patch, sizeof(patch));
    MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
    return true;
}

IOService *CpuTopologyRebuild::probe(IOService *provider, SInt32 *score) {
    if (!IOService::probe(provider, score)) return nullptr;
    if (!provider) return nullptr;

    OSNumber *cpuNumber = OSDynamicCast(OSNumber, provider->getProperty("processor-index"));
    if (!cpuNumber || cpuNumber->unsigned32BitValue() != 0) return nullptr;

    static bool done = false;
    if (!done) {
        done = true;
        g_sbuf.reset(g_status_buf, sizeof(g_status_buf));
        g_bbuf.reset(g_before_buf, sizeof(g_before_buf));
        g_abuf.reset(g_after_buf, sizeof(g_after_buf));
        g_pbuf.reset(g_pset_buf, sizeof(g_pset_buf));

        lilu_get_boot_args("liludelay", &ADDPR(debugPrintDelay), sizeof(ADDPR(debugPrintDelay)));
        ADDPR(debugEnabled) = checkKernelArgument("-ctrdbg") || checkKernelArgument("-liludbgall");

        g_targets_ok = resolve_kernel_targets();
        load_params();
        apply_hwp_auto_patch();

        if (!write_abs_jmp(reinterpret_cast<void *>(&x86_validate_topology),
                           reinterpret_cast<void *>(&my_x86_validate_topology))) {
            SYSLOG("ctr", "A2: failed to hook x86_validate_topology");
            return nullptr;
        }
        if (g_targets_ok && g_start_cpu_addr) {
            if (!write_abs_jmp(g_start_cpu_addr, reinterpret_cast<void *>(&my_cpu_topology_start_cpu))) {
                g_sbuf.str(" WARN:no_start_hook");
                g_targets_ok = false;
            }
        }

        setProperty("VersionInfo", "A2-2.2.1-hwp-flat-2026-12-15");
        setProperty("A2Status", g_status_buf);
        return this;
    }

    return nullptr;
}

bool CpuTopologyRebuild::start(IOService *provider) {
    if (!IOService::start(provider)) return false;
    publish_diag_props(this);

    // Schedule one-shot deferred publish (5s) in case start() ran before cpu_topology_start_cpu
    g_pub_call = thread_call_allocate(delayed_publish_cb, this);
    if (g_pub_call) {
        uint64_t deadline = 0;
        clock_interval_to_deadline(5, kSecondScale, &deadline);
        retain();
        thread_call_enter_delayed(g_pub_call, deadline);
    }

    g_hwp_call = thread_call_allocate(delayed_hwp_cb, this);
    if (g_hwp_call) {
        uint64_t deadline2 = 0;
        clock_interval_to_deadline(20, kSecondScale, &deadline2);
        retain();
        thread_call_enter_delayed(g_hwp_call, deadline2);
    }

    registerService();
    return true;
}
