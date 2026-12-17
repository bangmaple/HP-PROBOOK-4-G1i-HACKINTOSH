// SPDX-License-Identifier: MIT
// xejtest: phase 2 harness. Decodes a JPEG on the MFX JPEG unit (xej_jpeg.c) and compares the NV12 result with
// Apple's software decode of the same file (VideoToolbox 'jpeg' -> 420f, full range like JPEG).
//   xejtest <file.jpg> [iterations] [out.nv12]
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <math.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include "../src/xej_jpeg.h"

static CVPixelBufferRef g_ref;
static void cb(void *a, void *b, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime p, CMTime d) { if (!st && ib) g_ref = CVPixelBufferRetain(ib); }
static double ms(uint64_t t) { mach_timebase_info_data_t tb; mach_timebase_info(&tb); return (double)t * tb.numer / tb.denom / 1e6; }
static double cpu(void) { struct rusage r; getrusage(RUSAGE_SELF, &r); return r.ru_utime.tv_sec + r.ru_utime.tv_usec / 1e6 + r.ru_stime.tv_sec + r.ru_stime.tv_usec / 1e6; }

static CVPixelBufferRef sw_decode(NSData *jd, int w, int h)
{
	CMVideoFormatDescriptionRef fd = NULL; CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_JPEG, w, h, NULL, &fd);
	NSDictionary *pba = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) };
	VTDecompressionOutputCallbackRecord r = { cb, NULL }; VTDecompressionSessionRef ds = NULL;
	if (VTDecompressionSessionCreate(NULL, fd, NULL, (__bridge CFDictionaryRef)pba, &r, &ds)) return NULL;
	CMBlockBufferRef bb = NULL; CMBlockBufferCreateWithMemoryBlock(NULL, (void *)jd.bytes, jd.length, kCFAllocatorNull, NULL, 0, jd.length, 0, &bb);
	CMSampleBufferRef sb = NULL; size_t sz = jd.length; CMSampleBufferCreateReady(NULL, bb, fd, 1, 0, NULL, 1, &sz, &sb);
	VTDecompressionSessionDecodeFrame(ds, sb, 0, NULL, NULL); VTDecompressionSessionWaitForAsynchronousFrames(ds);
	VTDecompressionSessionInvalidate(ds); CFRelease(ds); CFRelease(sb); CFRelease(bb); CFRelease(fd);
	return g_ref;
}

static double psnr(const uint8_t *a, size_t ap, const uint8_t *b, size_t bp, int w, int h, int *maxd)
{
	double se = 0; *maxd = 0;
	for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) { int dd = (int)a[y * ap + x] - (int)b[y * bp + x]; se += dd * dd; if (abs(dd) > *maxd) *maxd = abs(dd); }
	double mse = se / ((double)w * h);
	return mse == 0 ? 99.0 : 10 * log10(255.0 * 255.0 / mse);
}

int main(int argc, char **argv) { @autoreleasepool {
	if (argc < 2) { fprintf(stderr, "usage: xejtest file.jpg [iters] [out.nv12]\n"); return 1; }
	NSData *jd = [NSData dataWithContentsOfFile:@(argv[1])];
	int iters = argc > 2 ? atoi(argv[2]) : 1;
	if (!jd) { printf("cannot read %s\n", argv[1]); return 1; }
	XejPic p; char why[200];
	if (xej_parse(jd.bytes, jd.length, &p, why, sizeof why)) { printf("parse: NOT COVERED (%s) -> software fallback\n", why); return 3; }
	printf("jpeg %dx%d %s restart=%d mcus=%d data %u@%u%s, out %dx%d\n", p.width, p.height, p.chroma == XEJ_420 ? "4:2:0" : "4:2:2H",
	       p.restart, p.mcus, p.data_len, p.data_off, p.default_huff ? " (default Huffman)" : "", p.out_w, p.out_h);
	XejDev d; if (xej_open(&d)) { printf("open: %s\n", d.why); return 1; }
	XejCtx c; memset(&c, 0, sizeof c);
	double c0 = cpu(); uint64_t t0 = mach_absolute_time(), best = ~0ull;
	int ok = 0;
	for (int i = 0; i < iters; i++) {
		uint64_t a = mach_absolute_time();
		int r = xej_decode(&d, &c, &p, jd.bytes, jd.length, 1000000000ll, why, sizeof why);
		uint64_t e = mach_absolute_time() - a; if (e < best) best = e;
		if (r) { printf("decode %d: FAIL %s\n", i, why); break; }
		ok++;
	}
	if (!ok) { xej_ctx_free(&d, &c); xej_close(&d); return 2; }
	printf("HW decode: %d/%d ok, best %.3f ms, avg %.3f ms wall, %.3f ms CPU/frame (submit+wait, incl. bitstream copy)\n", ok, iters, ms(best),
	       ms(mach_absolute_time() - t0) / ok, (cpu() - c0) * 1000 / ok);
	// copy out of the WC mapping once, then detile (Tile4 -> linear NV12)
	size_t tot = (size_t)c.size;
	uint8_t *raw = malloc(tot); uint64_t a = mach_absolute_time(); memcpy(raw, c.out.map, tot);
	double rb = ms(mach_absolute_time() - a);
	size_t lp = (size_t)p.width; uint8_t *hy = malloc(lp * p.height), *huv = malloc(lp * ((p.height + 1) / 2) + 2);
	a = mach_absolute_time(); xej_detile_nv12(&c, raw, hy, lp, huv, lp, p.width, p.height);
	printf("readback %zu B from WC: %.3f ms, CPU detile: %.3f ms\n", tot, rb, ms(mach_absolute_time() - a));
	if (argc > 3) { FILE *f = fopen(argv[3], "wb"); fwrite(hy, 1, lp * p.height, f); fwrite(huv, 1, lp * (p.height / 2), f); fclose(f); }
	CVPixelBufferRef ref = sw_decode(jd, p.width, p.height);
	if (!ref) { printf("software reference failed\n"); return 1; }
	CVPixelBufferLockBaseAddress(ref, kCVPixelBufferLock_ReadOnly);
	int my, mc; double py = psnr(hy, lp, CVPixelBufferGetBaseAddressOfPlane(ref, 0), CVPixelBufferGetBytesPerRowOfPlane(ref, 0), p.width, p.height, &my);
	double pc = psnr(huv, lp, CVPixelBufferGetBaseAddressOfPlane(ref, 1), CVPixelBufferGetBytesPerRowOfPlane(ref, 1), p.width & ~1, p.height / 2, &mc);
	CVPixelBufferUnlockBaseAddress(ref, kCVPixelBufferLock_ReadOnly);
	printf("vs Apple software decode (VT 420f): Y PSNR %.2f dB (max diff %d), CbCr PSNR %.2f dB (max diff %d)\n", py, my, pc, mc);
	const char *srcp = getenv("XEJ_SRC");          // jenc's pre-compression luma, for synthetic vectors
	if (srcp) { NSData *sd = [NSData dataWithContentsOfFile:@(srcp)]; int ms_; if (sd.length >= lp * p.height) printf("vs encoder source luma: Y PSNR %.2f dB (max diff %d)\n", psnr(hy, lp, sd.bytes, lp, p.width, p.height, &ms_), ms_); }
	int pass = py > 38 && pc > 35;
	printf("%s\n", pass ? "HW JPEG DECODE MATCHES" : "HW JPEG DECODE MISMATCH");
	xej_ctx_free(&d, &c); xej_close(&d);
	return pass ? 0 : 4;
}}
