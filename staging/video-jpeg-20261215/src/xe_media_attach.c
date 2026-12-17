// SPDX-License-Identifier: MIT
// xe_media_attach.c: how libxejpegdec.dylib's decoders reach VideoToolbox clients.
//
// XeMedia_Attach() is the single entry point. It is meant to be called by libintelxeav1dec.dylib (the library XeMTLDriver
// already dlopens in every Metal process and in VTDecoderXPCService) from its deferred, out-of-the-loader-lock block,
// after dlopen("/Library/GPUBundles/xemtl/libxejpegdec.dylib") - see patches/libintelxeav1dec-attach.patch. Nothing here
// runs from a constructor (the 04:51 VTDecoderXPCService deadlock came from calling VideoToolbox inside dlopen).
//
//  - In VTDecoderXPCService (where clients' out-of-process decodes run, Safari/QuickTime/AVFoundation/UVC webcams):
//    points FigRegistry items' cached factory at our wrappers, the technique proven by xe_vtoop_hook.c (4/4 AVD items):
//      jpeg  (flag enable-vt-jpeg):  com.apple.videotoolbox.videodecoder.jpeg.ajpeg - Apple's HW JPEG item (JPEGVideoDecoder
//            .bundle; 'jpeg' + 'dmb1', VTIsHardwareAccelerated, CMDependencies IORegistryRequiredKey AppleJPEGNumCores).
//            Its x86_64 slice is an empty stub (no code, no H1JPEGVideoDecoder_CreateInstance), so on Intel Macs the item
//            can never work; clients only consider it once a device nub carries AppleJPEGNumCores (core patch
//            patches/xegfx-core-applejpeg-key.patch, NVRAM xegfx-vt-jpeg=1). With both, every client sees a HW JPEG
//            decoder (VTIsHardwareDecodeSupported('jpeg'), RequireHardwareAcceleratedVideoDecoder) served by the MFX.
//            Optional (flag enable-vt-jpeg-swslots): also Apple's software items jpeg / jpeg.applejpeg / dmb1 /
//            dmb1.applejpeg, so clients get the MFX without the core patch (they still see "software").
//      mp2v  (flag enable-vt-mpeg2): com.apple.videotoolbox.videodecoder.mpeg2 (Apple's software MPEG-2 item; there is no
//            Apple HW MPEG-2 item to borrow, so clients still see "software"). 'mp1v' and any refusal go to Apple's
//            original factory, which is also what the decoder hands a session it cannot take to.
//  - In any other process: in-process registrations (XeJpeg_Register / XeMpeg2_Register, same flags).
//
// STATUS: compiled offline; the registry lookup was exercised read-only (probes/figlist.c); writes never ran.
#include <CoreFoundation/CoreFoundation.h>
#include <VideoToolbox/VideoToolbox.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <malloc/malloc.h>
#include <os/log.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "xej_vtdec.h"

#define FACTORY_SLOT 0x48   /* FigRegistryItem's cached factory (CoreMedia 26.7.3), verified at run time as xe_vtoop_hook.c */
#define XEJ_SWSLOTS_FLAG "/Library/GPUBundles/xemtl/enable-vt-jpeg-swslots"

typedef OSStatus (*Factory)(FourCharCode, CFAllocatorRef, VTVideoDecoderRef *);
extern OSStatus VTCopyVideoDecoderList(CFDictionaryRef, CFArrayRef *);
static os_log_t g_log;
static CFTypeID (*p_FigRegistryGetTypeID)(void);
static OSStatus (*p_FigRegistryCopyItemList)(CFTypeRef, CFArrayRef *, int *);
static OSStatus (*p_FigRegistryItemGetFactory)(CFTypeRef, int, void **);
static OSStatus (*p_FigRegistryCreate)(CFAllocatorRef, CFStringRef, CFTypeRef *);

// ---- wrappers ---------------------------------------------------------------------------------------------------
enum { W_AJPEG, W_JPEG, W_JPEG_AJ, W_DMB1, W_DMB1_AJ, W_MPEG2, W_N };
static const char *const k_ids[W_N] = {
	"com.apple.videotoolbox.videodecoder.jpeg.ajpeg", "com.apple.videotoolbox.videodecoder.jpeg",
	"com.apple.videotoolbox.videodecoder.jpeg.applejpeg", "com.apple.videotoolbox.videodecoder.dmb1",
	"com.apple.videotoolbox.videodecoder.dmb1.applejpeg", "com.apple.videotoolbox.videodecoder.mpeg2" };
