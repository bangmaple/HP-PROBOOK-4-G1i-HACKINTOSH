// SPDX-License-Identifier: MIT
// venc_autoreg.c: registers the IntelXe VideoToolbox ENCODERS (libintelxevenc.dylib) in the processes where XeMTLDriver
// (patch 0033) loads this decoder library: Intel Metal processes that have VideoToolbox loaded, once XeGfxGt reports
// the media GT up (gts >= 2, not wedged). VTDecoderXPCService (and its Zonto twin) and WindowServer are skipped.
// Integrated build 2026-12-15: only change vs video-encode-20261215 is the VTDecoderXPCServiceZonto skip.
//
// Gates, all of which must pass (else nothing happens and the process behaves exactly as before):
//   1. /Library/GPUBundles/xemtl/enable-venc exists (the installer's on/off switch), and it, libintelxevenc.dylib and
//      libvulkan_intel_venc.dylib are root-owned regular files not writable by group/other, in a root-owned directory;
//   2. INTELXE_NO_VENC is not set in the environment;
//   3. VideoToolbox's VTRegisterVideoEncoderWithInfo is already loaded in the process;
//   4. IntelXeVEnc_Register's own runtime probe: the encode ANV loads and its device offers the codec's
//      VK_KHR_video_encode_* extension, an encode queue family with that operation and video capabilities for the profile.
//      Only codecs that pass are registered.
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <os/log.h>
#include <dispatch/dispatch.h>

#define XEMTL_DIR "/Library/GPUBundles/xemtl"
static const char *const kFlag = XEMTL_DIR "/enable-venc";
static const char *const kEnc = XEMTL_DIR "/libintelxevenc.dylib";
static const char *const kAnv = XEMTL_DIR "/libvulkan_intel_venc.dylib";

static int root_only(const char *path, int want_reg) {
	struct stat st;
	if (lstat(path, &st) != 0) return 0;
	if (st.st_uid != 0 || (st.st_mode & (S_IWGRP | S_IWOTH))) return 0;
	if (want_reg ? !S_ISREG(st.st_mode) : !S_ISDIR(st.st_mode)) return 0;
	return 1;
}

__attribute__((constructor)) static void xe_venc_autoreg(void) {
	const char *me = getprogname();
	if (!me || !strcmp(me, "WindowServer") || !strcmp(me, "VTDecoderXPCService") || !strcmp(me, "VTDecoderXPCServiceZonto")) return;
	if (getenv("INTELXE_NO_VENC")) return;
	os_log_t lg = os_log_create("io.github.yusufklncc.intelxe.venc", "autoreg");
	if (access(kFlag, F_OK) != 0) return;   // switched off (or not installed): stay silent
	if (!root_only(XEMTL_DIR, 0) || !root_only(kFlag, 1) || !root_only(kEnc, 1) || !root_only(kAnv, 1)) {
		os_log_error(lg, "venc-autoreg: %{public}s: encoder files absent or not root-only - not registering", me);
		return;
	}
	if (!dlsym(RTLD_DEFAULT, "VTRegisterVideoEncoderWithInfo")) {
		os_log(lg, "venc-autoreg: VideoToolbox not loaded in %{public}s - not registering", me);
		return;
	}
	/*
	 * Never from the constructor itself: it runs inside dlopen() with dyld's loader lock held, on the thread where
	 * XeMTLDriver's registration block loads this library, possibly in the middle of a VideoToolbox pthread_once
	 * (VTCopyMetalDeviceArray -> Metal -> XeMTLDevice). Loading the encode ANV and calling VideoToolbox there can
	 * deadlock the process (the same loader-lock deadlock xe_vtoop_hook-deadlockfix.patch removes from the decoder
	 * hook, VTDecoderXPCService 12-15). Consequence: a VTCompressionSession created in the same instant as the
	 * process's first Metal device may not see the encoders yet; every later session does.
	 */
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
		void *h = dlopen(kEnc, RTLD_NOW | RTLD_LOCAL);
		int (*reg)(void) = h ? (int (*)(void))dlsym(h, "IntelXeVEnc_Register") : NULL;
		if (!reg) {
			os_log_error(lg, "venc-autoreg: %{public}s: %{public}s", me, h ? "no IntelXeVEnc_Register" : dlerror());
			return;
		}
		int n = reg();
		os_log(lg, "venc-autoreg: %d IntelXe encoder(s) registered in %{public}s", n, me);
	});
}
