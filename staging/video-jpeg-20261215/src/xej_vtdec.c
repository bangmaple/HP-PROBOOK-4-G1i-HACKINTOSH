// SPDX-License-Identifier: MIT
// xej_vtdec.c: a VideoToolbox decoder for 'jpeg' (Photo/Motion JPEG) and 'dmb1' (OpenDML / UVC MJPEG without DHT)
// on the Arc 140T media GT's MFX JPEG unit (xej_jpeg.c). Output: 420f (JPEG is full-range BT.601 YCbCr); VideoToolbox
// converts for clients that asked for something else.
//
// Never worse than Apple's software decoder:
//  - in-process registration (XeJpeg_Register) happens only if enabled (root-owned flag file, or XEJPEG_FORCE=1 for
//    tests); the out-of-process route (xe_media_attach.c) has its own flag and checks.
//  - the factory (XeJpegDec_CreateInstance) opens the device and runs a built-in self-test frame once per process; if
//    either fails it refuses, and VideoToolbox falls back to the next decoder (Apple's), the path proven for refused
//    factories (video-system/PROVENANCE.txt).
//  - a frame the hardware path does not cover (progressive, 4:4:4, odd tables...) or that fails on the GPU is decoded
//    by ImageIO (AppleJPEG, software, never routed through VideoToolbox: no recursion) and converted to 420f.
//  - after XEJ_MAX_FAILS hardware failures in a process the hardware path is switched off for that process.
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <os/log.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "xej_jpeg.h"
#include "xej_vtdec.h"

#define XEJ_MAX_FAILS 8

static os_log_t lg(void) { static os_log_t l; static dispatch_once_t o; dispatch_once(&o, ^{ l = os_log_create("io.hackintosh.xejpeg", "decoder"); }); return l; }

// ---- the process-wide device ------------------------------------------------------------------------------------
static struct {
	pthread_mutex_t lock;
	int state;            // 0 untried, 1 usable, -1 unusable
	XejDev dev;
	XejCtx ctx;           // one set of buffers; the MFX JPEG decode of a 1080p frame takes ~1-2 ms, so frames are serialised
	atomic_int fails;
	uint64_t hw_frames, sw_frames;
} G = { .lock = PTHREAD_MUTEX_INITIALIZER };

// 32x16 4:2:2 baseline JPEG without DHT (flat Y=100, Cb=60, Cr=200; made by probes/jenc with JENC_PAT=5, q95), the
// self-test frame. Its decoded Y must be 100 everywhere and CbCr 60/200 (tolerance 1).
#include "xej_selftest_jpg.h"

static int selftest_locked(void)
{
	XejPic p; char why[160];
	if (xej_parse(kSelfTestJpg, sizeof kSelfTestJpg, &p, why, sizeof why)) { os_log_error(lg(), "xejpeg: self-test parse: %{public}s", why); return -1; }
	if (xej_decode(&G.dev, &G.ctx, &p, kSelfTestJpg, sizeof kSelfTestJpg, 500000000ll, why, sizeof why)) {
		os_log_error(lg(), "xejpeg: self-test decode: %{public}s", why); return -1;
	}
	uint8_t y[32 * 16], uv[32 * 8];
	xej_detile_nv12(&G.ctx, G.ctx.out.map, y, 32, uv, 32, 32, 16);
	for (int i = 0; i < 32 * 16; i++) if (abs(y[i] - 100) > 1) { os_log_error(lg(), "xejpeg: self-test Y[%d]=%d", i, y[i]); return -1; }
	for (int i = 0; i < 32 * 8; i += 2) if (abs(uv[i] - 60) > 1 || abs(uv[i + 1] - 200) > 1) { os_log_error(lg(), "xejpeg: self-test UV[%d]=%d,%d", i, uv[i], uv[i + 1]); return -1; }
	return 0;
}

