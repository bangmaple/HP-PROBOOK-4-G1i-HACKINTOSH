// SPDX-License-Identifier: MIT
// xec_attach.c: how libxevtcompute.dylib's decoders reach VideoToolbox clients (same model as libxejpegdec's
// xe_media_attach.c, video-jpeg-20261215).
//
// XeCompute_Attach() is the single entry point. libintelxeav1dec.dylib (patch 04, xe_vtoop_hook.c) dlopens this
// library and calls it from a dispatch queue, never inside dlopen (the 04:51 VTDecoderXPCService deadlock), only when
// the library is root-owned and enable-vt-prores or enable-vt-mp4v is root-owned in /Library/GPUBundles/xemtl.
//  - In VTDecoderXPCService (where clients' out-of-process decodes run): CoreMedia registry items get their cached
//    factory pointed at our wrappers (the technique proven by xe_vtoop_hook.c, 4/4 AVD items):
//      prores.afterburner (flag enable-vt-prores): Apple's Afterburner item (AppleAfterburnerProResDecoder.bundle,
//          x86_64, VTIsHardwareAccelerated, rating 1000, ProRes 422/4444 + RAW, CMDependencies IORegistryRequiredKey
//          IOAfterburnerProResDecode). Clients only consider it once a device nub carries that key (core patch 05,
//          NVRAM xegfx-vt-prores=1); then VTIsHardwareDecodeSupported('apcn'...) is YES in every client, and the item
//          runs here, served by our ProRes decoder. Without an Afterburner card Apple's own factory fails cleanly
//          (proven: err 45 "No matching drivers found"), so ProRes RAW and anything we refuse still goes to Apple's
//          next decoder.
//      prores (flag enable-vt-prores-swslots): Apple's software ProRes item, so clients get the GPU decoder without
//          the core key (they still see "software").
//      mp4v (flag enable-vt-mp4v): Apple's software MPEG-4 Part 2 item (AppleMP4V.bundle). There is no Apple hardware
//          mp4v item anywhere, so clients still see "software" out of process; in-process registrations (Metal
//          clients) carry VTIsHardwareAccelerated.
//  - In any other process: in-process registrations with VTIsHardwareAccelerated (XeProRes_Register/XeMp4v_Register).
// Every wrapper falls back to Apple's original factory for a codec type or stream it does not take.
#include "xec.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <malloc/malloc.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <libavutil/log.h>

#define FACTORY_SLOT 0x48   /* FigRegistryItem's cached factory (CoreMedia 26.7.3), verified at run time as xe_vtoop_hook.c */

extern OSStatus VTCopyVideoDecoderList(CFDictionaryRef, CFArrayRef *);
XecStats g_xec_stats;

os_log_t xec_log(void) { static os_log_t l; static dispatch_once_t o; dispatch_once(&o, ^{ l = os_log_create("io.hackintosh.xevtcompute", "decoder"); }); return l; }

int xec_flag_ok(const char *path)
{
	struct stat sb;
	return lstat(path, &sb) == 0 && S_ISREG(sb.st_mode) && sb.st_uid == 0 && !(sb.st_mode & (S_IWGRP | S_IWOTH));
}

static void av_log_cb(void *avcl, int level, const char *fmt, va_list vl)
{
	(void)avcl;
	if (level > AV_LOG_ERROR) return;
	char b[512]; vsnprintf(b, sizeof b, fmt, vl);
	os_log_error(xec_log(), "xec: libav: %{public}s", b);
}
void xec_av_log_init(void) { static dispatch_once_t o; dispatch_once(&o, ^{ if (!getenv("XEC_AVLOG")) av_log_set_callback(av_log_cb); }); }