static Factory g_orig[W_N];          // Apple's factory each item had before we pointed it at ours (NULL: none / stub)
static int g_patched[W_N];

static OSStatus wrap(int w, FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out)
{
	OSStatus st = kVTCouldNotFindVideoDecoderErr;
	if (w == W_MPEG2 ? c == kCMVideoCodecType_MPEG2Video : (c == kCMVideoCodecType_JPEG || c == kCMVideoCodecType_JPEG_OpenDML))
		st = w == W_MPEG2 ? XeMpeg2Dec_CreateInstance(c, a, out) : XeJpegDec_CreateInstance(c, a, out);
	if (st && g_orig[w]) st = g_orig[w](c, a, out);   // refused / other codec type (mp1v): Apple's own decoder
	return st;
}
static OSStatus wAJPEG(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_AJPEG, c, a, o); }
static OSStatus wJPEG(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_JPEG, c, a, o); }
static OSStatus wJPEGAJ(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_JPEG_AJ, c, a, o); }
static OSStatus wDMB1(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_DMB1, c, a, o); }
static OSStatus wDMB1AJ(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_DMB1_AJ, c, a, o); }
static OSStatus wMPEG2(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *o) { return wrap(W_MPEG2, c, a, o); }
static const Factory k_wrap[W_N] = { wAJPEG, wJPEG, wJPEGAJ, wDMB1, wDMB1AJ, wMPEG2 };

// ---- CoreMedia's decoder registry (as xe_vtoop_hook.c, fixed version of 2026-12-15) ------------------------------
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
	if (!p_FigRegistryCreate(kCFAllocatorDefault, CFSTR("io.hackintosh.xejpeg.probe"), &mine) && mine) {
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
			const uintptr_t *w = (const uintptr_t *)(sg->vmaddr + slide);
			for (size_t j = 0; j < sg->vmsize / sizeof(uintptr_t); j++) {
				uintptr_t v = w[j];
				if (v < 0x100000000ULL || (v & 7) || v >= 0x7ff000000000ULL) continue;
				if (!malloc_zone_from_ptr((const void *)v) || malloc_size((const void *)v) < 0x40) continue;
				if (*(const uintptr_t *)v != isa || CFGetTypeID((CFTypeRef)v) != tid) continue;
				if (registry_is_decoder((CFTypeRef)v)) return (CFTypeRef)v;
			}
		}
	}
	return NULL;
}

// Apple's factory for an item (the original if we have pointed the item at ours); used by the MPEG-2 decoder to hand a
// session over. NULL if unknown.
__attribute__((visibility("default"))) void *xema_apple_factory(const char *impl_id)
{
	for (int w = 0; w < W_N; w++) if (g_patched[w] && !strcmp(k_ids[w], impl_id)) return (void *)g_orig[w];
	if (syms()) return NULL;
	CFTypeRef reg = find_decoder_registry();
	CFArrayRef items = NULL;
	void *f = NULL;
	if (!reg) {   // not built yet in this process: VideoToolbox builds it for its decoder list (no device enumeration)
		CFArrayRef l = NULL;
		VTCopyVideoDecoderList(NULL, &l);
		if (l) CFRelease(l);
		reg = find_decoder_registry();
	}
	if (!reg || p_FigRegistryCopyItemList(reg, &items, NULL) || !items) return NULL;
	for (CFIndex i = 0; i < CFArrayGetCount(items) && !f; i++) {
		CFTypeRef it = CFArrayGetValueAtIndex(items, i);
		void *g = NULL;
		if (!item_id_is(it, impl_id)) continue;
		// flag 0 returns only an already-resolved factory (VideoToolbox's built-in items: mpeg2, jpeg, dmb1 and their
		// .applejpeg twins are); flag 1 also loads a plug-in bundle (needed for bundle items, e.g. prores/mp4v).
		if (p_FigRegistryItemGetFactory(it, 0, &g) || !g) { g = NULL; p_FigRegistryItemGetFactory(it, 1, &g); }
		if (g) {
			int ours = 0;
			for (int w = 0; w < W_N; w++) ours |= g == (void *)k_wrap[w];
			if (!ours) f = g;
		}
	}
	CFRelease(items);
	return f;
}

