//  IPIProbe: per-CPU IPI response latency probe (diagnostic, off by default).
//
//  Why: 4 panics (12-14..12-17) share one signature: a CPU does not service an ordinary IPI for 0.5..>2 s
//  (mp_rv_action 15/16 responses, mp_kdp_enter 15/16 acks). This names the CPU and where it was.
//
//  Boot-arg ipiprobe=<period ms> (100..10000) turns it on; without it the kext does nothing. -ipiprobeoff = Lilu off.
//  ipiprobe_late=<ms> (default 50): a response slower than this is logged with the interrupted RIP/frames.
//
//  Every period one thread_call sends mp_cpus_call(NOSYNC) to every CPU that has no probe outstanding: the call
//  never waits (verified in the 25G342 disassembly: only SYNC/ASYNC wait), so the probe cannot itself time out.
//  A CPU still pending is skipped (at most one call element per CPU is ever held).  When the call finally runs on
//  the target (cpu_signal_handler, interrupts off) it records: latency, the interrupted RIP/RFLAGS/frames
//  (cpu_int_state = %gs:0x28, x86_saved_state64; read with ml_nofault_copy), core C6/C7 residency share since its
//  previous probe (MSR 0x3FD/0x3FE via rdmsr_carefully), CPUID 0x1A/0x05.  The thread logs and publishes:
//    ioreg -rc IPIProbeSvc -w0 | grep -E 'IPIProbe '      (properties "Status", "PerCPU", "Late", "XCPM C-states", "Package")
//  Paused across system sleep (root domain general interest), so a sleeping CPU is never counted as late.
//
//  SPDX-License-Identifier: BSD-3-Clause
#include <Headers/plugin_start.hpp>
#include <Headers/kern_api.hpp>
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/RootDomain.h>
#include <kern/thread_call.h>
#include <kern/clock.h>
#include <pexpert/pexpert.h>

#define kMaxCpu 64
#define NOSYNC 2

typedef uint32_t (*MpCpusCallFn)(uint64_t cpus, int mode, void (*fn)(void *), void *arg);
typedef int (*RdmsrCarefullyFn)(uint32_t msr, uint32_t *lo, uint32_t *hi);
typedef uint32_t (*NofaultCopyFn)(vm_offset_t src, vm_offset_t dst, vm_size_t size);
typedef void (*UnslideFn)(vm_offset_t addr, vm_offset_t *up);
typedef int (*CpuNumberFn)(void);

static MpCpusCallFn gCall;
static RdmsrCarefullyFn gRdmsr;
static NofaultCopyFn gNofault;
static UnslideFn gUnslide;
static CpuNumberFn gCpuNumber;
static uint32_t *gRealNcpus;
static uint8_t **gXcpmTable;
static uint64_t gKernRef;            // slid address of _mp_cpus_call, to compute the slide offline
static volatile int gReady;          // symbols resolved
static uint32_t gPeriodMs, gLateMs = 50;
static volatile uint32_t gGen = 1, gPaused;
static thread_call_t gTick;
static IOService *gSvc;
static IONotifier *gSleepN;

struct Snap { uint64_t latNs, at, rip, rflags, fr[6]; uint32_t user, deep; };
struct Slot {
	volatile uint64_t sentAt;        // mach_absolute_time of the outstanding probe, 0 = none
	volatile uint32_t sentGen;
	uint64_t n, late, sumNs, maxNs, pendMaxNs;
	uint64_t pTsc, pC6, pC7;
	uint32_t deep, typ, cpuid5, lastPendLog;
	volatile uint32_t newLate;       // set in the IPI, consumed (logged) by the thread
	Snap last, worst;
};
static Slot gS[kMaxCpu];

static inline uint64_t rdtsc64() { uint32_t lo, hi; asm volatile("rdtsc" : "=a"(lo), "=d"(hi)); return ((uint64_t)hi << 32) | lo; }
static inline void cpuidx(uint32_t l, uint32_t s, uint32_t &a, uint32_t &b, uint32_t &c, uint32_t &d) {
	asm volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(l), "c"(s));
}
static uint64_t msr(uint32_t m) { uint32_t lo = 0, hi = 0; return (gRdmsr && gRdmsr(m, &lo, &hi) == 0) ? ((uint64_t)hi << 32) | lo : 0; }
static bool rd(uint64_t a, void *dst, size_t n) { return a >= 0xffffff8000000000ULL && gNofault(a, (vm_offset_t)dst, n) == n; }