// 1 usable, 0 not. Opens the DRM node, the VIDEO engine context, and runs the self-test once per process.
static int device_usable(void)
{
	pthread_mutex_lock(&G.lock);
	if (G.state == 0) {
		G.state = -1;
		if (getenv("XEJPEG_OFF") || getenv("XEJPEG_TEST_NODEV")) os_log(lg(), "xejpeg: off (XEJPEG_OFF / XEJPEG_TEST_NODEV)");
		else if (xej_open(&G.dev)) os_log(lg(), "xejpeg: no device: %{public}s", G.dev.why);
		else if (selftest_locked()) { xej_ctx_free(&G.dev, &G.ctx); xej_close(&G.dev); }
		else { G.state = 1; os_log(lg(), "xejpeg: MFX JPEG decode ready (VIDEO engine %u of %d)", G.dev.vcs_instance, G.dev.vcs_count); }
	}
	int r = G.state == 1 && atomic_load(&G.fails) < XEJ_MAX_FAILS;
	pthread_mutex_unlock(&G.lock);
	return r;
}

// shared with the MPEG-2 decoder (xem2_vtdec.c): one DRM context per process, submissions serialised
int xejv_device_acquire(XejDev **d)
{
	if (!device_usable()) return -1;
	pthread_mutex_lock(&G.lock);
	*d = &G.dev;
	return 0;
}
void xejv_device_release(int failed)
{
	pthread_mutex_unlock(&G.lock);
	if (failed) atomic_fetch_add(&G.fails, 1);
}
int xejv_device_usable(void) { return device_usable(); }

// ---- the decoder object -----------------------------------------------------------------------------------------
typedef struct {
	FourCharCode codec;
	VTVideoDecoderSession session;
	CMVideoFormatDescriptionRef fd;
	int32_t w, h;
	pthread_mutex_t lock;
} Dec;
static Dec *dec(VTVideoDecoderRef d) { return (Dec *)CMBaseObjectGetDerivedStorage(VTVideoDecoderGetCMBaseObject(d)); }

static OSStatus set_output(Dec *s)
{
	const int32_t pf = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, a64 = 64;
	CFNumberRef w = CFNumberCreate(NULL, kCFNumberSInt32Type, &s->w), h = CFNumberCreate(NULL, kCFNumberSInt32Type, &s->h),
	            f = CFNumberCreate(NULL, kCFNumberSInt32Type, &pf), al = CFNumberCreate(NULL, kCFNumberSInt32Type, &a64);
	CFDictionaryRef io = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *k[] = { kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey,
	                    kCVPixelBufferPlaneAlignmentKey, kCVPixelBufferBytesPerRowAlignmentKey, kCVPixelBufferMetalCompatibilityKey };
	const void *v[] = { w, h, f, io, al, al, kCFBooleanTrue };
	CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, v, 7, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	OSStatus r = VTDecoderSessionSetPixelBufferAttributes(s->session, attrs);
	CFRelease(attrs); CFRelease(io); CFRelease(w); CFRelease(h); CFRelease(f); CFRelease(al);
	return r;
}

static OSStatus StartSession(VTVideoDecoderRef d, VTVideoDecoderSession session, CMVideoFormatDescriptionRef fd)
{
	Dec *s = dec(d);
	FourCharCode sub = CMFormatDescriptionGetMediaSubType(fd);
	if (sub != kCMVideoCodecType_JPEG && sub != kCMVideoCodecType_JPEG_OpenDML) return kVTVideoDecoderBadDataErr;
	if (!device_usable()) return kVTCouldNotFindVideoDecoderErr;     // VideoToolbox tries the next decoder (Apple's)
	CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fd);
	if (dim.width <= 0 || dim.height <= 0 || dim.width > 16384 || dim.height > 16384) return kVTVideoDecoderUnsupportedDataFormatErr;
	s->session = session; s->codec = sub; s->w = dim.width; s->h = dim.height;
	s->fd = (CMVideoFormatDescriptionRef)CFRetain(fd);
	return set_output(s);
}

// BT.601 full range, as JPEG defines it
static inline uint8_t clamp8(int v) { return v < 0 ? 0 : v > 255 ? 255 : (uint8_t)v; }

