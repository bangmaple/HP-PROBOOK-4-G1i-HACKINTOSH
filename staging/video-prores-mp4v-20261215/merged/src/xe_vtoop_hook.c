// SPDX-License-Identifier: MIT
// xe_vtoop_hook.c: out-of-process (system-wide) IntelXe VideoToolbox decode for the HP ProBook 4 G1i / Arc 140T.
//
// Linked into the "system" build of libintelxeav1dec.dylib. XeMTLDriver (Fromnowon 0033) dlopens that library inside
// VTDecoderXPCService when the media GT is up, so this constructor runs there and nowhere else that matters.
//
// Why: on macOS 26.7.3 a decoder registered with VTRegisterVideoDecoderWithInfo exists only in the registering process,
// and VideoToolbox picks the decoder on the CLIENT side (tested: an in-process registration is tried in the client;
// Apple's bundle decoders run in VTDecoderXPCService). Clients that cannot load XeMTLDriver - Safari's
// com.apple.WebKit.GPU (its sandbox denies file-map-executable on /Library/GPUBundles) - never see our decoder, and a
// third-party bundle in /Library/Video/Plug-Ins is refused (FigRegistry checks it against an Apple-anchor requirement).
// So the XeGfx core (NVRAM xegfx-vt-oop=1) publishes the IOAVD*DecodeCapabilities keys on an IOService named
// "IntelAccelerator", which makes Apple's own AppleVideoDecoder.bundle items (avd.avc / avd.hevc / avd.vp9 / avd.av1)
// eligible in every client. Those items run here, in VTDecoderXPCService; this file points their cached factory at the
// IntelXe decoders, so the client's request for "Apple's AVD decoder" is served by Vulkan Video on the media GT.
//
// The hook touches CoreMedia's private FigRegistry: it finds VideoToolbox's decoder registry by type id, lists its items
// with FigRegistryCopyItemList, and writes the item's factory slot only after FigRegistryItemGetFactory(item, 0, ..)
// reads the very same value from it (layout check); any mismatch leaves the item alone. It does nothing unless:
//   - the process is VTDecoderXPCService (or its Zonto twin), XE_VTOOP_OFF is not set,
//   - /Library/GPUBundles/xemtl/enable-vt-oop exists, is root-owned and not group/other-writable,
//   - the kernel's IntelAccelerator nub with the XeGfxVTOOP property is there (gate + media GT up).
// Log: log show --last 10m --predicate 'subsystem == "com.hp.xegfx" AND category == "vtoop"'
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <VideoToolbox/VideoToolbox.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <malloc/malloc.h>
#include <os/log.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct OpaqueVTVideoDecoder *XeDecRef;
extern OSStatus IntelXeAV1_CreateInstance(FourCharCode, CFAllocatorRef, XeDecRef *);
extern OSStatus IntelXeH264Dec_CreateInstance(FourCharCode, CFAllocatorRef, XeDecRef *);
extern OSStatus IntelXeHEVCDec_CreateInstance(FourCharCode, CFAllocatorRef, XeDecRef *);
extern OSStatus IntelXeVP9Dec_CreateInstance(FourCharCode, CFAllocatorRef, XeDecRef *);

#define XE_FLAG "/Library/GPUBundles/xemtl/enable-vt-oop"
#define FACTORY_SLOT 0x48	/* FigRegistryItem's cached factory (CoreMedia 26.7.3); verified at run time below */

static os_log_t g_log;
static _Atomic int g_created[4];

// Only the plain codec types: the AVD items also match drmi/cavc/qavc/zavc (FairPlay), qhvc/chvc/ohvc and qvp9/qav1,
// which our decoder cannot take. Refusing them makes VideoToolbox fall back to its next decoder, as for any decoder
// whose factory fails.
static OSStatus wrap(int i, FourCharCode c, CFAllocatorRef a, XeDecRef *out)
{
	OSStatus st;
	switch (i) {
	case 0: if (c != 'avc1') return kVTCouldNotFindVideoDecoderErr; st = IntelXeH264Dec_CreateInstance(c, a, out); break;
	case 1: if (c != 'hvc1' && c != 'hev1') return kVTCouldNotFindVideoDecoderErr; st = IntelXeHEVCDec_CreateInstance(c, a, out); break;
	case 2: if (c != 'vp09') return kVTCouldNotFindVideoDecoderErr; st = IntelXeVP9Dec_CreateInstance(c, a, out); break;
	default: if (c != 'av01') return kVTCouldNotFindVideoDecoderErr; st = IntelXeAV1_CreateInstance(c, a, out); break;
	}
	if (atomic_fetch_add(&g_created[i], 1) == 0 || st)
		os_log(g_log, "vtoop: IntelXe decoder for %{public}.4s created in pid %d: %d", (const char *)&(uint32_t){ CFSwapInt32HostToBig(c) }, getpid(), (int)st);
	return st;
}
static OSStatus wrapAVC(FourCharCode c, CFAllocatorRef a, XeDecRef *o) { return wrap(0, c, a, o); }
static OSStatus wrapHEVC(FourCharCode c, CFAllocatorRef a, XeDecRef *o) { return wrap(1, c, a, o); }
static OSStatus wrapVP9(FourCharCode c, CFAllocatorRef a, XeDecRef *o) { return wrap(2, c, a, o); }
static OSStatus wrapAV1(FourCharCode c, CFAllocatorRef a, XeDecRef *o) { return wrap(3, c, a, o); }

