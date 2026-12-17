// SPDX-License-Identifier: MIT
// vtjpegtest: in-process VideoToolbox test of libxejpegdec.dylib (no install).
//   vtjpegtest hook               registry takeover in this process only (no device, no session)        [safe offline]
//   vtjpegtest gate|gate2 <jpg>.. gating, never opens /dev/dri (XEJPEG_TEST_NODEV)        [needs a working VTDecoderXPCService]
//   vtjpegtest m2ref <m2v> ...    Apple's software MPEG-2 decode vs m2enc's expected pictures [needs a working VTDecoderXPCService]
//   vtjpegtest m2hw <m2v> ...     our MPEG-2 decoder (forced registration, RequireHW)               [GPU: staged]
//   vtjpegtest ref <a.jpg> ...    Apple software reference dumps (<file>.sw.nv12)       [needs a working VTDecoderXPCService]
//   vtjpegtest hw    <a.jpg> ...  registers for real (force), decodes each file with RequireHardwareAcceleratedVideoDecoder
//                                 and compares with Apple's software decode; prints hw/sw frame counters. [GPU: staged]
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <math.h>
#include <mach/mach_time.h>

extern int XeJpeg_Register(int force);
extern void XeJpeg_Stats(uint64_t *hw, uint64_t *sw, int *fails);

static CVPixelBufferRef g_out; static int g_n; static OSStatus g_err;
static void cb(void *a, void *b, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime p, CMTime d)
{ if (!st && ib) { if (g_out) CVPixelBufferRelease(g_out); g_out = CVPixelBufferRetain(ib); g_n++; } else g_err = st; }

// decodes `jd` `iters` times; returns the last output (retained) or NULL; *hw = UsingHardwareAcceleratedVideoDecoder
static CVPixelBufferRef run(NSData *jd, int w, int h, int requireHW, int iters, int *hw, OSStatus *create, double *ms)
{
	CMVideoFormatDescriptionRef fd = NULL; CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_JPEG, w, h, NULL, &fd);
	NSDictionary *spec = requireHW ? @{ (id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES } : @{};
	NSDictionary *pba = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) };
	VTDecompressionOutputCallbackRecord r = { cb, NULL }; VTDecompressionSessionRef ds = NULL;
	g_out = NULL; g_n = 0; g_err = 0; *hw = 0;
	*create = VTDecompressionSessionCreate(NULL, fd, (__bridge CFDictionaryRef)spec, (__bridge CFDictionaryRef)pba, &r, &ds);
	CFRelease(fd);
	if (*create) return NULL;
	CFBooleanRef u = NULL; VTSessionCopyProperty(ds, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &u);
	*hw = u == kCFBooleanTrue; if (u) CFRelease(u);
	CMBlockBufferRef bb = NULL; CMBlockBufferCreateWithMemoryBlock(NULL, (void *)jd.bytes, jd.length, kCFAllocatorNull, NULL, 0, jd.length, 0, &bb);
	CMSampleBufferRef sb = NULL; size_t sz = jd.length; CMVideoFormatDescriptionRef fd2 = NULL;
	CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_JPEG, w, h, NULL, &fd2);
	CMSampleBufferCreateReady(NULL, bb, fd2, 1, 0, NULL, 1, &sz, &sb);
	uint64_t t0 = mach_absolute_time();
	for (int i = 0; i < iters; i++) VTDecompressionSessionDecodeFrame(ds, sb, 0, NULL, NULL);
	VTDecompressionSessionWaitForAsynchronousFrames(ds);
	mach_timebase_info_data_t tb; mach_timebase_info(&tb);
	*ms = (double)(mach_absolute_time() - t0) * tb.numer / tb.denom / 1e6 / iters;
	VTDecompressionSessionInvalidate(ds); CFRelease(ds); CFRelease(sb); CFRelease(bb); CFRelease(fd2);
	return g_n ? g_out : NULL;
}

