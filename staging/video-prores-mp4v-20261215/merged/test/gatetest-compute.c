// SPDX-License-Identifier: MIT
// gatetest-compute.c: OFFLINE unit test of the three gates in libintelxeav1dec.dylib (integrated build + patch 04,
// libxevtcompute). A copy of video-integrated-20261215/test/gatetest.c: its 31 cases unchanged (libxevtcompute must
// never load in them) plus the enable-vt-prores / enable-vt-mp4v cases.
// It #includes the real src/xe_vtoop_hook.c and src/venc_autoreg.c with lstat/access/getprogname/dlopen/dispatch_async
// replaced by mocks, so it never loads libxejpegdec/libintelxevenc, never calls VideoToolbox/Metal/Vulkan, and needs no
// root files. Checks, for every flag/ownership/env/process combination below, which library the constructor would load.
//   build: test/build-tests.sh      run: build/gatetest   (exit 0 = all pass)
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
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// ---- mocks ---------------------------------------------------------------------------------------------------------
typedef struct { const char *path; int exists; uid_t uid; mode_t mode; } FakeFile;
static FakeFile g_fs[32]; static int g_nfs;
static const char *g_prog = "vtdtest";
static char g_loaded[8][128]; static int g_nloaded;
static void fs_reset(void) { g_nfs = 0; g_nloaded = 0; }
static void fs_add(const char *p, uid_t uid, mode_t mode) { g_fs[g_nfs++] = (FakeFile){ p, 1, uid, mode }; }
static FakeFile *fs_find(const char *p) { for (int i = 0; i < g_nfs; i++) if (!strcmp(g_fs[i].path, p)) return &g_fs[i]; return NULL; }
static int mock_lstat(const char *p, struct stat *sb) {
	FakeFile *f = fs_find(p);
	if (!f) return -1;
	memset(sb, 0, sizeof *sb); sb->st_uid = f->uid; sb->st_mode = f->mode; return 0;
}
static int mock_access(const char *p, int m) { (void)m; FakeFile *f = fs_find(p); return f && !S_ISLNK(f->mode) ? 0 : -1; }
static const char *mock_getprogname(void) { return g_prog; }
static void *mock_dlopen(const char *p, int m) { (void)m; if (g_nloaded < 8) strlcpy(g_loaded[g_nloaded++], p, 128); return NULL; }
static int g_blocks;
static void mock_dispatch_async(dispatch_queue_t q, dispatch_block_t b) { (void)q; g_blocks++; b(); }   // run inline

#define lstat mock_lstat
#define access mock_access
#define getprogname mock_getprogname
#define dlopen mock_dlopen
#define dispatch_async mock_dispatch_async
#define constructor used
// decoder factories referenced by the hook's wrappers (never called here)
typedef struct OpaqueVTVideoDecoder *XeDecRef_t;
OSStatus IntelXeAV1_CreateInstance(FourCharCode c, CFAllocatorRef a, XeDecRef_t *o) { return -1; }
OSStatus IntelXeH264Dec_CreateInstance(FourCharCode c, CFAllocatorRef a, XeDecRef_t *o) { return -1; }
OSStatus IntelXeHEVCDec_CreateInstance(FourCharCode c, CFAllocatorRef a, XeDecRef_t *o) { return -1; }
OSStatus IntelXeVP9Dec_CreateInstance(FourCharCode c, CFAllocatorRef a, XeDecRef_t *o) { return -1; }
#include "../src/xe_vtoop_hook.c"
#include "../src/venc_autoreg.c"
#undef dlopen
#undef getprogname

