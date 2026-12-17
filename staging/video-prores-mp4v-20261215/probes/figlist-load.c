// figlist: read-only listing of VideoToolbox's decoder FigRegistry items in this process (no GPU, no writes).
// Shows whether an item (e.g. jpeg.ajpeg, gated by IORegistryRequiredKey) is present and whether its factory loads.
#include <CoreFoundation/CoreFoundation.h>
#include <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <malloc/malloc.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
extern OSStatus VTCopyVideoDecoderList(CFDictionaryRef, CFArrayRef *);
static CFTypeID (*GetTypeID)(void); static OSStatus (*CopyItemList)(CFTypeRef, CFArrayRef *, int *);
static OSStatus (*GetFactory)(CFTypeRef, int, void **); static OSStatus (*Create)(CFAllocatorRef, CFStringRef, CFTypeRef *);
static int is_dec(CFTypeRef r) { CFStringRef d = CFCopyDescription(r); int ok = d && CFStringFind(d, CFSTR("Class ID: com.apple.videotoolbox.videodecoder\n"), 0).location != kCFNotFound; if (d) CFRelease(d); return ok; }
int main(int argc, char **argv) {
	GetTypeID = dlsym(RTLD_DEFAULT, "FigRegistryGetTypeID"); CopyItemList = dlsym(RTLD_DEFAULT, "FigRegistryCopyItemList");
	GetFactory = dlsym(RTLD_DEFAULT, "FigRegistryItemGetFactory"); Create = dlsym(RTLD_DEFAULT, "FigRegistryCreate");
	CFArrayRef l = NULL; VTCopyVideoDecoderList(NULL, &l); if (l) CFRelease(l);
	CFTypeRef mine = NULL; Create(NULL, CFSTR("figlist.probe"), &mine); uintptr_t isa = *(uintptr_t *)mine;
	CFTypeRef reg = NULL;
	for (uint32_t i = 0; i < _dyld_image_count() && !reg; i++) {
		if (!strstr(_dyld_get_image_name(i), "/VideoToolbox.framework/Versions/A/VideoToolbox")) continue;
		const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(i); intptr_t slide = _dyld_get_image_vmaddr_slide(i);
		const struct load_command *lc = (const void *)(mh + 1);
		for (uint32_t k = 0; k < mh->ncmds && !reg; k++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
			if (lc->cmd != LC_SEGMENT_64) continue; const struct segment_command_64 *sg = (const void *)lc;
			if (strncmp(sg->segname, "__DATA", 6) || !(sg->initprot & 2)) continue;
			const uintptr_t *w = (const uintptr_t *)(sg->vmaddr + slide);
			for (size_t j = 0; j < sg->vmsize / 8; j++) { uintptr_t v = w[j];
				if (v < 0x100000000ULL || (v & 7) || v >= 0x7ff000000000ULL || !malloc_zone_from_ptr((void *)v) || malloc_size((void *)v) < 0x40) continue;
				if (*(uintptr_t *)v != isa || CFGetTypeID((CFTypeRef)v) != GetTypeID()) continue;
				if (is_dec((CFTypeRef)v)) { reg = (CFTypeRef)v; break; } }
		}
	}
	if (!reg) { printf("decoder registry not found\n"); return 1; }
	CFArrayRef items = NULL; CopyItemList(reg, &items, NULL);
	printf("%ld decoder items\n", (long)CFArrayGetCount(items));
	for (CFIndex i = 0; i < CFArrayGetCount(items); i++) {
		CFTypeRef it = CFArrayGetValueAtIndex(items, i); char buf[4096]; CFStringRef d = CFCopyDescription(it);
		CFStringGetCString(d, buf, sizeof buf, kCFStringEncodingUTF8); CFRelease(d);
		char *p = strstr(buf, "Class Implementation ID: "); if (!p) continue; p += 25; char *e = strchr(p, '\n'); if (e) *e = 0;
		int want = argc < 2; for (int a = 1; a < argc; a++) if (strstr(p, argv[a])) want = 1;
		if (!want) continue;
		void *slot = *(void **)((char *)it + 0x48);
		void *f = (void *)1; OSStatus r = (argc > 1) ? GetFactory(it, atoi(getenv("GF") ?: "0"), &f) : 1;
		printf("  %-60s slot+0x48=%p%s", p, slot, argc > 1 ? "" : "\n");
		if (argc > 1) { Dl_info di = {0}; if (r == 0 && f) dladdr(f, &di); printf(" GetFactory=%d %p %s slot-after=%p\n", (int)r, r ? NULL : f, di.dli_sname ? di.dli_sname : "", *(void **)((char *)it + 0x48)); }
	}
	return 0;
}