int xec_register(const FourCharCode *codecs, int n, CFStringRef impl_id, XecFactory fn)
{
	int done = 0;
	for (int i = 0; i < n; i++) {
		int32_t rating = 1000;
		CFNumberRef rn = CFNumberCreate(NULL, kCFNumberSInt32Type, &rating);
		const void *k[] = { CFSTR("CMClassImplementationID"), CFSTR("VTRating"), CFSTR("VTIsHardwareAccelerated") };
		const void *v[] = { impl_id, rn, kCFBooleanTrue };
		CFDictionaryRef info = CFDictionaryCreate(NULL, k, v, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		OSStatus r = VTRegisterVideoDecoderWithInfo(codecs[i], info, fn);
		CFRelease(info); CFRelease(rn);
		if (!r) done++;
		else os_log_error(xec_log(), "xec: register %.4s -> %d", (const char *)&(uint32_t){ CFSwapInt32HostToBig(codecs[i]) }, (int)r);
	}
	return done;
}

// ---- wrappers ---------------------------------------------------------------------------------------------------
enum { W_AFTERBURNER, W_PRORES, W_MP4V, W_N };
static const char *const k_ids[W_N] = {
	"com.apple.videotoolbox.videodecoder.prores.afterburner", XEC_APPLE_PRORES, XEC_APPLE_MP4V };
static XecFactory g_orig[W_N];
static int g_patched[W_N];

static int is_prores(FourCharCode c)
{
	return c == 'apco' || c == 'apcs' || c == 'apcn' || c == 'apch' || c == 'ap4h' || c == 'ap4x';
}
static OSStatus wrap(int w, FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out)
{
	OSStatus st = kVTCouldNotFindVideoDecoderErr;
	if (w == W_MP4V ? c == kCMVideoCodecType_MPEG4Video : is_prores(c))
		st = w == W_MP4V ? XeMp4vDec_CreateInstance(c, a, out) : XeProResDec_CreateInstance(c, a, out);
	if (st && g_orig[w]) st = g_orig[w](c, a, out);   // refused / other codec type (ProRes RAW): Apple's own factory
	return st;
}
static OSStatus wAB(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_AFTERBURNER, c, a, o); }
static OSStatus wPR(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_PRORES, c, a, o); }
static OSStatus wMP(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_MP4V, c, a, o); }
static const XecFactory k_wrap[W_N] = { wAB, wPR, wMP };

// ---- CoreMedia's decoder registry (as xe_vtoop_hook.c / xe_media_attach.c) --------------------------------------
static CFTypeID (*p_FigRegistryGetTypeID)(void);
static OSStatus (*p_FigRegistryCopyItemList)(CFTypeRef, CFArrayRef *, int *);
static OSStatus (*p_FigRegistryItemGetFactory)(CFTypeRef, int, void **);
static OSStatus (*p_FigRegistryCreate)(CFAllocatorRef, CFStringRef, CFTypeRef *);
static int syms(void)
{
	p_FigRegistryGetTypeID = dlsym(RTLD_DEFAULT, "FigRegistryGetTypeID");
	p_FigRegistryCopyItemList = dlsym(RTLD_DEFAULT, "FigRegistryCopyItemList");
	p_FigRegistryItemGetFactory = dlsym(RTLD_DEFAULT, "FigRegistryItemGetFactory");
	p_FigRegistryCreate = dlsym(RTLD_DEFAULT, "FigRegistryCreate");
	return p_FigRegistryGetTypeID && p_FigRegistryCopyItemList && p_FigRegistryItemGetFactory && p_FigRegistryCreate ? 0 : -1;
}
static int item_id_is(CFTypeRef item, const char *want)
{
	char buf[2048], key[] = "Class Implementation ID: ";
	CFStringRef d = CFCopyDescription(item);
	int r = 0;
	if (d && CFStringGetCString(d, buf, sizeof(buf), kCFStringEncodingUTF8)) {
		const char *p = strstr(buf, key);
		if (p) {
			p += sizeof(key) - 1;
			size_t n = strlen(want);
			r = !strncmp(p, want, n) && (p[n] == '\n' || p[n] == '\r' || p[n] == 0);
		}
	}
	if (d) CFRelease(d);
	return r;
}
static int registry_is_decoder(CFTypeRef reg)
{
	CFStringRef d = CFCopyDescription(reg);
	int r = d && CFStringFind(d, CFSTR("Class ID: com.apple.videotoolbox.videodecoder\n"), 0).location != kCFNotFound;
	if (d) CFRelease(d);
	return r;
}
static uintptr_t figregistry_isa(void)
{
	static uintptr_t isa;
	CFTypeRef mine = NULL;
	if (isa) return isa;
	if (!p_FigRegistryCreate(kCFAllocatorDefault, CFSTR("io.hackintosh.xevtcompute.probe"), &mine) && mine) {
		if (CFGetTypeID(mine) == p_FigRegistryGetTypeID()) isa = *(const uintptr_t *)mine;
		CFRelease(mine);
	}
	return isa;
}
static CFTypeRef find_decoder_registry(void)
{
	CFTypeID tid = p_FigRegistryGetTypeID();
	uintptr_t isa = figregistry_isa();
	if (!isa) return NULL;
	for (uint32_t i = 0; i < _dyld_image_count(); i++) {
		const char *n = _dyld_get_image_name(i);
		if (!n || !strstr(n, "/VideoToolbox.framework/Versions/A/VideoToolbox")) continue;
		const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(i);
		intptr_t slide = _dyld_get_image_vmaddr_slide(i);
		const struct load_command *lc = (const void *)(mh + 1);
		for (uint32_t k = 0; k < mh->ncmds; k++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
			if (lc->cmd != LC_SEGMENT_64) continue;
			const struct segment_command_64 *sg = (const void *)lc;
			if (strncmp(sg->segname, "__DATA", 6) || !(sg->initprot & VM_PROT_WRITE)) continue;
			const uintptr_t *wp = (const uintptr_t *)(sg->vmaddr + slide);
			for (size_t j = 0; j < sg->vmsize / sizeof(uintptr_t); j++) {
				uintptr_t v = wp[j];
				if (v < 0x100000000ULL || (v & 7) || v >= 0x7ff000000000ULL) continue;
				if (!malloc_zone_from_ptr((const void *)v) || malloc_size((const void *)v) < 0x40) continue;
				if (*(const uintptr_t *)v != isa || CFGetTypeID((CFTypeRef)v) != tid) continue;
				if (registry_is_decoder((CFTypeRef)v)) return (CFTypeRef)v;
			}
		}
	}
	return NULL;
}