// Runs on the target CPU from cpu_signal_handler (interrupt context, interrupts off). No locks, no logging.
static void probeAction(void *arg) {
	const int c = gCpuNumber();
	if (c < 0 || c >= kMaxCpu) return;
	Slot &s = gS[c];
	const uint64_t t0 = s.sentAt;
	if (!t0 || s.sentGen != (uint32_t)(uintptr_t)arg) return;   // stale (sleep in between)
	uint64_t ns; absolutetime_to_nanoseconds(mach_absolute_time() - t0, &ns);
	const uint64_t tsc = rdtsc64(), c6 = msr(0x3FD), c7 = msr(0x3FE);
	if (s.pTsc && tsc > s.pTsc) {
		const uint64_t d = (c6 - s.pC6) + (c7 - s.pC7), dt = tsc - s.pTsc;
		s.deep = (uint32_t)(d >= dt ? 100 : d * 100 / dt);
	}
	s.pTsc = tsc; s.pC6 = c6; s.pC7 = c7;
	if (!s.typ) { uint32_t a, b, cc, d; cpuidx(0x1A, 0, a, b, cc, d); s.typ = a ? a : 1; cpuidx(5, 0, a, b, cc, d); s.cpuid5 = d; }
	s.n++; s.sumNs += ns; if (ns > s.maxNs) s.maxNs = ns;
	if (ns >= (uint64_t)gLateMs * 1000000ULL) {
		Snap p = {}; p.latNs = ns; p.at = t0; p.deep = s.deep;
		uint64_t st = 0; asm volatile("movq %%gs:0x28, %0" : "=r"(st));   // cpu_int_state
		uint8_t b[0xd8];
		if (st && rd(st, b, sizeof(b)) && *(uint32_t *)b == 0xF) {        // x86_SAVED_STATE64
			p.rip = *(uint64_t *)(b + 0xb8); p.user = (*(uint64_t *)(b + 0xc0) & 3) != 0;
			p.rflags = *(uint64_t *)(b + 0xc8);
			uint64_t fp = *(uint64_t *)(b + 0x70);
			for (int i = 0; i < 6 && !p.user && fp && !(fp & 7); i++) {
				uint64_t f[2]; if (!rd(fp, f, sizeof(f))) break;
				p.fr[i] = f[1]; if (f[0] <= fp) break; fp = f[0];
			}
		}
		s.last = p; if (ns > s.worst.latNs) s.worst = p;
		s.late++; s.newLate = 1;
	}
	s.sentAt = 0;
}

static const char *ctype(int c) { return c < 2 || (c >= 10 && c <= 13) ? "P" : c >= 14 ? "LP-E" : "E"; }   // this HP (255H)
static uint64_t un(uint64_t a) { vm_offset_t u = 0; if (gUnslide && a >= 0xffffff8000000000ULL) gUnslide(a, &u); return u; }
static void fmtSnap(char *o, size_t n, int c, const Snap &p) {
	snprintf(o, n, "cpu %d %s %llu ms deep %u%% rip %#llx (unslid %#llx) IF %llu %s fr %#llx %#llx %#llx %#llx %#llx %#llx",
	         c, ctype(c), p.latNs / 1000000, p.deep, p.rip, un(p.rip), (p.rflags >> 9) & 1, p.user ? "user" : "kernel",
	         p.fr[0], p.fr[1], p.fr[2], p.fr[3], p.fr[4], p.fr[5]);
}

static uint64_t gPk[8], gPkTsc; static char gPkText[200];
static void pkgSample() {   // package C-state residency share since the previous sample (package-scope MSRs)
	static const uint32_t m[7] = {0x60D, 0x3F8, 0x3F9, 0x3FA, 0x630, 0x631, 0x632};
	static const char *nm[7] = {"PC2", "PC3", "PC6", "PC7", "PC8", "PC9", "PC10"};
	const uint64_t t = rdtsc64(); uint64_t v[7]; size_t k = 0;
	for (int i = 0; i < 7; i++) v[i] = msr(m[i]);
	if (gPkTsc && t > gPkTsc) {
		k += (size_t)snprintf(gPkText + k, sizeof(gPkText) - k, "over %llu ms:", (t - gPkTsc) / 3686400ULL);
		for (int i = 0; i < 7 && k < sizeof(gPkText); i++)
			k += (size_t)snprintf(gPkText + k, sizeof(gPkText) - k, " %s %llu%%", nm[i], (v[i] - gPk[i]) * 100 / (t - gPkTsc));
	}
	for (int i = 0; i < 7; i++) gPk[i] = v[i];
	gPkTsc = t;
}

