// SPDX-License-Identifier: MIT
// xem2_vtdec.c: VideoToolbox decoder for 'mp2v' (MPEG-2 video) on the MFX engine (xem2_mpeg2.c).
// STATUS: compiled offline only; never run against the GPU (see tests/run-after-fixed-core.sh).
//
// Never worse than Apple's software decoder:
//  - the factory refuses (VideoToolbox then takes Apple's decoder) when the device or its self-test fails;
//  - streams the hardware path does not cover (MPEG-1, 4:2:2, > 2048, scalable, size change) and any hardware failure
//    hand the session to Apple's own MPEG-2 decoder object (its factory, found through CoreMedia's registry by
//    xe_media_attach.c), created on demand and driven through the same VTVideoDecoder interface: from that sample
//    on the session is Apple's (after a mid-stream switch it recovers at the next I picture, like any decoder joining
//    a stream). Without Apple's factory such a frame is emitted with an error.
//  - output in DECODE order, one frame per sample (the client reorders by presentation time, as for Apple's decoders);
//    a sample that completes no frame (a lone first field) is answered with kVTDecodeInfo_FrameDropped.
#include <CoreFoundation/CoreFoundation.h>
#include <os/log.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "xej_vtdec.h"
#include "xem2_mpeg2.h"

typedef OSStatus (*Factory)(FourCharCode, CFAllocatorRef, VTVideoDecoderRef *);
extern void *xema_apple_factory(const char *impl_id);   // xe_media_attach.c
extern const VTVideoDecoderVTable *CMBaseObjectGetVTable(CMBaseObjectRef);

static os_log_t lg(void) { static os_log_t l; static dispatch_once_t o; dispatch_once(&o, ^{ l = os_log_create("io.hackintosh.xejpeg", "mpeg2"); }); return l; }

typedef struct {
	VTVideoDecoderSession session;
	CMVideoFormatDescriptionRef fd;
	int32_t w, h;
	Xem2Pic st;            // sequence state + picture being parsed (large: slices)
	Xem2Ctx hw;
	int hw_ready;
	VTVideoDecoderRef apple;   // set: the session is Apple's from now on
	// per-sample decode state for the parse callback
	XejDev *dev;
	int frames, last_idx, err;
	char why[160];
	uint64_t hw_frames;
} Dec;
static Dec *dec(VTVideoDecoderRef d) { return (Dec *)CMBaseObjectGetDerivedStorage(VTVideoDecoderGetCMBaseObject(d)); }

static OSStatus set_output(Dec *s)
{
	const int32_t pf = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, a64 = 64;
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

// hands the session to Apple's MPEG-2 decoder; 0 ok
static int to_apple(Dec *s, const char *reason)
{
	if (s->apple) return 0;
	Factory f = (Factory)xema_apple_factory("com.apple.videotoolbox.videodecoder.mpeg2");
	os_log(lg(), "xempeg2: session handed to Apple's decoder (%{public}s)%{public}s", reason, f ? "" : " - not available");
	if (!f) return -1;
	VTVideoDecoderRef a = NULL;
	if (f(kCMVideoCodecType_MPEG2Video, NULL, &a) || !a) return -1;
	const VTVideoDecoderVTable *vt = CMBaseObjectGetVTable(VTVideoDecoderGetCMBaseObject(a));
	if (!vt || !vt->derivedClass || !vt->derivedClass->startSession || vt->derivedClass->startSession(a, s->session, s->fd)) {
		CFRelease(a);
		return -1;
	}
	s->apple = a;
	return 0;
}
static const VTVideoDecoderClass *apple_cls(Dec *s) { return CMBaseObjectGetVTable(VTVideoDecoderGetCMBaseObject(s->apple))->derivedClass; }

static OSStatus StartSession(VTVideoDecoderRef d, VTVideoDecoderSession session, CMVideoFormatDescriptionRef fd)
{
	Dec *s = dec(d);
	if (CMFormatDescriptionGetMediaSubType(fd) != kCMVideoCodecType_MPEG2Video) return kVTVideoDecoderBadDataErr;
	CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fd);
	if (dim.width <= 0 || dim.height <= 0) return kVTVideoDecoderUnsupportedDataFormatErr;
	s->session = session; s->w = dim.width; s->h = dim.height;
	s->fd = (CMVideoFormatDescriptionRef)CFRetain(fd);
	xem2_reset_refs(&s->hw);
	if (dim.width > 2048 || dim.height > 2048) return to_apple(s, "size") ? kVTVideoDecoderUnsupportedDataFormatErr : 0;
	return set_output(s);
}

static int on_picture(void *ctx, const Xem2Pic *p, const uint8_t *data, size_t n)
{
	Dec *s = ctx;
	if (p->width != s->w || p->height != s->h) { snprintf(s->why, sizeof s->why, "stream %dx%d, session %dx%d", p->width, p->height, s->w, s->h); s->err = 2; return -1; }
	int done = 0, idx = -1;
	int r = xem2_decode_picture(s->dev, &s->hw, p, data, n, 500000000ll, &done, &idx, s->why, sizeof s->why);
	if (r == -2) { s->err = 3; return 0; }             // this picture only (e.g. B/P before the first I after a seek)
	if (r) { s->err = 1; return -1; }
	if (done) { s->frames++; s->last_idx = idx; }
	return 0;
}