// Apple's factory for an item (the original if we have pointed the item at ours, never one of our wrappers). The
// in-process registrations (VTRegisterVideoDecoderWithInfo) are separate items, so Apple's bundle items keep theirs.
XecFactory xec_apple_factory(const char *impl_id)
{
	for (int w = 0; w < W_N; w++) if (g_patched[w] && !strcmp(k_ids[w], impl_id)) return g_orig[w];
	if (syms()) return NULL;
	CFTypeRef reg = find_decoder_registry();
	CFArrayRef items = NULL;
	void *f = NULL;
	if (!reg) {
		CFArrayRef l = NULL;
		VTCopyVideoDecoderList(NULL, &l);
		if (l) CFRelease(l);
		reg = find_decoder_registry();
	}
	if (!reg || p_FigRegistryCopyItemList(reg, &items, NULL) || !items) return NULL;
	for (CFIndex i = 0; i < CFArrayGetCount(items) && !f; i++) {
		CFTypeRef it = CFArrayGetValueAtIndex(items, i);
		void *g = NULL;
		// flag 1: load the bundle if it is not loaded yet (flag 0 only returns the cached slot, NULL in a client
		// that has not used the item; tested 2026-12-15 with probes/figlist-load.c)
		if (item_id_is(it, impl_id) && !p_FigRegistryItemGetFactory(it, 1, &g) && g) {
			int ours = 0;
			for (int w = 0; w < W_N; w++) ours |= g == (void *)k_wrap[w];
			if (!ours) f = g;
		}
	}
	CFRelease(items);
	return (XecFactory)f;
}

// ---- hand-over to Apple's decoder ----------------------------------------------------------------------------------
extern const VTVideoDecoderVTable *CMBaseObjectGetVTable(CMBaseObjectRef);
const VTVideoDecoderClass *xec_apple_cls(const XecApple *a) { return CMBaseObjectGetVTable(VTVideoDecoderGetCMBaseObject(a->d))->derivedClass; }
const CMBaseClass *xec_apple_base(const XecApple *a) { return CMBaseObjectGetVTable(VTVideoDecoderGetCMBaseObject(a->d))->baseClass; }
int xec_apple_start(XecApple *a, const char *impl_id, FourCharCode c, VTVideoDecoderSession s, CMVideoFormatDescriptionRef fd)
{
	if (a->d) return 0;
	XecFactory f = xec_apple_factory(impl_id);
	VTVideoDecoderRef d = NULL;
	OSStatus r = f ? f(c, NULL, &d) : -1;
	if (!f || r || !d) { os_log_error(xec_log(), "xec: Apple's %{public}s: factory %p -> %d", impl_id, f, (int)r); return -1; }
	const VTVideoDecoderVTable *vt = CMBaseObjectGetVTable(VTVideoDecoderGetCMBaseObject(d));
	r = vt && vt->derivedClass && vt->derivedClass->startSession && vt->derivedClass->decodeFrame ? vt->derivedClass->startSession(d, s, fd) : -2;
	if (r) {
		os_log_error(xec_log(), "xec: Apple's %{public}s: StartSession -> %d", impl_id, (int)r);
		CFRelease(d);
		return -1;
	}
	a->d = d;
	return 0;
}

