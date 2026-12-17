// loadtest.c: OFFLINE load test of the real integrated libintelxeav1dec.dylib in an ordinary process (name "loadtest").
// dlopen only: no VideoToolbox/Metal call is made by this program, and in a non-VTDecoderXPCService process the
// library's constructors only check flag files. Passes if, 2 s after the load, none of libxejpegdec / libintelxevenc /
// libvulkan_intel(_venc) / XeMTLDriver / libdrm is mapped (Metal.framework itself is mapped as a VideoToolbox dependency; no device is created). Meaningful only while NO enable-venc / enable-vt-jpeg / enable-vt-mpeg2
// flag is installed (it refuses otherwise).   usage: loadtest <libintelxeav1dec.dylib>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
	const char *flags[] = { "/Library/GPUBundles/xemtl/enable-venc", "/Library/GPUBundles/xemtl/enable-vt-jpeg", "/Library/GPUBundles/xemtl/enable-vt-mpeg2" };
	for (int i = 0; i < 3; i++) if (access(flags[i], F_OK) == 0) { printf("refusing: %s exists\n", flags[i]); return 2; }
	if (argc < 2) return 2;
	void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
	if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }
	sleep(2);
	int bad = 0;
	for (uint32_t i = 0; i < _dyld_image_count(); i++) {
		const char *n = _dyld_get_image_name(i);
		if (strstr(n, "libxejpegdec") || strstr(n, "libintelxevenc") || strstr(n, "libvulkan_intel") || strstr(n, "XeMTL") || strstr(n, "GPUBundles/xemtl/libdrm")) { printf("unexpected image: %s\n", n); bad++; }
	}
	printf("%s: %u images, %d unexpected; exports %s\n", bad ? "FAIL" : "ok", _dyld_image_count(), bad, dlsym(h, "XeVTOOP_HookSelfTest") ? "ok" : "MISSING");
	return bad != 0;
}
