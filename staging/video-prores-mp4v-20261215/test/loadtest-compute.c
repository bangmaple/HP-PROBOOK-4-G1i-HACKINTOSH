// SPDX-License-Identifier: MIT
// loadtest-compute <libintelxeav1dec.dylib>: dlopen of the patched merged library in a plain process ("loadtest-compute").
// With neither enable-vt-prores nor enable-vt-mp4v installed, libxevtcompute must not be mapped 2 s after the load
// (patch 04 does nothing without its flags). Run with XEJPEG_OFF=1 INTELXE_NO_VENC=1 so the other gates stay quiet too.
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
	const char *flags[] = { "/Library/GPUBundles/xemtl/enable-vt-prores", "/Library/GPUBundles/xemtl/enable-vt-mp4v" };
	for (int i = 0; i < 2; i++) if (access(flags[i], F_OK) == 0) { printf("refusing: %s exists\n", flags[i]); return 2; }
	if (argc < 2) return 2;
	void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
	if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }
	sleep(2);
	int bad = 0;
	for (uint32_t i = 0; i < _dyld_image_count(); i++) if (strstr(_dyld_get_image_name(i), "libxevtcompute")) { printf("unexpected image: %s\n", _dyld_get_image_name(i)); bad++; }
	printf("%s: %u images, libxevtcompute mapped %d\n", bad ? "FAIL" : "ok", _dyld_image_count(), bad);
	return bad != 0;
}