static const struct { const char *id; void *factory; } k_items[] = {
	{ "com.apple.videotoolbox.videodecoder.avd.avc", (void *)wrapAVC },
	{ "com.apple.videotoolbox.videodecoder.avd.hevc", (void *)wrapHEVC },
	{ "com.apple.videotoolbox.videodecoder.avd.vp9", (void *)wrapVP9 },
	{ "com.apple.videotoolbox.videodecoder.avd.av1", (void *)wrapAV1 },
};

static CFTypeID (*p_FigRegistryGetTypeID)(void);
static OSStatus (*p_FigRegistryCopyItemList)(CFTypeRef, CFArrayRef *, int *);
static OSStatus (*p_FigRegistryItemGetFactory)(CFTypeRef, int, void **);

static bool flag_ok(void)
{
	struct stat sb;
	return stat(XE_FLAG, &sb) == 0 && sb.st_uid == 0 && !(sb.st_mode & (S_IWGRP | S_IWOTH));
}

static bool nub_ok(void)
{
	io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("IntelAccelerator"));
	bool ok = false;
	if (s) {
		CFTypeRef v = IORegistryEntryCreateCFProperty(s, CFSTR("XeGfxVTOOP"), kCFAllocatorDefault, 0);
		ok = v != NULL;
		if (v) CFRelease(v);
		IOObjectRelease(s);
	}
	return ok;
}