static void publish() {
	if (!gSvc) return;
	char t[260];
	OSArray *per = OSArray::withCapacity(16), *late = OSArray::withCapacity(16);
	const uint32_t n = *gRealNcpus < kMaxCpu ? *gRealNcpus : kMaxCpu;
	uint64_t tot = 0, totLate = 0;
	for (uint32_t c = 0; c < n; c++) {
		Slot &s = gS[c]; tot += s.n; totLate += s.late;
		snprintf(t, sizeof(t), "cpu %u %s type %#x cpuid5 %#x: n %llu avg %llu us max %llu us late %llu pending-max %llu ms deep %u%%",
		         c, ctype((int)c), s.typ >> 24, s.cpuid5, s.n, s.n ? s.sumNs / s.n / 1000 : 0, s.maxNs / 1000, s.late,
		         s.pendMaxNs / 1000000, s.deep);
		if (OSString *o = OSString::withCString(t)) { per->setObject(o); o->release(); }
		if (s.worst.latNs) { fmtSnap(t, sizeof(t), (int)c, s.worst); if (OSString *o = OSString::withCString(t)) { late->setObject(o); o->release(); } }
	}
	gSvc->setProperty("PerCPU", per); gSvc->setProperty("Late", late); per->release(); late->release();
	pkgSample(); gSvc->setProperty("Package", gPkText);
	snprintf(t, sizeof(t), "on: period %u ms, late >= %u ms, %llu responses, %llu late, gen %u%s, kernel ref %#llx (_mp_cpus_call)",
	         gPeriodMs, gLateMs, tot, totLate, gGen, gPaused ? ", paused (sleep)" : "", gKernRef);
	gSvc->setProperty("Status", t);
}

static void tick(thread_call_param_t, thread_call_param_t) {
	static uint32_t k;
	if (!gPaused && gReady) {
		const uint64_t now = mach_absolute_time();
		const uint32_t n = *gRealNcpus < kMaxCpu ? *gRealNcpus : kMaxCpu, gen = gGen;
		uint64_t mask = 0;
		for (uint32_t c = 0; c < n; c++) {
			Slot &s = gS[c];
			if (const uint64_t t0 = s.sentAt) {   // still outstanding: never resend, report how long
				uint64_t ns; absolutetime_to_nanoseconds(now - t0, &ns);
				if (ns > s.pendMaxNs) s.pendMaxNs = ns;
				if (ns >= (uint64_t)gLateMs * 1000000ULL && (uint32_t)(ns / 1000000000ULL) != s.lastPendLog) {
					s.lastPendLog = (uint32_t)(ns / 1000000000ULL);
					IOLog("IPIProbe: cpu %u (%s) has not answered for %llu ms\n", c, ctype((int)c), ns / 1000000);
				}
				continue;
			}
			s.lastPendLog = ~0u; s.sentGen = gen; s.sentAt = now; mask |= 1ULL << c;
		}
		if (mask) gCall(mask, NOSYNC, probeAction, (void *)(uintptr_t)gen);
		for (uint32_t c = 0; c < n; c++)
			if (gS[c].newLate) {
				gS[c].newLate = 0; char t[260]; fmtSnap(t, sizeof(t), (int)c, gS[c].last);
				IOLog("IPIProbe: LATE %s\n", t);
			}
		if (++k % (10000 / gPeriodMs + 1) == 0) publish();
	}
	uint64_t dl; clock_interval_to_deadline(gPeriodMs, kMillisecondScale, &dl);
	thread_call_enter_delayed(gTick, dl);
}

static IOReturn sleepH(void *, void *, UInt32 type, IOService *, void *, vm_size_t) {
	if (type == kIOMessageSystemWillSleep) {
		gPaused = 1; __atomic_add_fetch(&gGen, 1, __ATOMIC_ACQ_REL);
		for (auto &s : gS) s.sentAt = 0;
	} else if (type == kIOMessageSystemHasPoweredOn) {
		for (auto &s : gS) { s.sentAt = 0; s.pTsc = 0; }
		gPaused = 0;
	}
	return kIOReturnSuccess;
}