static OSStatus DecodeFrame(VTVideoDecoderRef d, VTVideoDecoderFrame frame, CMSampleBufferRef sb, VTDecodeFrameFlags flags, VTDecodeInfoFlags *info)
{
	Dec *s = dec(d);
	if (s->apple) return apple_cls(s)->decodeFrame(s->apple, frame, sb, flags, info);
	if (info) *info = 0;
	CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
	size_t n = bb ? CMBlockBufferGetDataLength(bb) : 0;
	if (!n) { VTDecoderSessionEmitDecodedFrame(s->session, frame, kVTVideoDecoderBadDataErr, 0, NULL); return 0; }
	char *ptr = NULL; size_t len = 0, total = 0; uint8_t *copy = NULL; const uint8_t *j;
	if (CMBlockBufferGetDataPointer(bb, 0, &len, &total, &ptr) == kCMBlockBufferNoErr && len == n) j = (const uint8_t *)ptr;
	else { copy = malloc(n); CMBlockBufferCopyDataBytes(bb, 0, n, copy); j = copy; }

	OSStatus st = 0;
	CVPixelBufferRef pb = NULL;
	s->frames = 0; s->err = 0; s->why[0] = 0;
	if (xejv_device_acquire(&s->dev)) { s->err = 1; snprintf(s->why, sizeof s->why, "device unusable"); }
	else {
		int r = xem2_parse_sample(&s->st, j, n, on_picture, s, s->err ? NULL : s->why, sizeof s->why);
		if (r && !s->err) s->err = 2;                      // parser refusal: a stream we do not cover
		if (!s->err && s->frames && !(flags & kVTDecodeFrame_DoNotOutputFrame)) {
			CVPixelBufferPoolRef pool = VTDecoderSessionGetPixelBufferPool(s->session);
			st = pool ? CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb) : kVTAllocationFailedErr;
			if (!st) {
				CVPixelBufferLockBaseAddress(pb, 0);
				int w = (int)CVPixelBufferGetWidth(pb), h = (int)CVPixelBufferGetHeight(pb);
				if (w > s->w) w = s->w;
				if (h > s->h) h = s->h;
				xem2_detile_nv12(&s->hw, s->last_idx, CVPixelBufferGetBaseAddressOfPlane(pb, 0), CVPixelBufferGetBytesPerRowOfPlane(pb, 0),
				                 CVPixelBufferGetBaseAddressOfPlane(pb, 1), CVPixelBufferGetBytesPerRowOfPlane(pb, 1), w, h);
				CVPixelBufferUnlockBaseAddress(pb, 0);
				CFStringRef m = s->st.matrix == 1 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : s->st.matrix == 5 || s->st.matrix == 6 ? kCVImageBufferYCbCrMatrix_ITU_R_601_4 :
				                s->h > 576 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4;
				CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, m, kCVAttachmentMode_ShouldPropagate);
				s->hw_frames++;
			}
		}
		xejv_device_release(s->err == 1);
	}
	if (s->err == 3) { st = kVTVideoDecoderBadDataErr; s->frames = 0; }
	else if (s->err) {
		os_log(lg(), "xempeg2: %{public}s", s->why);
		if (!to_apple(s, s->err == 1 ? "hardware failure" : "stream not covered")) {
			free(copy);
			if (pb) CVPixelBufferRelease(pb);
			return apple_cls(s)->decodeFrame(s->apple, frame, sb, flags, info);
		}
		st = kVTVideoDecoderBadDataErr;
	}
	VTDecodeInfoFlags fl = (!s->frames || (flags & kVTDecodeFrame_DoNotOutputFrame)) ? kVTDecodeInfo_FrameDropped : 0;
	VTDecoderSessionEmitDecodedFrame(s->session, frame, st, fl, (st || !pb) ? NULL : pb);
	if (pb) CVPixelBufferRelease(pb);
	free(copy);
	return 0;
}