// "Class Implementation ID: <id>\n" out of CoreMedia's own debug description of a FigRegistryItem
static bool item_id_is(CFTypeRef item, const char *want)
{
	char buf[2048], key[] = "Class Implementation ID: ";
	CFStringRef d = CFCopyDescription(item);
	bool r = false;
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

static bool registry_is_decoder(CFTypeRef reg)
{
	CFStringRef *cls = dlsym(RTLD_DEFAULT, "kCMObjectLibraryClassID_VideoDecoder");
	CFStringRef want = cls && *cls ? *cls : CFSTR("com.apple.videotoolbox.videodecoder");
	CFStringRef d = CFCopyDescription(reg);
	bool r = false;
	if (d) {
		CFStringRef needle = CFStringCreateWithFormat(NULL, NULL, CFSTR("Class ID: %@\n"), want);
		r = needle && CFStringFind(d, needle, 0).location != kCFNotFound;
		if (needle) CFRelease(needle);
		CFRelease(d);
	}
	return r;
}

// VideoToolbox keeps its decoder registry in a static; look for a pointer of FigRegistry type in its writable segments
static OSStatus (*p_FigRegistryCreate)(CFAllocatorRef, CFStringRef, CFTypeRef *);

// The first word of a CF object (its isa) is the same for every instance of a CF type. Learn FigRegistry's from a
// throwaway registry of our own, so the scan below only ever calls CFGetTypeID on objects that already look like one
// (CFGetTypeID on an arbitrary heap block - an ObjC object, say - would message garbage).
static uintptr_t figregistry_isa(void)
{
	static uintptr_t isa;
	CFTypeRef mine = NULL;
	if (isa) return isa;
	if (!p_FigRegistryCreate) p_FigRegistryCreate = dlsym(RTLD_DEFAULT, "FigRegistryCreate");
	if (p_FigRegistryCreate && !p_FigRegistryCreate(kCFAllocatorDefault, CFSTR("com.hp.xegfx.vtoop.probe"), &mine) && mine) {
		if (CFGetTypeID(mine) == p_FigRegistryGetTypeID()) isa = *(const uintptr_t *)mine;
		CFRelease(mine);
	}
	return isa;
}

static CFTypeRef find_decoder_registry(void)
{
	CFTypeID tid = p_FigRegistryGetTypeID();
	uintptr_t isa = figregistry_isa();
	if (!isa) {
		os_log(g_log, "vtoop: cannot learn FigRegistry's class word - off");
		return NULL;
	}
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

static int hook_once(void)
{
	CFTypeRef reg = find_decoder_registry();
	CFArrayRef items = NULL;
	int done = 0;
	if (!reg) {
		os_log(g_log, "vtoop: VideoToolbox decoder registry not found in pid %d", getpid());
		return -1;
	}
	if (p_FigRegistryCopyItemList(reg, &items, NULL) || !items) {
		os_log(g_log, "vtoop: FigRegistryCopyItemList failed");
		return -1;
	}
	for (CFIndex i = 0; i < CFArrayGetCount(items); i++) {
		CFTypeRef it = CFArrayGetValueAtIndex(items, i);
		for (size_t k = 0; k < sizeof(k_items) / sizeof(k_items[0]); k++) {
			if (!item_id_is(it, k_items[k].id)) continue;
			void **slot = (void **)((char *)it + FACTORY_SLOT), *seen = (void *)1, *after = NULL;
			if (malloc_size(it) < FACTORY_SLOT + sizeof(void *) || p_FigRegistryItemGetFactory(it, 0, &seen) || seen != *slot) {
				os_log(g_log, "vtoop: %{public}s: factory slot layout differs - left alone", k_items[k].id);
				continue;
			}
			if (*slot != k_items[k].factory) {
				*slot = k_items[k].factory;
				p_FigRegistryItemGetFactory(it, 0, &after);
				if (after != k_items[k].factory) {
					*slot = seen;	/* put it back */
					os_log(g_log, "vtoop: %{public}s: write did not stick - restored", k_items[k].id);
					continue;
				}
			}
			done++;
		}
	}
	CFRelease(items);
	os_log(g_log, "vtoop: %d/4 AVD registry items now served by IntelXe in pid %d (%{public}s)", done, getpid(), getprogname());
	return done;
}

/*
 * libxejpegdec.dylib (MFX JPEG + MPEG-2 decoders, ~/hackintosh/usb/video-jpeg-20261215): loaded in the processes that
 * load this library (Metal clients and VTDecoderXPCService; never WindowServer), but only when it is installed
 * root-owned and one of its flag files exists. Never from inside dlopen: the load and its XeMedia_Attach() run on a
 * queue (see the deadlock note below); XeMedia_Attach does in-process registrations, or in VTDecoderXPCService its
 * registry takeover. Any failure (no library, no symbol, refused device) leaves Apple's decoders in place.
 * Integrated build 2026-12-15 (video-integrated-20261215) on top of video-jpeg's libintelxeav1dec-attach.patch:
 *   - lstat + regular file (as venc_autoreg.c), in a root-owned, not group/other-writable directory;
 *   - WindowServer skipped (as venc_autoreg.c; it never decodes JPEG/MPEG-2 through VideoToolbox);
 *   - XEMPEG2_OFF honoured before loading: with only enable-vt-mpeg2 and XEMPEG2_OFF set nothing is loaded.
 */
#define XE_MEDIA_DIR "/Library/GPUBundles/xemtl"
#define XE_MEDIA_LIB XE_MEDIA_DIR "/libxejpegdec.dylib"
static bool media_root_only(const char *p, bool want_reg)
{
	struct stat sb;
	if (lstat(p, &sb) != 0 || sb.st_uid != 0 || (sb.st_mode & (S_IWGRP | S_IWOTH))) return false;
	return want_reg ? S_ISREG(sb.st_mode) : S_ISDIR(sb.st_mode);
}
static void xe_media_chain(const char *me)
{
	if (!me || !strcmp(me, "WindowServer") || getenv("XEJPEG_OFF")) return;
	bool jpeg = media_root_only(XE_MEDIA_DIR "/enable-vt-jpeg", true);
	bool mpeg2 = media_root_only(XE_MEDIA_DIR "/enable-vt-mpeg2", true) && !getenv("XEMPEG2_OFF");
	if (!jpeg && !mpeg2) return;   // no flag: nothing is loaded, the process behaves exactly as with 374d286a
	if (!media_root_only(XE_MEDIA_DIR, false) || !media_root_only(XE_MEDIA_LIB, true)) return;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		void *h = dlopen(XE_MEDIA_LIB, RTLD_NOW | RTLD_LOCAL);
		int (*attach)(void) = h ? (int (*)(void))dlsym(h, "XeMedia_Attach") : NULL;
		if (attach) attach();
	});
}

/*
 * libxevtcompute.dylib (~/hackintosh/usb/video-prores-mp4v-20261215): ProRes 422/4444 on Vulkan compute (FFmpeg's
 * ProRes hwaccel on the render GT, CPU fallback) and MPEG-4 Part 2 on the CPU (libavcodec into IOSurfaces). Neither is
 * fixed-function decode. Same gate as libxejpegdec above: root-owned flag file enable-vt-prores and/or enable-vt-mp4v,
 * root-owned regular library in the root-owned directory, never WindowServer, per-process kill switches XECOMPUTE_OFF,
 * XEPRORES_OFF, XEMP4V_OFF; loaded and attached on a queue, never inside dlopen. No flag: nothing is loaded.
 */