static int dims(NSData *jd, int *w, int *h)
{
	const uint8_t *j = jd.bytes; size_t n = jd.length;
	for (size_t i = 2; i + 9 < n;) {
		if (j[i] != 0xFF) return -1;
		uint8_t m = j[i + 1]; size_t L = (j[i + 2] << 8) | j[i + 3];
		if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) { *h = (j[i + 5] << 8) | j[i + 6]; *w = (j[i + 7] << 8) | j[i + 8]; return 0; }
		i += 2 + L;
	}
	return -1;
}

// ---- MPEG-2 (m2enc streams: <f>.idx sample table, <f>.expect.nv12 exact pictures in decode order) ----
extern int XeMpeg2_Register(int force);
static CVPixelBufferRef m2_out[16]; static int m2_n;
static void m2cb(void *a, void *b, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime p, CMTime d)
{ if (!st && ib && m2_n < 16) m2_out[m2_n++] = CVPixelBufferRetain(ib); else if (st) printf("    frame error %d\n", (int)st); }
static int g_m2_dw;   // m2handover: session size differs from the stream -> our decoder hands the session to Apple's
static int m2run(const char *path, int requireHW)
{
	NSData *all = [NSData dataWithContentsOfFile:@(path)];
	NSData *ex = [NSData dataWithContentsOfFile:[@(path) stringByAppendingString:@".expect.nv12"]];
	NSString *idx = [NSString stringWithContentsOfFile:[@(path) stringByAppendingString:@".idx"] encoding:NSUTF8StringEncoding error:nil];
	const uint8_t *d = all.bytes; int W = (d[4] << 4) | (d[5] >> 4), H = ((d[5] & 15) << 8) | d[6], fails = 0;
	CMVideoFormatDescriptionRef fd = NULL; CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_MPEG2Video, W + g_m2_dw, H, NULL, &fd);
	NSDictionary *spec = requireHW ? @{ (id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES } : @{};
	NSDictionary *pba = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) };
	VTDecompressionOutputCallbackRecord r = { m2cb, NULL }; VTDecompressionSessionRef ds = NULL;
	OSStatus c = VTDecompressionSessionCreate(NULL, fd, (__bridge CFDictionaryRef)spec, (__bridge CFDictionaryRef)pba, &r, &ds);
	printf("%s %dx%d: session create %d", path, W, H, (int)c);
	if (c) { printf("\n"); CFRelease(fd); return 1; }
	CFBooleanRef u = NULL; VTSessionCopyProperty(ds, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &u);
	printf(", HW flag %d\n", u == kCFBooleanTrue); if (u) CFRelease(u);
	m2_n = 0; int ns = 0;
	for (NSString *line in [idx componentsSeparatedByString:@"\n"]) {
		NSArray *f = [line componentsSeparatedByString:@" "]; if (f.count < 2) continue;
		size_t off = (size_t)[f[0] longLongValue], len = (size_t)[f[1] longLongValue];
		CMBlockBufferRef bb = NULL; CMBlockBufferCreateWithMemoryBlock(NULL, (void *)(d + off), len, kCFAllocatorNull, NULL, 0, len, 0, &bb);
		CMSampleBufferRef sb = NULL; CMSampleTimingInfo ti = { CMTimeMake(1, 25), CMTimeMake(ns, 25), CMTimeMake(ns, 25) };
		CMSampleBufferCreateReady(NULL, bb, fd, 1, 1, &ti, 1, &len, &sb);
		VTDecompressionSessionDecodeFrame(ds, sb, 0, NULL, NULL);
		CFRelease(sb); CFRelease(bb); ns++;
	}
	VTDecompressionSessionWaitForAsynchronousFrames(ds);
	VTDecompressionSessionInvalidate(ds); CFRelease(ds); CFRelease(fd);
	printf("  %d samples, %d frames out\n", ns, m2_n);
	for (int i = 0; i < m2_n; i++) {
		CVPixelBufferRef o = m2_out[i]; CVPixelBufferLockBaseAddress(o, 1);
		const uint8_t *e = (const uint8_t *)ex.bytes + (size_t)i * W * H * 3 / 2;
		int maxd = 0;
		for (int pl = 0; pl < 2; pl++) {
			const uint8_t *g = CVPixelBufferGetBaseAddressOfPlane(o, pl); size_t gp = CVPixelBufferGetBytesPerRowOfPlane(o, pl);
			const uint8_t *ee = pl ? e + W * H : e;
			if ((int)CVPixelBufferGetWidthOfPlane(o, pl) * (pl ? 2 : 1) < W) { maxd = 255; continue; }
			for (int y = 0; y < (pl ? H / 2 : H); y++) for (int x = 0; x < W; x++) { int dd = abs(g[y * gp + x] - ee[y * W + x]); if (dd > maxd) maxd = dd; }
		}
		uint64_t hsh = 1469598103934665603ull;   // FNV-1a over both planes' visible bytes (compare runs of different decoders)
		for (size_t pl = 0; pl < CVPixelBufferGetPlaneCount(o); pl++) {
			const uint8_t *g = CVPixelBufferGetBaseAddressOfPlane(o, pl); size_t gp = CVPixelBufferGetBytesPerRowOfPlane(o, pl);
			size_t rw = CVPixelBufferGetWidthOfPlane(o, pl) * (pl ? 2 : 1), rh = CVPixelBufferGetHeightOfPlane(o, pl);
			for (size_t y = 0; y < rh; y++) for (size_t x = 0; x < rw; x++) { hsh ^= g[y * gp + x]; hsh *= 1099511628211ull; }
		}
		printf("  frame %d hash %016llx\n", i, (unsigned long long)hsh);
		CVPixelBufferUnlockBaseAddress(o, 1);
		OSType pf = CVPixelBufferGetPixelFormatType(o);
		printf("  frame %d: %.4s %zux%zu planes %zu, max diff %d -> %s\n", i, (char *)&(uint32_t){ CFSwapInt32HostToBig(pf) }, CVPixelBufferGetWidth(o), CVPixelBufferGetHeight(o), CVPixelBufferGetPlaneCount(o), maxd, maxd <= 1 ? "MATCH" : "MISMATCH");
		CVPixelBufferRelease(o);
		fails += maxd > 1;
	}
	fails += m2_n != ns;
	return fails;
}