// Software path: ImageIO (AppleJPEG) to 8-bit RGB in the image's own colour space (no colour matching), then RGB ->
// YCbCr 4:2:0 full range. Only for frames the hardware does not cover or that failed on it.
static OSStatus sw_decode(const uint8_t *j, size_t n, CVPixelBufferRef pb)
{
	CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, j, (CFIndex)n, kCFAllocatorNull);
	CGImageSourceRef src = CGImageSourceCreateWithData(data, NULL);
	CGImageRef im = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
	OSStatus r = kVTVideoDecoderBadDataErr;
	if (im) {
		size_t w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), bpr = w * 4;
		uint8_t *rgb = malloc(bpr * h);
		CGColorSpaceRef cs = CGImageGetColorSpace(im);
		CGColorSpaceRef own = (cs && CGColorSpaceGetModel(cs) == kCGColorSpaceModelRGB) ? CGColorSpaceRetain(cs) : CGColorSpaceCreateDeviceRGB();
		CGContextRef ctx = rgb ? CGBitmapContextCreate(rgb, w, h, 8, bpr, own, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrderDefault) : NULL;
		if (ctx) {
			CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), im);
			CVPixelBufferLockBaseAddress(pb, 0);
			uint8_t *Y = CVPixelBufferGetBaseAddressOfPlane(pb, 0), *UV = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
			size_t yp = CVPixelBufferGetBytesPerRowOfPlane(pb, 0), up = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
			for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) {
				const uint8_t *p = rgb + y * bpr + x * 4;
				Y[y * yp + x] = clamp8((19595 * p[0] + 38470 * p[1] + 7471 * p[2] + 32768) >> 16);
			}
			for (size_t y = 0; y < (h + 1) / 2; y++) for (size_t x = 0; x < (w + 1) / 2; x++) {
				int R = 0, Gs = 0, B = 0, c = 0;
				for (size_t dy = 0; dy < 2; dy++) for (size_t dx = 0; dx < 2; dx++) {
					size_t yy = 2 * y + dy, xx = 2 * x + dx; if (yy >= h || xx >= w) continue;
					const uint8_t *p = rgb + yy * bpr + xx * 4; R += p[0]; Gs += p[1]; B += p[2]; c++;
				}
				R /= c; Gs /= c; B /= c;
				UV[y * up + 2 * x] = clamp8(((-11059 * R - 21709 * Gs + 32768 * B + 32768) >> 16) + 128);
				UV[y * up + 2 * x + 1] = clamp8(((32768 * R - 27439 * Gs - 5329 * B + 32768) >> 16) + 128);
			}
			CVPixelBufferUnlockBaseAddress(pb, 0);
			CGContextRelease(ctx);
			r = 0;
		}
		CGColorSpaceRelease(own); free(rgb); CGImageRelease(im);
	}
	if (src) CFRelease(src);
	CFRelease(data);
	return r;
}

static OSStatus hw_decode(const uint8_t *j, size_t n, const XejPic *p, CVPixelBufferRef pb)
{
	char why[160];
	pthread_mutex_lock(&G.lock);
	int r = xej_decode(&G.dev, &G.ctx, p, j, n, 500000000ll, why, sizeof why);
	if (!r) {
		CVPixelBufferLockBaseAddress(pb, 0);
		int w = (int)CVPixelBufferGetWidth(pb), h = (int)CVPixelBufferGetHeight(pb);
		if (w > p->width) w = p->width;
		if (h > p->height) h = p->height;
		xej_detile_nv12(&G.ctx, G.ctx.out.map, CVPixelBufferGetBaseAddressOfPlane(pb, 0), CVPixelBufferGetBytesPerRowOfPlane(pb, 0),
		                CVPixelBufferGetBaseAddressOfPlane(pb, 1), CVPixelBufferGetBytesPerRowOfPlane(pb, 1), w, h);
		CVPixelBufferUnlockBaseAddress(pb, 0);
		G.hw_frames++;
	}
	pthread_mutex_unlock(&G.lock);
	if (r) { int f = atomic_fetch_add(&G.fails, 1) + 1; os_log_error(lg(), "xejpeg: hardware decode failed (%d): %{public}s", f, why); }
	return r ? -1 : 0;
}