#define XE_COMPUTE_LIB XE_MEDIA_DIR "/libxevtcompute.dylib"
static void xe_compute_chain(const char *me)
{
	if (!me || !strcmp(me, "WindowServer") || getenv("XECOMPUTE_OFF")) return;
	bool pr = media_root_only(XE_MEDIA_DIR "/enable-vt-prores", true) && !getenv("XEPRORES_OFF");
	bool mp = media_root_only(XE_MEDIA_DIR "/enable-vt-mp4v", true) && !getenv("XEMP4V_OFF");
	if (!pr && !mp) return;
	if (!media_root_only(XE_MEDIA_DIR, false) || !media_root_only(XE_COMPUTE_LIB, true)) return;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		void *h = dlopen(XE_COMPUTE_LIB, RTLD_NOW | RTLD_LOCAL);
		int (*attach)(void) = h ? (int (*)(void))dlsym(h, "XeCompute_Attach") : NULL;
		if (attach) attach();
	});
}

__attribute__((constructor)) static void xe_vtoop_init(void)
{
	const char *me = getprogname();
	xe_media_chain(me);
	xe_compute_chain(me);
	if (!me || (strcmp(me, "VTDecoderXPCService") && strcmp(me, "VTDecoderXPCServiceZonto"))) return;
	g_log = os_log_create("com.hp.xegfx", "vtoop");
	if (getenv("XE_VTOOP_OFF")) { os_log(g_log, "vtoop: XE_VTOOP_OFF set"); return; }
	if (!flag_ok()) { os_log(g_log, "vtoop: %{public}s absent or not root-owned - off", XE_FLAG); return; }
	if (!nub_ok()) { os_log(g_log, "vtoop: no IntelAccelerator/XeGfxVTOOP nub (NVRAM xegfx-vt-oop, media GT) - off"); return; }
	p_FigRegistryGetTypeID = dlsym(RTLD_DEFAULT, "FigRegistryGetTypeID");
	p_FigRegistryCopyItemList = dlsym(RTLD_DEFAULT, "FigRegistryCopyItemList");
	p_FigRegistryItemGetFactory = dlsym(RTLD_DEFAULT, "FigRegistryItemGetFactory");
	if (!p_FigRegistryGetTypeID || !p_FigRegistryCopyItemList || !p_FigRegistryItemGetFactory) {
		os_log(g_log, "vtoop: CoreMedia FigRegistry symbols missing - off");
		return;
	}
	/*
	 * NOT here (fix 2026-12-15): this constructor runs inside dlopen(), i.e. with dyld's loader lock held, on the
	 * thread where XeMTLDriver's registration block dlopens this library. Calling VideoToolbox from here
	 * (VTIsHardwareDecodeSupported) deadlocked every VTDecoderXPCService: it waits for VideoToolbox's device-list
	 * pthread_once, whose owner - the XPC thread serving the client's first session - is inside Metal ->
	 * -[XeMTLDevice initWithAcceleratorPort:] -> dlopen(libvulkan_intel) waiting for that loader lock (sample of
	 * VTDecoderXPCService, boot 04:51: no vtoop line, every out-of-process decode hung). The hook runs on a queue
	 * once dlopen has returned.
	 */
	os_log(g_log, "vtoop: hook deferred out of the loader lock in pid %d", getpid());
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
		// usually the registry exists already (a client's first session started this service): patch it before that
		// session picks its factory; only otherwise make VideoToolbox build it
		if (find_decoder_registry() == NULL)
			(void)VTIsHardwareDecodeSupported('hvc1');
		if (hook_once() < 4) {
			// a later rescan or a lazily built registry: try twice more, then give up
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				if (hook_once() < 4)
					dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ hook_once(); });
			});
		}
	});
}

// for tests: run the hook in any process (vtoopcheck --selftest-hook), still behind the same flag/nub checks
__attribute__((visibility("default"))) int XeVTOOP_HookSelfTest(int force_any_process)
{
	if (!g_log) g_log = os_log_create("com.hp.xegfx", "vtoop");
	p_FigRegistryGetTypeID = dlsym(RTLD_DEFAULT, "FigRegistryGetTypeID");
	p_FigRegistryCopyItemList = dlsym(RTLD_DEFAULT, "FigRegistryCopyItemList");
	p_FigRegistryItemGetFactory = dlsym(RTLD_DEFAULT, "FigRegistryItemGetFactory");
	if (!p_FigRegistryGetTypeID || !p_FigRegistryCopyItemList || !p_FigRegistryItemGetFactory) return -2;
	if (!force_any_process && (!flag_ok() || !nub_ok())) return -3;
	(void)VTIsHardwareDecodeSupported('hvc1');
	return hook_once();
}