// points the wanted items at our wrappers; returns how many are now ours
static int hook_once(const int want[W_N])
{
	CFTypeRef reg = find_decoder_registry();
	CFArrayRef items = NULL;
	int done = 0, wanted = 0;
	for (int w = 0; w < W_N; w++) wanted += want[w];
	if (!reg || p_FigRegistryCopyItemList(reg, &items, NULL) || !items) {
		os_log(g_log, "xemedia: decoder registry not found in pid %d", getpid());
		return -1;
	}
	for (CFIndex i = 0; i < CFArrayGetCount(items); i++) {
		CFTypeRef it = CFArrayGetValueAtIndex(items, i);
		for (int w = 0; w < W_N; w++) {
			if (!want[w] || !item_id_is(it, k_ids[w])) continue;
			void **slot = (void **)((char *)it + FACTORY_SLOT), *seen = (void *)1, *after = NULL;
			if (malloc_size(it) < FACTORY_SLOT + sizeof(void *)) continue;
			// Apple's original factory is kept for hand-over: if it is not resolved yet (a bundle item), load it (flag 1)
			// so g_orig is not NULL. Not for jpeg.ajpeg: its x86_64 slice is a stub that cannot load (-12692).
			if (w != W_AJPEG && !*slot) { void *ld = NULL; p_FigRegistryItemGetFactory(it, 1, &ld); }
			if (p_FigRegistryItemGetFactory(it, 0, &seen) || seen != *slot) {
				os_log(g_log, "xemedia: %{public}s: factory slot layout differs - left alone", k_ids[w]);
				continue;
			}
			if (seen != (void *)k_wrap[w]) {
				// the same ID can be on more than one item (mpeg2: mp2v and mp1v); all point at the same Apple factory
				if (!g_orig[w]) g_orig[w] = (Factory)seen;
				*slot = (void *)k_wrap[w];
				p_FigRegistryItemGetFactory(it, 0, &after);
				if (after != (void *)k_wrap[w]) {
					*slot = seen;
					os_log(g_log, "xemedia: %{public}s: write did not stick - restored", k_ids[w]);
					continue;
				}
			}
			g_patched[w] = 1;
			done++;
		}
	}
	CFRelease(items);
	os_log(g_log, "xemedia: %d registry items (of %d kinds wanted) now served by the MFX in pid %d (%{public}s)", done, wanted, getpid(), getprogname());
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

// Entry point (see top). Must not be called with dyld's loader lock held. Returns what it set up:
// bit 0 JPEG in-process, bit 1 MPEG-2 in-process, bit 2 out-of-process hook started.
__attribute__((visibility("default"))) int XeMedia_Attach(void)
{
	static int once = -1;
	if (once >= 0) return once;
	once = 0;
	g_log = os_log_create("io.hackintosh.xejpeg", "attach");
	if (getenv("XEJPEG_OFF")) { os_log(g_log, "xemedia: XEJPEG_OFF set"); return 0; }
	const char *me = getprogname();
	int xpc = me && (!strcmp(me, "VTDecoderXPCService") || !strcmp(me, "VTDecoderXPCServiceZonto"));
	int jpeg = xejv_flag_ok(XEJ_FLAG_FILE), mpeg2 = xejv_flag_ok(XEM2_FLAG_FILE) && !getenv("XEMPEG2_OFF");
	if (!jpeg && !mpeg2) return 0;
	if (!xpc) {
		if (jpeg && XeJpeg_Register(0) > 0) once |= 1;
		if (mpeg2 && XeMpeg2_Register(0) > 0) once |= 2;
		return once;
	}
	if (syms()) { os_log(g_log, "xemedia: CoreMedia FigRegistry symbols missing - off"); return 0; }
	g_want[W_AJPEG] = jpeg;
	g_want[W_JPEG] = g_want[W_JPEG_AJ] = g_want[W_DMB1] = g_want[W_DMB1_AJ] = jpeg && xejv_flag_ok(XEJ_SWSLOTS_FLAG);
	g_want[W_MPEG2] = mpeg2;
	hook_with_retries();
	once |= 4;
	return once;
}

// tests: run the hook in this process (still needs the flags unless force); returns hook_once's count
__attribute__((visibility("default"))) int XeMedia_HookSelfTest(int force)
{
	if (!g_log) g_log = os_log_create("io.hackintosh.xejpeg", "attach");
	if (syms()) return -2;
	int want[W_N] = { 0 };
	want[W_AJPEG] = force || xejv_flag_ok(XEJ_FLAG_FILE);
	want[W_MPEG2] = force || xejv_flag_ok(XEM2_FLAG_FILE);
	CFArrayRef l = NULL;
	VTCopyVideoDecoderList(NULL, &l);          // makes VideoToolbox build its registry (no device enumeration)
	if (l) CFRelease(l);
	for (int w = 0; w < W_N; w++) g_want[w] = want[w];
	return hook_once(want);
}