static void dumpXcpmTable() {   // live xcpm_cstate_table: {u32 id, u32 MWAIT hint, u32 enabled, u32, u64 min idle ns}, id 100 ends it
	char t[400]; size_t k = 0;
	const uint8_t *p = gXcpmTable ? *gXcpmTable : nullptr;
	k += (size_t)snprintf(t, sizeof(t), "%s", p ? "" : "table pointer not set");
	for (int i = 0; p && i < 20 && k < sizeof(t); i++, p += 0x18) {
		const uint32_t id = *(const uint32_t *)p, hint = *(const uint32_t *)(p + 4), en = *(const uint32_t *)(p + 8);
		k += (size_t)snprintf(t + k, sizeof(t) - k, "C%u:%#x%s>=%lluus ", id, hint, en ? "" : "(off)", *(const uint64_t *)(p + 16) / 1000);
		if (id == 100) break;
	}
	gSvc->setProperty("XCPM C-states", t);
	IOLog("IPIProbe: XCPM C-states %s\n", t);
}

class IPIProbeSvc : public IOService {
	OSDeclareDefaultStructors(IPIProbeSvc)
public:
	bool start(IOService *provider) override {
		if (!IOService::start(provider)) return false;
		gSvc = this;
		uint32_t v = 0;
		if (!PE_parse_boot_argn("ipiprobe", &v, sizeof(v)) || v < 100 || v > 10000) {
			setProperty("Status", "off (no ipiprobe=<100..10000 ms> boot-arg)");
			registerService(); return true;
		}
		gPeriodMs = v;
		if (PE_parse_boot_argn("ipiprobe_late", &v, sizeof(v)) && v >= 5 && v <= 5000) gLateMs = v;
		if (!gReady) { setProperty("Status", "off (kernel symbols not resolved)"); registerService(); return true; }
		dumpXcpmTable();
		if (IOPMrootDomain *r = getPMRootDomain()) gSleepN = r->registerInterest(gIOGeneralInterest, sleepH, nullptr, nullptr);
		gTick = thread_call_allocate(tick, nullptr);
		uint64_t dl; clock_interval_to_deadline(5000, kMillisecondScale, &dl);   // first round 5 s after start
		thread_call_enter_delayed(gTick, dl);
		setProperty("Status", "starting");
		IOLog("IPIProbe: on, period %u ms, late >= %u ms, sleep notifier %d\n", gPeriodMs, gLateMs, gSleepN != nullptr);
		registerService();
		return true;
	}
};
OSDefineMetaClassAndStructors(IPIProbeSvc, IOService)

static void install(KernelPatcher &p) {
	auto K = KernelPatcher::KernelID;
	auto s = [&](const char *n) { mach_vm_address_t a = p.solveSymbol(K, n); p.clearError(); return a; };
	gCall = (MpCpusCallFn)s("_mp_cpus_call");
	gRdmsr = (RdmsrCarefullyFn)s("_rdmsr_carefully");
	gNofault = (NofaultCopyFn)s("_ml_nofault_copy");
	gUnslide = (UnslideFn)s("_vm_kernel_unslide_or_perm_external");
	gCpuNumber = (CpuNumberFn)s("_cpu_number");
	gRealNcpus = (uint32_t *)s("_real_ncpus");
	gXcpmTable = (uint8_t **)s("_xcpm_cstate_table");
	gKernRef = (uint64_t)gCall;
	gReady = gCall && gRdmsr && gNofault && gCpuNumber && gRealNcpus;
	SYSLOG("ipiprobe", "symbols %s", gReady ? "resolved" : "MISSING");
}

static const char *bootargOff[] {"-ipiprobeoff"};
static const char *bootargDebug[] {"-ipiprobedbg"};
PluginConfiguration ADDPR(config) {
	xStringify(PRODUCT_NAME),
	parseModuleVersion(xStringify(MODULE_VERSION)),
	LiluAPI::AllowNormal,
	bootargOff, arrsize(bootargOff),
	bootargDebug, arrsize(bootargDebug),
	nullptr, 0,
	KernelVersion::Tahoe,
	KernelVersion::Tahoe,
	[]() {
		uint32_t v = 0;
		if (!PE_parse_boot_argn("ipiprobe", &v, sizeof(v))) return;   // off: resolve nothing
		lilu.onPatcherLoadForce([](void *, KernelPatcher &p) { install(p); });
	},
};