static OSStatus DecodeFrame(VTVideoDecoderRef d, VTVideoDecoderFrame frame, CMSampleBufferRef sb, VTDecodeFrameFlags flags, VTDecodeInfoFlags *info)
{
	Dec *s = dec(d);
	if (info) *info = 0;
	CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
	size_t n = bb ? CMBlockBufferGetDataLength(bb) : 0;
	if (!n) { VTDecoderSessionEmitDecodedFrame(s->session, frame, kVTVideoDecoderBadDataErr, 0, NULL); return 0; }
	char *ptr = NULL; size_t len = 0, total = 0; uint8_t *copy = NULL; const uint8_t *j;
	if (CMBlockBufferGetDataPointer(bb, 0, &len, &total, &ptr) == kCMBlockBufferNoErr && len == n) j = (const uint8_t *)ptr;
	else { copy = malloc(n); CMBlockBufferCopyDataBytes(bb, 0, n, copy); j = copy; }
	CVPixelBufferPoolRef pool = VTDecoderSessionGetPixelBufferPool(s->session);
	CVPixelBufferRef pb = NULL;
	OSStatus st = pool ? CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb) : kVTAllocationFailedErr;
	if (!st) {
		XejPic p; char why[160];
		int covered = !xej_parse(j, n, &p, why, sizeof why) && p.width == s->w && p.height == s->h;
		if (!(flags & kVTDecodeFrame_DoNotOutputFrame)) {
			if (!covered || !device_usable() || hw_decode(j, n, &p, pb)) {
				st = sw_decode(j, n, pb);
				pthread_mutex_lock(&G.lock); G.sw_frames++; pthread_mutex_unlock(&G.lock);
			}
		}
		CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVAttachmentMode_ShouldPropagate);
	}
	VTDecoderSessionEmitDecodedFrame(s->session, frame, st, (flags & kVTDecodeFrame_DoNotOutputFrame) ? kVTDecodeInfo_FrameDropped : 0, st ? NULL : pb);
	if (pb) CVPixelBufferRelease(pb);
	free(copy);
	return 0;
}

static OSStatus Invalidate(CMBaseObjectRef o) { return 0; }
static void Finalize(CMBaseObjectRef o) { Dec *s = CMBaseObjectGetDerivedStorage(o); if (s->fd) CFRelease(s->fd); pthread_mutex_destroy(&s->lock); }
static CFStringRef CopyDebugDescription(CMBaseObjectRef o) { return CFStringCreateWithFormat(NULL, NULL, CFSTR("<XeJPEG MFX decoder %p>"), o); }
static OSStatus CopyProperty(CMBaseObjectRef o, CFStringRef key, CFAllocatorRef a, void *out)
{
	if (CFEqual(key, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder)) { *(CFBooleanRef *)out = kCFBooleanTrue; return 0; }
	return kVTPropertyNotSupportedErr;
}
static OSStatus FinishDelayedFrames(VTVideoDecoderRef d) { return 0; }   // every frame is emitted inside DecodeFrame
static OSStatus CopySupportedPropertyDictionary(VTVideoDecoderRef d, CFDictionaryRef *out)
{
	const void *ik[] = { kVTPropertyReadWriteStatusKey }, *iv[] = { kVTPropertyReadWriteStatus_ReadOnly };
	CFDictionaryRef ro = CFDictionaryCreate(NULL, ik, iv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *k[] = { kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder }, *v[] = { ro };
	*out = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFRelease(ro);
	return 0;
}
static OSStatus SetProperties(VTVideoDecoderRef d, CFDictionaryRef p) { return 0; }
static OSStatus CopySerializableProperties(VTVideoDecoderRef d, CFAllocatorRef a, CFDictionaryRef *out) { *out = NULL; return 0; }
static Boolean CanAcceptFormatDescription(VTVideoDecoderRef d, CMFormatDescriptionRef fd)
{
	Dec *s = dec(d);
	if (!s->fd || CMFormatDescriptionGetMediaSubType(fd) != s->codec) return false;
	CMVideoDimensions a = CMVideoFormatDescriptionGetDimensions(fd);
	return a.width == s->w && a.height == s->h;
}

static const struct __attribute__((aligned(8))) { uint32_t pad; CMBaseClass c; } kBase = { 0, { 1, sizeof(Dec), NULL, Invalidate, Finalize,
    CopyDebugDescription, CopyProperty, NULL, NULL, NULL } };
static const struct __attribute__((aligned(8))) { uint32_t pad; VTVideoDecoderClass c; } kDecC = { 0, { 1, StartSession, DecodeFrame,
    CopySupportedPropertyDictionary, SetProperties, CopySerializableProperties, CanAcceptFormatDescription, FinishDelayedFrames, { 0 } } };
static const VTVideoDecoderVTable kVT = { 0, &kBase.c, &kDecC.c };

__attribute__((visibility("default"))) OSStatus XeJpegDec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out)
{
	if (!out) return kVTParameterErr;
	if (c != kCMVideoCodecType_JPEG && c != kCMVideoCodecType_JPEG_OpenDML) return kVTCouldNotFindVideoDecoderErr;
	if (!device_usable()) return kVTCouldNotFindVideoDecoderErr;     // VideoToolbox takes the next decoder (Apple's)
	CMBaseObjectRef o = NULL;
	OSStatus r = CMDerivedObjectCreate(a, &kVT, VTVideoDecoderGetClassID(), &o);
	if (r || !o) return r ? r : kVTAllocationFailedErr;
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	memset(s, 0, sizeof *s);
	s->codec = c;
	pthread_mutex_init(&s->lock, NULL);
	*out = (VTVideoDecoderRef)o;
	return 0;
}