// ---- registry takeover in VTDecoderXPCService ------------------------------------------------------------------------
static int hook_once(const int want[W_N])
{
	CFTypeRef reg = find_decoder_registry();
	CFArrayRef items = NULL;
	int done = 0, wanted = 0;
	for (int w = 0; w < W_N; w++) wanted += want[w];
	if (!reg || p_FigRegistryCopyItemList(reg, &items, NULL) || !items) {
		os_log(xec_log(), "xec: decoder registry not found in pid %d", getpid());
		return -1;
	}
	for (CFIndex i = 0; i < CFArrayGetCount(items); i++) {
		CFTypeRef it = CFArrayGetValueAtIndex(items, i);
		for (int w = 0; w < W_N; w++) {
			if (!want[w] || !item_id_is(it, k_ids[w])) continue;
			void **slot = (void **)((char *)it + FACTORY_SLOT), *seen = (void *)1, *after = NULL;
			// load Apple's bundle first (GetFactory flag 1), so the original factory we keep for refusals and
			// hand-overs is the real one and not the NULL of a not-yet-loaded item
			if (malloc_size(it) < FACTORY_SLOT + sizeof(void *) || p_FigRegistryItemGetFactory(it, 1, &seen) || !seen || seen != *slot) {
				os_log(xec_log(), "xec: %{public}s: factory slot layout differs - left alone", k_ids[w]);
				continue;
			}
			if (seen != (void *)k_wrap[w]) {
				if (!g_orig[w]) g_orig[w] = (XecFactory)seen;
				*slot = (void *)k_wrap[w];
				p_FigRegistryItemGetFactory(it, 0, &after);
				if (after != (void *)k_wrap[w]) {
					*slot = seen;
					os_log(xec_log(), "xec: %{public}s: write did not stick - restored", k_ids[w]);
					continue;
				}
			}
			g_patched[w] = 1;
			done++;
		}
	}
	CFRelease(items);
	os_log(xec_log(), "xec: %d registry items (of %d kinds wanted) now served by xevtcompute in pid %d (%{public}s)", done, wanted, getpid(), getprogname());
	return done;
}

static int g_want[W_N];
static void hook_with_retries(void)
{
	if (hook_once(g_want) > 0) return;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		if (hook_once(g_want) <= 0)
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ hook_once(g_want); });
	});
}

static int want_prores(void) { return xec_flag_ok(XEC_FLAG_PRORES) && !getenv("XEPRORES_OFF"); }
static int want_mp4v(void) { return xec_flag_ok(XEC_FLAG_MP4V) && !getenv("XEMP4V_OFF"); }

// Entry point. Must not be called with dyld's loader lock held. Returns what it set up:
// bit 0 ProRes in-process, bit 1 MPEG-4 in-process, bit 2 out-of-process hook started.
__attribute__((visibility("default"))) int XeCompute_Attach(void)
{
	static int once = -1;
	if (once >= 0) return once;
	once = 0;
	if (getenv("XECOMPUTE_OFF")) { os_log(xec_log(), "xec: XECOMPUTE_OFF set"); return 0; }
	const char *me = getprogname();
	if (!me || !strcmp(me, "WindowServer")) return 0;
	int xpc = !strcmp(me, "VTDecoderXPCService") || !strcmp(me, "VTDecoderXPCServiceZonto");
	int pr = want_prores(), mp = want_mp4v();
	if (!pr && !mp) return 0;
	if (!xpc) {
		if (pr && XeProRes_Register(0) > 0) once |= 1;
		if (mp && XeMp4v_Register(0) > 0) once |= 2;
		return once;
	}
	if (syms()) { os_log(xec_log(), "xec: CoreMedia FigRegistry symbols missing - off"); return 0; }
	g_want[W_AFTERBURNER] = pr;
	g_want[W_PRORES] = pr && xec_flag_ok(XEC_FLAG_PRSW);
	g_want[W_MP4V] = mp;
	hook_with_retries();
	once |= 4;
	return once;
}

// tests: run the hook in this process; mask bit 0 afterburner, 1 prores sw slot, 2 mp4v (ignores the flag files)
__attribute__((visibility("default"))) int XeCompute_HookSelfTest(int mask)
{
	if (syms()) return -2;
	int want[W_N] = { mask & 1, (mask >> 1) & 1, (mask >> 2) & 1 };
	CFArrayRef l = NULL;
	VTCopyVideoDecoderList(NULL, &l);
	if (l) CFRelease(l);
	for (int w = 0; w < W_N; w++) g_want[w] = want[w];
	return hook_once(want);
}

__attribute__((visibility("default"))) void XeCompute_Stats(XecStats *out) { if (out) *out = g_xec_stats; }