// ---- cases ---------------------------------------------------------------------------------------------------------
#define DIR_ "/Library/GPUBundles/xemtl"
#define REG (S_IFREG | 0644)
#define LIBM (S_IFREG | 0755)
static const char *JLIB = DIR_ "/libxejpegdec.dylib", *ENC = DIR_ "/libintelxevenc.dylib", *CLIB = DIR_ "/libxevtcompute.dylib";
static int fails, total;
static int loaded(const char *p) { for (int i = 0; i < g_nloaded; i++) if (!strcmp(g_loaded[i], p)) return 1; return 0; }
static void base_files(void) {   // the integrated install with every flag off
	fs_reset();
	fs_add(DIR_, 0, S_IFDIR | 0755);
	fs_add(JLIB, 0, LIBM); fs_add(ENC, 0, LIBM); fs_add(DIR_ "/libvulkan_intel_venc.dylib", 0, LIBM); fs_add(CLIB, 0, LIBM);
}
static void check3(const char *name, int want_jpeg, int want_venc, int want_comp) {
	g_nloaded = 0; g_blocks = 0;
	xe_media_chain(g_prog);   // what xe_vtoop_init calls first, in every process
	xe_compute_chain(g_prog);
	xe_venc_autoreg();
	int j = loaded(JLIB), v = loaded(ENC), c = loaded(CLIB);
	total++;
	int ok = j == want_jpeg && v == want_venc && c == want_comp && g_nloaded == want_jpeg + want_venc + want_comp;
	if (!ok) fails++;
	printf("%-4s %-62s jpeglib %d/%d  venc %d/%d  compute %d/%d  (dlopen calls %d)\n", ok ? "ok" : "FAIL", name, j, want_jpeg, v, want_venc, c, want_comp, g_nloaded);
}
static void check(const char *name, int want_jpeg, int want_venc) { check3(name, want_jpeg, want_venc, 0); }
int main(void) {
	unsetenv("XEJPEG_OFF"); unsetenv("XEMPEG2_OFF"); unsetenv("INTELXE_NO_VENC");
	// 1. all flags off: nothing is loaded (= 374d286a behaviour)
	base_files(); check("files installed, no flag", 0, 0);
	fs_reset(); check("nothing installed", 0, 0);
	// 2. JPEG / MPEG-2 gate
	base_files(); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("enable-vt-jpeg", 1, 0);
	base_files(); fs_add(DIR_ "/enable-vt-mpeg2", 0, REG); check("enable-vt-mpeg2", 1, 0);
	base_files(); fs_add(DIR_ "/enable-vt-jpeg-swslots", 0, REG); check("enable-vt-jpeg-swslots alone (needs enable-vt-jpeg)", 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-jpeg", 501, REG); check("enable-vt-jpeg owned by a user", 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-jpeg", 0, S_IFREG | 0664); check("enable-vt-jpeg group-writable", 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-jpeg", 0, S_IFLNK | 0755); check("enable-vt-jpeg is a symlink", 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-jpeg", 0, S_IFDIR | 0755); check("enable-vt-jpeg is a directory", 0, 0);
	base_files(); g_fs[1].uid = 501; fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("libxejpegdec owned by a user", 0, 0);
	base_files(); g_fs[1].mode = S_IFREG | 0777; fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("libxejpegdec world-writable", 0, 0);
	base_files(); g_fs[1].path = "/nonexistent"; fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("libxejpegdec absent", 0, 0);
	base_files(); g_fs[0].mode = S_IFDIR | 0777; fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("xemtl directory world-writable", 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); setenv("XEJPEG_OFF", "1", 1); check("enable-vt-jpeg + XEJPEG_OFF", 0, 0); unsetenv("XEJPEG_OFF");
	base_files(); fs_add(DIR_ "/enable-vt-mpeg2", 0, REG); setenv("XEJPEG_OFF", "1", 1); check("enable-vt-mpeg2 + XEJPEG_OFF", 0, 0); unsetenv("XEJPEG_OFF");
	base_files(); fs_add(DIR_ "/enable-vt-mpeg2", 0, REG); setenv("XEMPEG2_OFF", "1", 1); check("enable-vt-mpeg2 + XEMPEG2_OFF", 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-mpeg2", 0, REG); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("jpeg + mpeg2 + XEMPEG2_OFF (JPEG still on)", 1, 0); unsetenv("XEMPEG2_OFF");
	// 3. encoder gate
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); check("enable-venc", 0, 1);
	base_files(); fs_add(DIR_ "/enable-venc-av1", 0, REG); check("enable-venc-av1 alone (needs enable-venc)", 0, 0);
	base_files(); fs_add(DIR_ "/enable-venc", 501, REG); check("enable-venc owned by a user", 0, 0);
	base_files(); fs_add(DIR_ "/enable-venc", 0, S_IFREG | 0666); check("enable-venc world-writable", 0, 0);
	base_files(); g_fs[2].path = "/nonexistent"; fs_add(DIR_ "/enable-venc", 0, REG); check("enable-venc, libintelxevenc absent", 0, 0);
	base_files(); g_fs[3].mode = S_IFLNK | 0755; fs_add(DIR_ "/enable-venc", 0, REG); check("enable-venc, venc ANV is a symlink", 0, 0);
	base_files(); g_fs[0].uid = 501; fs_add(DIR_ "/enable-venc", 0, REG); check("enable-venc, xemtl directory owned by a user", 0, 0);
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); setenv("INTELXE_NO_VENC", "1", 1); check("enable-venc + INTELXE_NO_VENC", 0, 0); unsetenv("INTELXE_NO_VENC");
	// 4. independence + process filter
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("venc + jpeg", 1, 1);
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); setenv("XEJPEG_OFF", "1", 1); check("venc + jpeg, XEJPEG_OFF (venc unaffected)", 0, 1); unsetenv("XEJPEG_OFF");
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); setenv("INTELXE_NO_VENC", "1", 1); check("venc + jpeg, INTELXE_NO_VENC (jpeg unaffected)", 1, 0); unsetenv("INTELXE_NO_VENC");
	g_prog = "WindowServer";
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("WindowServer, venc + jpeg", 0, 0);
	g_prog = "VTDecoderXPCService";
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); check("VTDecoderXPCService, venc + jpeg (jpeg = registry takeover)", 1, 0);
	g_prog = "VTDecoderXPCServiceZonto";
	base_files(); fs_add(DIR_ "/enable-venc", 0, REG); fs_add(DIR_ "/enable-vt-mpeg2", 0, REG); check("VTDecoderXPCServiceZonto, venc + mpeg2", 1, 0);
	// 5. libxevtcompute gate (patch 04)
	g_prog = "vtdtest";
	unsetenv("XECOMPUTE_OFF"); unsetenv("XEPRORES_OFF"); unsetenv("XEMP4V_OFF");
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); check3("enable-vt-prores", 0, 0, 1);
	base_files(); fs_add(DIR_ "/enable-vt-mp4v", 0, REG); check3("enable-vt-mp4v", 0, 0, 1);
	base_files(); fs_add(DIR_ "/enable-vt-prores-swslots", 0, REG); check3("enable-vt-prores-swslots alone (needs enable-vt-prores)", 0, 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-prores", 501, REG); check3("enable-vt-prores owned by a user", 0, 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-mp4v", 0, S_IFREG | 0666); check3("enable-vt-mp4v world-writable", 0, 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, S_IFLNK | 0755); check3("enable-vt-prores is a symlink", 0, 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-mp4v", 0, S_IFDIR | 0755); check3("enable-vt-mp4v is a directory", 0, 0, 0);
	base_files(); g_fs[4].uid = 501; fs_add(DIR_ "/enable-vt-prores", 0, REG); check3("libxevtcompute owned by a user", 0, 0, 0);
	base_files(); g_fs[4].mode = S_IFLNK | 0755; fs_add(DIR_ "/enable-vt-prores", 0, REG); check3("libxevtcompute is a symlink", 0, 0, 0);
	base_files(); g_fs[4].path = "/nonexistent"; fs_add(DIR_ "/enable-vt-mp4v", 0, REG); check3("libxevtcompute absent", 0, 0, 0);
	base_files(); g_fs[0].mode = S_IFDIR | 0775; fs_add(DIR_ "/enable-vt-prores", 0, REG); check3("xemtl directory group-writable", 0, 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); fs_add(DIR_ "/enable-vt-mp4v", 0, REG); setenv("XECOMPUTE_OFF", "1", 1); check3("prores + mp4v + XECOMPUTE_OFF", 0, 0, 0); unsetenv("XECOMPUTE_OFF");
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); setenv("XEPRORES_OFF", "1", 1); check3("prores + XEPRORES_OFF", 0, 0, 0);
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); fs_add(DIR_ "/enable-vt-mp4v", 0, REG); check3("prores + mp4v + XEPRORES_OFF (mp4v still on)", 0, 0, 1); unsetenv("XEPRORES_OFF");
	base_files(); fs_add(DIR_ "/enable-vt-mp4v", 0, REG); setenv("XEMP4V_OFF", "1", 1); check3("mp4v + XEMP4V_OFF", 0, 0, 0); unsetenv("XEMP4V_OFF");
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); setenv("XEJPEG_OFF", "1", 1); check3("prores + XEJPEG_OFF (independent)", 0, 0, 1); unsetenv("XEJPEG_OFF");
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); fs_add(DIR_ "/enable-venc", 0, REG); check3("prores + jpeg + venc", 1, 1, 1);
	base_files(); fs_add(DIR_ "/enable-vt-jpeg", 0, REG); setenv("XECOMPUTE_OFF", "1", 1); check3("jpeg + XECOMPUTE_OFF (jpeg unaffected)", 1, 0, 0); unsetenv("XECOMPUTE_OFF");
	g_prog = "WindowServer";
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); fs_add(DIR_ "/enable-vt-mp4v", 0, REG); check3("WindowServer, prores + mp4v", 0, 0, 0);
	g_prog = "VTDecoderXPCService";
	base_files(); fs_add(DIR_ "/enable-vt-prores", 0, REG); fs_add(DIR_ "/enable-vt-mp4v", 0, REG); check3("VTDecoderXPCService, prores + mp4v (registry takeover)", 0, 0, 1);
	g_prog = "VTDecoderXPCServiceZonto";
	base_files(); fs_add(DIR_ "/enable-vt-mp4v", 0, REG); fs_add(DIR_ "/enable-venc", 0, REG); check3("VTDecoderXPCServiceZonto, mp4v + venc", 0, 0, 1);
	printf("%d/%d passed\n", total - fails, total);
	return fails != 0;
}