// In-process registration for the calling process (flag-gated, no GPU work here: the device is opened and self-tested
// by the first decoder instance, and an instance whose device is unusable is refused by the factory, which makes
// VideoToolbox fall back to Apple's decoder - the proven path for refused factories, video-system/PROVENANCE.txt).
// Returns the number of codec types registered (0: nothing changed). force: skip the flag-file check (tests).
int xejv_flag_ok(const char *path)
{
	struct stat sb;
	return stat(path, &sb) == 0 && sb.st_uid == 0 && !(sb.st_mode & (S_IWGRP | S_IWOTH));
}

int xejv_register(const FourCharCode *codecs, int n, CFStringRef impl_id, VTVideoDecoderInstanceCreateFn fn)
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
		else os_log_error(lg(), "xejpeg: register %.4s -> %d", (const char *)&(uint32_t){ CFSwapInt32HostToBig(codecs[i]) }, (int)r);
	}
	return done;
}

__attribute__((visibility("default"))) int XeJpeg_Register(int force)
{
	static int done = -1;
	if (done >= 0) return done;
	done = 0;
	if (getenv("XEJPEG_OFF")) return 0;
	if (!force && !getenv("XEJPEG_FORCE") && !xejv_flag_ok(XEJ_FLAG_FILE)) return 0;
	if (access("/dev/dri/renderD128", R_OK | W_OK) != 0) return 0;
	const FourCharCode codecs[] = { kCMVideoCodecType_JPEG, kCMVideoCodecType_JPEG_OpenDML };
	done = xejv_register(codecs, 2, CFSTR("io.hackintosh.xejpeg.mfx"), XeJpegDec_CreateInstance);
	os_log(lg(), "xejpeg: registered %d JPEG decoders in pid %d", done, getpid());
	return done;
}

// statistics for tests: hardware frames, software-fallback frames, hardware failures
__attribute__((visibility("default"))) void XeJpeg_Stats(uint64_t *hw, uint64_t *sw, int *fails)
{
	pthread_mutex_lock(&G.lock);
	if (hw) *hw = G.hw_frames;
	if (sw) *sw = G.sw_frames;
	if (fails) *fails = atomic_load(&G.fails);
	pthread_mutex_unlock(&G.lock);
}