static OSStatus Invalidate(CMBaseObjectRef o)
{
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	if (s->apple) { const VTVideoDecoderVTable *vt = CMBaseObjectGetVTable(VTVideoDecoderGetCMBaseObject(s->apple)); if (vt->baseClass->invalidate) vt->baseClass->invalidate(VTVideoDecoderGetCMBaseObject(s->apple)); }
	return 0;
}
static void Finalize(CMBaseObjectRef o)
{
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	if (s->apple) CFRelease(s->apple);
	if (s->fd) CFRelease(s->fd);
	XejDev *dev;
	if (s->hw.cap_w && !xejv_device_acquire(&dev)) { xem2_ctx_free(dev, &s->hw); xejv_device_release(0); }
}
static CFStringRef CopyDebugDescription(CMBaseObjectRef o) { return CFStringCreateWithFormat(NULL, NULL, CFSTR("<XeMPEG2 MFX decoder %p>"), o); }
static OSStatus CopyProperty(CMBaseObjectRef o, CFStringRef key, CFAllocatorRef a, void *out)
{
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	if (s->apple) { const VTVideoDecoderVTable *vt = CMBaseObjectGetVTable(VTVideoDecoderGetCMBaseObject(s->apple));
		return vt->baseClass->copyProperty ? vt->baseClass->copyProperty(VTVideoDecoderGetCMBaseObject(s->apple), key, a, out) : kVTPropertyNotSupportedErr; }
	if (CFEqual(key, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder)) { *(CFBooleanRef *)out = kCFBooleanTrue; return 0; }
	return kVTPropertyNotSupportedErr;
}
static OSStatus FinishDelayedFrames(VTVideoDecoderRef d) { Dec *s = dec(d); return s->apple && apple_cls(s)->finishDelayedFrames ? apple_cls(s)->finishDelayedFrames(s->apple) : 0; }
static OSStatus CopySupportedPropertyDictionary(VTVideoDecoderRef d, CFDictionaryRef *out)
{
	const void *ik[] = { kVTPropertyReadWriteStatusKey }, *iv[] = { kVTPropertyReadWriteStatus_ReadOnly };
	CFDictionaryRef ro = CFDictionaryCreate(NULL, ik, iv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *k[] = { kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder }, *v[] = { ro };
	*out = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFRelease(ro);
	return 0;
}
static OSStatus SetProperties(VTVideoDecoderRef d, CFDictionaryRef p) { Dec *s = dec(d); return s->apple && apple_cls(s)->setProperties ? apple_cls(s)->setProperties(s->apple, p) : 0; }
static OSStatus CopySerializableProperties(VTVideoDecoderRef d, CFAllocatorRef a, CFDictionaryRef *out)
{ Dec *s = dec(d); if (s->apple && apple_cls(s)->copySerializableProperties) return apple_cls(s)->copySerializableProperties(s->apple, a, out); *out = NULL; return 0; }
static Boolean CanAcceptFormatDescription(VTVideoDecoderRef d, CMFormatDescriptionRef fd)
{
	Dec *s = dec(d);
	if (s->apple) return apple_cls(s)->canAcceptFormatDescription ? apple_cls(s)->canAcceptFormatDescription(s->apple, fd) : false;
	if (!s->fd || CMFormatDescriptionGetMediaSubType(fd) != kCMVideoCodecType_MPEG2Video) return false;
	CMVideoDimensions a = CMVideoFormatDescriptionGetDimensions(fd);
	return a.width == s->w && a.height == s->h;
}

static const struct __attribute__((aligned(8))) { uint32_t pad; CMBaseClass c; } kBase = { 0, { 1, sizeof(Dec), NULL, Invalidate, Finalize,
    CopyDebugDescription, CopyProperty, NULL, NULL, NULL } };
static const struct __attribute__((aligned(8))) { uint32_t pad; VTVideoDecoderClass c; } kDecC = { 0, { 1, StartSession, DecodeFrame,
    CopySupportedPropertyDictionary, SetProperties, CopySerializableProperties, CanAcceptFormatDescription, FinishDelayedFrames, { 0 } } };
static const VTVideoDecoderVTable kVT = { 0, &kBase.c, &kDecC.c };

__attribute__((visibility("default"))) OSStatus XeMpeg2Dec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out)
{
	if (!out) return kVTParameterErr;
	if (c != kCMVideoCodecType_MPEG2Video) return kVTCouldNotFindVideoDecoderErr;
	if (getenv("XEMPEG2_OFF") || !xejv_device_usable()) return kVTCouldNotFindVideoDecoderErr;   // Apple's decoder takes it
	CMBaseObjectRef o = NULL;
	OSStatus r = CMDerivedObjectCreate(a, &kVT, VTVideoDecoderGetClassID(), &o);
	if (r || !o) return r ? r : kVTAllocationFailedErr;
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	memset(s, 0, sizeof *s);
	xem2_reset_refs(&s->hw);
	*out = (VTVideoDecoderRef)o;
	return 0;
}

__attribute__((visibility("default"))) int XeMpeg2_Register(int force)
{
	static int done = -1;
	if (done >= 0) return done;
	done = 0;
	if (getenv("XEMPEG2_OFF") || getenv("XEJPEG_OFF")) return 0;
	if (!force && !getenv("XEMPEG2_FORCE") && !xejv_flag_ok(XEM2_FLAG_FILE)) return 0;
	if (access("/dev/dri/renderD128", R_OK | W_OK) != 0) return 0;
	const FourCharCode codecs[] = { kCMVideoCodecType_MPEG2Video };
	done = xejv_register(codecs, 1, CFSTR("io.hackintosh.xempeg2.mfx"), XeMpeg2Dec_CreateInstance);
	os_log(lg(), "xempeg2: registered %d MPEG-2 decoder in pid %d", done, getpid());
	return done;
}