extern int XeMedia_HookSelfTest(int force);
extern void *xema_apple_factory(const char *impl_id);
extern OSStatus XeJpegDec_CreateInstance(FourCharCode, CFAllocatorRef, void **);

int main(int argc, char **argv) { @autoreleasepool {
	if (argc < 2) { fprintf(stderr, "usage: vtjpegtest hook | gate a.jpg ... | ref a.jpg ... | hw a.jpg ...\n"); return 1; }
	int fails = 0;
	if (!strcmp(argv[1], "m2handover")) {
		// our decoder registered (force) on a stream the MFX path refuses (m2enc mpeg1: MPEG-1 syntax): it must hand the
		// session to Apple's MPEG-2 decoder object (xema_apple_factory) and the frames must still be exact.
		if (XeMpeg2_Register(1) != 1) { printf("m2handover: not registered\n"); return 2; }
		for (int i = 2; i < argc; i++) fails += m2run(argv[i], 0);
		printf("%s\n", fails ? "MPEG-2 HANDOVER TEST FAILED" : "MPEG-2 HANDOVER TEST PASSED");
		return fails != 0;
	}
	if (getenv("VTJ_DW")) g_m2_dw = atoi(getenv("VTJ_DW"));   // m2ref with a mismatched session size: Apple-only baseline for m2handover
	if (!strcmp(argv[1], "m2ref") || !strcmp(argv[1], "m2hw")) {
		// m2ref: Apple's software MPEG-2 decoder on the m2enc streams (validates the streams and their expected pictures;
		//        no GPU work by us). m2hw: our decoder registered (force) and required as the hardware decoder. [GPU: staged]
		int hw = !strcmp(argv[1], "m2hw");
		if (hw && XeMpeg2_Register(1) != 1) { printf("m2hw: not registered\n"); return 2; }
		for (int i = 2; i < argc; i++) fails += m2run(argv[i], hw);
		printf("%s\n", fails ? "MPEG-2 VT TEST FAILED" : "MPEG-2 VT TEST PASSED");
		return fails != 0;
	}
	if (!strcmp(argv[1], "hook")) {
		// offline-safe: no device, no session. Points THIS process's registry items at our wrappers and checks the writes
		// stick (jpeg.ajpeg + mpeg2), and that Apple's original MPEG-2 factory is still reachable for hand-over.
		setenv("XEJPEG_TEST_NODEV", "1", 1);
		void *before = xema_apple_factory("com.apple.videotoolbox.videodecoder.mpeg2");
		int n = XeMedia_HookSelfTest(1);
		void *after = xema_apple_factory("com.apple.videotoolbox.videodecoder.mpeg2");
		printf("hook: %d registry items now ours (want >= 2: jpeg.ajpeg + mpeg2[, mpeg2 for mp1v])\n", n);
		printf("hook: Apple mpeg2 factory before %p, after (saved original) %p (want equal, non-NULL)\n", before, after);
		void *dec = NULL;
		OSStatus r = XeJpegDec_CreateInstance('jpeg', NULL, &dec);
		printf("hook: our JPEG factory with the device unusable -> %d (want %d: refused, VideoToolbox falls back)\n", (int)r, (int)kVTCouldNotFindVideoDecoderErr);
		fails += n < 2 || !before || before != after || r != kVTCouldNotFindVideoDecoderErr;
		printf("%s\n", fails ? "HOOK TEST FAILED" : "HOOK TEST PASSED");
		return fails != 0;
	}
	if (!strcmp(argv[1], "gate")) {
		// needs a working VTDecoderXPCService (fixed libintelxeav1dec), never opens /dev/dri (XEJPEG_TEST_NODEV):
		// without the flag nothing registers; registered by force, the factory refuses and Apple's decoder answers.
		setenv("XEJPEG_TEST_NODEV", "1", 1);
		int reg0 = XeJpeg_Register(0);
		printf("gate: XeJpeg_Register(0) without flag file = %d (want 0 unless %s exists)\n", reg0, "/Library/GPUBundles/xemtl/enable-vt-jpeg");
		fails += reg0 != 0 && access("/Library/GPUBundles/xemtl/enable-vt-jpeg", F_OK) != 0;
		for (int i = 2; i < argc; i++) {   // software baseline
			NSData *jd = [NSData dataWithContentsOfFile:@(argv[i])]; int w, h, hw; OSStatus c; double ms;
			dims(jd, &w, &h);
			CVPixelBufferRef o = run(jd, w, h, 0, 1, &hw, &c, &ms);
			printf("  baseline %-36s create %d, %s, HW flag %d\n", argv[i], (int)c, o ? "frame OK" : "NO FRAME", hw);
			if (o) CVPixelBufferRelease(o); else fails++;
		}
		printf("gate: (forced registration needs a fresh process: run `vtjpegtest gate2 files...`)\n");
		printf("%s\n", fails ? "GATE TEST FAILED" : "GATE TEST PASSED");
		return fails != 0;
	}
	if (!strcmp(argv[1], "gate2")) {
		setenv("XEJPEG_TEST_NODEV", "1", 1);
		int reg = XeJpeg_Register(1);
		printf("gate2: forced registration = %d (want 2)\n", reg); fails += reg != 2;
		for (int i = 2; i < argc; i++) {
			NSData *jd = [NSData dataWithContentsOfFile:@(argv[i])]; int w, h, hw; OSStatus c; double ms;
			dims(jd, &w, &h);
			CVPixelBufferRef o = run(jd, w, h, 0, 1, &hw, &c, &ms);
			printf("  %-40s any decoder: create %d, %s, HW flag %d (want frame, HW 0: Apple's)\n", argv[i], (int)c, o ? "frame OK" : "NO FRAME", hw);
			fails += !o || hw;
			if (o) CVPixelBufferRelease(o);
		}
		uint64_t h_, s_; int f_; XeJpeg_Stats(&h_, &s_, &f_);
		printf("gate2: our decoder hw frames %llu sw frames %llu (want 0/0)\n", h_, s_); fails += h_ || s_;
		printf("%s\n", fails ? "GATE2 TEST FAILED" : "GATE2 TEST PASSED");
		return fails != 0;
	}
	if (!strcmp(argv[1], "ref")) {   // Apple software reference: nothing registered in this process
		for (int i = 2; i < argc; i++) {
			NSData *jd = [NSData dataWithContentsOfFile:@(argv[i])]; int w, h, hw; OSStatus c; double ms;
			dims(jd, &w, &h);
			CVPixelBufferRef o = run(jd, w, h, 0, 30, &hw, &c, &ms);
			printf("  %-40s software: create %d, HW flag %d, %s, %.2f ms/frame (wall)\n", argv[i], (int)c, hw, o ? "frame OK" : "NO FRAME", ms);
			if (!o) { fails++; continue; }
			char path[1024]; snprintf(path, sizeof path, "%s.sw.nv12", argv[i]);
			FILE *f = fopen(path, "wb"); CVPixelBufferLockBaseAddress(o, 1);
			for (int y = 0; y < h; y++) fwrite((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(o, 0) + y * CVPixelBufferGetBytesPerRowOfPlane(o, 0), 1, w, f);
			for (int y = 0; y < h / 2; y++) fwrite((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(o, 1) + y * CVPixelBufferGetBytesPerRowOfPlane(o, 1), 1, w & ~1, f);
			CVPixelBufferUnlockBaseAddress(o, 1); fclose(f); CVPixelBufferRelease(o);
		}
		return fails != 0;
	}
	// hw mode (needs the live GPU; staged)
	int reg = XeJpeg_Register(1);
	printf("hw: XeJpeg_Register(force) = %d\n", reg);
	if (reg != 2) { printf("HW TEST: not registered (device/self-test failed; see log stream --predicate 'subsystem == \"io.hackintosh.xejpeg\"')\n"); return 2; }
	for (int i = 2; i < argc; i++) {
		NSData *jd = [NSData dataWithContentsOfFile:@(argv[i])]; int w, h, hw; OSStatus c; double ms;
		dims(jd, &w, &h);
		CVPixelBufferRef o = run(jd, w, h, 1, 30, &hw, &c, &ms);
		printf("  %-40s HW-required: create %d, HW flag %d, %s, %.2f ms/frame\n", argv[i], (int)c, hw, o ? "frame OK" : "NO FRAME", ms);
		if (o) {
			// dump for comparison by the parent script (vtjpegtest-hw.sh compares with a run of `ref`)
			char path[1024]; snprintf(path, sizeof path, "%s.hw.nv12", argv[i]);
			FILE *f = fopen(path, "wb"); CVPixelBufferLockBaseAddress(o, 1);
			for (int y = 0; y < h; y++) fwrite((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(o, 0) + y * CVPixelBufferGetBytesPerRowOfPlane(o, 0), 1, w, f);
			for (int y = 0; y < h / 2; y++) fwrite((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(o, 1) + y * CVPixelBufferGetBytesPerRowOfPlane(o, 1), 1, w & ~1, f);
			CVPixelBufferUnlockBaseAddress(o, 1); fclose(f); CVPixelBufferRelease(o);
		} else fails++;
	}
	uint64_t h_, s_; int f_; XeJpeg_Stats(&h_, &s_, &f_);
	printf("hw: frames on MFX %llu, software fallback %llu, hardware failures %d\n", h_, s_, f_);
	printf("%s\n", fails || f_ ? "HW TEST FAILED" : "HW TEST PASSED (compare pixels with vtjpegtest ref)");
	return fails != 0;
}}
