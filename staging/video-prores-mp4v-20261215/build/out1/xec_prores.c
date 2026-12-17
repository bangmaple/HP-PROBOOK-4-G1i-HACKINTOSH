// SPDX-License-Identifier: MIT
// xec_prores.c: VideoToolbox decoder for Apple ProRes 422 (apco/apcs/apcn/apch) and 4444 (ap4h/ap4x).
//
// NOT fixed-function: the Arc 140T media engine has no ProRes. The bitstream (VLD) and the inverse DCT run as Vulkan
// compute shaders on the render GT - FFmpeg 9.0.2's ProRes Vulkan hwaccel (libavcodec/vulkan_prores.c,
// vulkan/prores_vld.comp.glsl + prores_idct.comp.glsl, LGPL-2.1+), statically linked, on Mesa ANV. The decoded
// picture is downloaded (libavutil's Vulkan transfer) and repacked on the CPU into the IOSurface of a VideoToolbox pixel
// buffer:
//   422  -> 'x422' (kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, 10 bits in the MSBs: lossless for ProRes 422)
//   4444 -> 'y416' (kCVPixelFormatType_4444AYpCbCr16, A Y' Cb Cr; Apple's decoder's own native format for 4444)
// Without a usable Vulkan device (or after GPU failures) the same libavcodec decoder runs on the CPU with slice threads.
// Never worse than Apple's software decoder: a stream or frame libavcodec cannot decode hands the session to Apple's
// ProRes decoder (its factory via CoreMedia's registry), which decodes it from then on (ProRes is intra-only: seamless).
// One picture per DecodeFrame, emitted before DecodeFrame returns.
#include "xec.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/sysctl.h>
#include <time.h>
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/pixdesc.h>

typedef struct {
	VTVideoDecoderSession session;
	CMVideoFormatDescriptionRef fd;
	FourCharCode codec;
	int32_t w, h;
	OSType pf;
	AVCodecContext *cc;
	AVBufferRef *vk;            // our reference to the process's Vulkan device (NULL: CPU)
	AVFrame *frm, *sw;
	AVPacket *pkt;
	XecApple apple;             // set: the session is Apple's from now on
	int errors;
	int ilace;                  // interlace mode the open codec context was chosen for (-1: none open yet)
	uint64_t gpu_frames, cpu_frames;
	uint64_t ns_dec, ns_xfer, ns_pack;   // time in libavcodec (submit + wait), GPU->CPU download, repack
} Dec;
static Dec *dec(VTVideoDecoderRef d) { return (Dec *)CMBaseObjectGetDerivedStorage(VTVideoDecoderGetCMBaseObject(d)); }

static int is444(FourCharCode c) { return c == 'ap4h' || c == 'ap4x'; }

static enum AVPixelFormat get_format(AVCodecContext *cc, const enum AVPixelFormat *f)
{
	const enum AVPixelFormat *p = f;
	if (cc->opaque) for (; *p != AV_PIX_FMT_NONE; p++) if (*p == AV_PIX_FMT_VULKAN) return *p;
	for (p = f; *p != AV_PIX_FMT_NONE; p++) {
		const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(*p);
		if (d && !(d->flags & AV_PIX_FMT_FLAG_HWACCEL)) return *p;
	}
	return AV_PIX_FMT_NONE;
}

static void close_codec(Dec *s)
{
	avcodec_free_context(&s->cc);
	if (s->vk) { av_buffer_unref(&s->vk); xec_vk_put(); }
}

static int open_codec(Dec *s, int gpu)
{
	close_codec(s);
	const AVCodec *c = avcodec_find_decoder(AV_CODEC_ID_PRORES);
	if (!c || !(s->cc = avcodec_alloc_context3(c))) return -1;
	s->cc->codec_tag = MKTAG(s->codec >> 24, (s->codec >> 16) & 0xff, (s->codec >> 8) & 0xff, s->codec & 0xff);   // libavcodec: little-endian tag
	s->cc->width = s->w; s->cc->height = s->h;
	s->cc->get_format = get_format;
	if (gpu && (s->vk = xec_vk_get())) {
		s->cc->hw_device_ctx = av_buffer_ref(s->vk);
		s->cc->opaque = s;              // non-NULL: prefer the Vulkan format
		s->cc->thread_count = 1;
	} else {
		int n = 0; size_t l = sizeof n;
		sysctlbyname("hw.ncpu", &n, &l, NULL, 0);
		s->cc->thread_type = FF_THREAD_SLICE;  // one picture in, one out (frame threads would delay output)
		s->cc->thread_count = n > 1 ? (n > 16 ? 16 : n) : 1;
	}
	if (avcodec_open2(s->cc, c, NULL) < 0) { close_codec(s); return -1; }
	return 0;
}

static OSStatus set_output(Dec *s)
{
	const int32_t pf = (int32_t)s->pf, a64 = 64;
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

// FFmpeg 9.0.2's ProRes Vulkan hwaccel decodes the last, partial macroblock row/column wrongly on this system (tested
// 2026-12-15 against Apple's decoder: 1278x720, 1280x718, 1001x563, 1288x720 chroma, 1080i and 486i fields: 34-45 dB with
// errors up to half the range, while 1920x1080p, 3840x2160p, 576i, 1278-wide on the CPU all match at 68-80 dB). The GPU
// is therefore used only for widths that are a multiple of 16 and picture (progressive) or field (interlaced) heights
// that are a multiple of 8 - every case that matched; everything else is decoded by the same libavcodec on the CPU.
static int gpu_safe(Dec *s, int ilace)
{
	const int fh = ilace ? s->h / 2 : s->h;
	return !getenv("XEPRORES_GPU_ANY_SIZE") ? s->w % 16 == 0 && fh % 8 == 0 && (!ilace || s->h % 2 == 0) : 1;
}

static int to_apple(Dec *s, const char *why)
{
	if (s->apple.d) return 0;
	int r = xec_apple_start(&s->apple, XEC_APPLE_PRORES, s->codec, s->session, s->fd);
	os_log(xec_log(), "xeprores: session handed to Apple's ProRes decoder (%{public}s)%{public}s", why, r ? " - NOT available" : "");
	if (!r) close_codec(s);
	return r;
}

static OSStatus StartSession(VTVideoDecoderRef d, VTVideoDecoderSession session, CMVideoFormatDescriptionRef fd)
{
	Dec *s = dec(d);
	s->codec = CMFormatDescriptionGetMediaSubType(fd);
	CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fd);
	if (dim.width <= 0 || dim.height <= 0 || dim.width > 16384 || dim.height > 16384) return kVTVideoDecoderUnsupportedDataFormatErr;
	s->session = session; s->w = dim.width; s->h = dim.height;
	s->fd = (CMVideoFormatDescriptionRef)CFRetain(fd);
	s->pf = is444(s->codec) ? kCVPixelFormatType_4444AYpCbCr16 : kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange;
	s->ilace = -1;                                   // the codec is opened at the first frame (GPU or CPU, see gpu_safe)
	if (getenv("XEC_TEST_HANDOVER")) return to_apple(s, "XEC_TEST_HANDOVER") ? kVTVideoDecoderUnsupportedDataFormatErr : 0;   // tests
	return set_output(s);
}

// ---- repack ---------------------------------------------------------------------------------------------------------
static int pack(Dec *s, const AVFrame *f, CVPixelBufferRef pb)
{
	const int w = f->width < (int)CVPixelBufferGetWidth(pb) ? f->width : (int)CVPixelBufferGetWidth(pb);
	const int h = f->height < (int)CVPixelBufferGetHeight(pb) ? f->height : (int)CVPixelBufferGetHeight(pb);
	const OSType pf = CVPixelBufferGetPixelFormatType(pb);
	if (CVPixelBufferLockBaseAddress(pb, 0)) return -1;
	int r = 0;
	if (pf == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange && f->format == AV_PIX_FMT_YUV422P10LE) {
		uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(pb, 0), *uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
		const size_t ry = CVPixelBufferGetBytesPerRowOfPlane(pb, 0), ruv = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
		const int cw = (w + 1) / 2;
		for (int j = 0; j < h; j++) {
			const uint16_t *sy = (const uint16_t *)(f->data[0] + (size_t)j * f->linesize[0]);
			const uint16_t *su = (const uint16_t *)(f->data[1] + (size_t)j * f->linesize[1]);
			const uint16_t *sv = (const uint16_t *)(f->data[2] + (size_t)j * f->linesize[2]);
			uint16_t *dy = (uint16_t *)(y + (size_t)j * ry), *duv = (uint16_t *)(uv + (size_t)j * ruv);
			for (int i = 0; i < w; i++) dy[i] = (uint16_t)(sy[i] << 6);
			for (int i = 0; i < cw; i++) { duv[2 * i] = (uint16_t)(su[i] << 6); duv[2 * i + 1] = (uint16_t)(sv[i] << 6); }
		}
	} else if (pf == kCVPixelFormatType_4444AYpCbCr16 && (f->format == AV_PIX_FMT_YUV444P12LE || f->format == AV_PIX_FMT_YUVA444P12LE ||
	                                                      f->format == AV_PIX_FMT_YUV444P10LE || f->format == AV_PIX_FMT_YUVA444P10LE)) {
		const int sh = (f->format == AV_PIX_FMT_YUV444P10LE || f->format == AV_PIX_FMT_YUVA444P10LE) ? 6 : 4, ab = 16 - sh;
		const int alpha = f->format == AV_PIX_FMT_YUVA444P12LE || f->format == AV_PIX_FMT_YUVA444P10LE;
		uint8_t *b = CVPixelBufferGetBaseAddress(pb);
		const size_t rb = CVPixelBufferGetBytesPerRow(pb);
		for (int j = 0; j < h; j++) {
			const uint16_t *sy = (const uint16_t *)(f->data[0] + (size_t)j * f->linesize[0]);
			const uint16_t *su = (const uint16_t *)(f->data[1] + (size_t)j * f->linesize[1]);
			const uint16_t *sv = (const uint16_t *)(f->data[2] + (size_t)j * f->linesize[2]);
			const uint16_t *sa = alpha ? (const uint16_t *)(f->data[3] + (size_t)j * f->linesize[3]) : NULL;
			uint16_t *o = (uint16_t *)(b + (size_t)j * rb);
			for (int i = 0; i < w; i++) {
				// A full range (12 -> 16 bits by bit replication), Y'CbCr video range (shift)
				o[4 * i + 0] = sa ? (uint16_t)((sa[i] << sh) | (sa[i] >> (ab - sh))) : 0xffff;
				o[4 * i + 1] = (uint16_t)(sy[i] << sh);
				o[4 * i + 2] = (uint16_t)(su[i] << sh);
				o[4 * i + 3] = (uint16_t)(sv[i] << sh);
			}
		}
	} else r = -2;
	CVPixelBufferUnlockBaseAddress(pb, 0);
	return r;
}

static void attach_color(Dec *s, CVPixelBufferRef pb, const AVFrame *f)
{
	static const CFStringRef *keys[] = { &kCVImageBufferColorPrimariesKey, &kCVImageBufferTransferFunctionKey, &kCVImageBufferYCbCrMatrixKey,
	                                     &kCVImageBufferFieldCountKey, &kCVImageBufferFieldDetailKey, &kCVImageBufferPixelAspectRatioKey,
	                                     &kCVImageBufferCleanApertureKey, &kCVImageBufferChromaLocationTopFieldKey, &kCVImageBufferGammaLevelKey };
	int have_matrix = 0;
	for (size_t i = 0; i < sizeof keys / sizeof keys[0]; i++) {
		CFTypeRef v = CMFormatDescriptionGetExtension(s->fd, *keys[i]);
		if (v) { CVBufferSetAttachment(pb, *keys[i], v, kCVAttachmentMode_ShouldPropagate); have_matrix |= *keys[i] == kCVImageBufferYCbCrMatrixKey; }
	}
	if (!have_matrix) {
		CFStringRef m = f->colorspace == AVCOL_SPC_BT470BG || f->colorspace == AVCOL_SPC_SMPTE170M ? kCVImageBufferYCbCrMatrix_ITU_R_601_4 :
		                f->colorspace == AVCOL_SPC_BT2020_NCL ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2;
		CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, m, kCVAttachmentMode_ShouldPropagate);
	}
}

// decodes the packet into s->frm (and s->sw for a GPU picture); 0 ok
static int decode_one(Dec *s, int *gpu)
{
	av_frame_unref(s->frm);
	uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	int r = avcodec_send_packet(s->cc, s->pkt);
	if (r >= 0) r = avcodec_receive_frame(s->cc, s->frm);
	uint64_t t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	s->ns_dec += t1 - t0;
	if (r < 0) return r;
	*gpu = s->frm->format == AV_PIX_FMT_VULKAN;
	if (*gpu) {
		av_frame_unref(s->sw);
		r = av_hwframe_transfer_data(s->sw, s->frm, 0);
		s->ns_xfer += clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t1;
		if (r < 0) return r;
		s->sw->width = s->frm->width; s->sw->height = s->frm->height; s->sw->colorspace = s->frm->colorspace;
	}
	return 0;
}

static OSStatus DecodeFrame(VTVideoDecoderRef d, VTVideoDecoderFrame frame, CMSampleBufferRef sb, VTDecodeFrameFlags flags, VTDecodeInfoFlags *info)
{
	Dec *s = dec(d);
	if (s->apple.d) { g_xec_stats.pr_apple++; return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info); }
	if (info) *info = 0;
	if (flags & kVTDecodeFrame_DoNotOutputFrame) {      // intra-only: nothing to keep
		VTDecoderSessionEmitDecodedFrame(s->session, frame, 0, kVTDecodeInfo_FrameDropped, NULL);
		return 0;
	}
	CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
	size_t n = bb ? CMBlockBufferGetDataLength(bb) : 0;
	if (!n || n > INT32_MAX - AV_INPUT_BUFFER_PADDING_SIZE || av_new_packet(s->pkt, (int)n) < 0) {
		VTDecoderSessionEmitDecodedFrame(s->session, frame, kVTVideoDecoderBadDataErr, 0, NULL);
		return 0;
	}
	CMBlockBufferCopyDataBytes(bb, 0, n, s->pkt->data);
	// ProRes frame header: size(4) 'icpf'(4) hdr_size(2) version(2) creator(4) width(2) height(2) flags(1): interlace_mode = bits 3..2
	const int ilace = n > 20 && !memcmp(s->pkt->data + 4, "icpf", 4) ? (s->pkt->data[20] >> 2) & 3 : 0;
	if (!s->cc || ilace != s->ilace) {
		s->ilace = ilace;
		if (open_codec(s, gpu_safe(s, ilace)) && open_codec(s, 0)) {
			av_packet_unref(s->pkt);
			if (!to_apple(s, "libavcodec open")) { g_xec_stats.pr_apple++; return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info); }
			VTDecoderSessionEmitDecodedFrame(s->session, frame, kVTVideoDecoderUnsupportedDataFormatErr, 0, NULL);
			return 0;
		}
	}
	int gpu = 0, r = decode_one(s, &gpu);
	if (r < 0 && s->vk) {                                 // GPU frame failed: count it, retry this packet on the CPU
		os_log_error(xec_log(), "xeprores: GPU decode failed (%d) - CPU from now on in this session", r);
		xec_vk_failed();
		if (!open_codec(s, 0)) r = decode_one(s, &gpu);
	}
	CVPixelBufferRef pb = NULL;
	OSStatus st = 0;
	if (r >= 0) {
		CVPixelBufferPoolRef pool = VTDecoderSessionGetPixelBufferPool(s->session);
		st = pool ? CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb) : kVTAllocationFailedErr;
		uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
		if (!st && pack(s, gpu ? s->sw : s->frm, pb)) { CVPixelBufferRelease(pb); pb = NULL; r = -1; }
		s->ns_pack += clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0;
	}
	av_packet_unref(s->pkt);
	if (r < 0 && !st) {
		s->errors++;
		os_log_error(xec_log(), "xeprores: frame not decoded (%d, %{public}s)", r, s->cc ? av_get_pix_fmt_name(s->frm->format) ?: "-" : "no codec");
		if (!to_apple(s, "libavcodec could not decode a frame")) { g_xec_stats.pr_apple++; return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info); }
		st = kVTVideoDecoderBadDataErr;
	}
	if (pb) {
		attach_color(s, pb, gpu ? s->sw : s->frm);
		if (gpu) { s->gpu_frames++; g_xec_stats.pr_gpu++; } else { s->cpu_frames++; g_xec_stats.pr_cpu++; }
	}
	VTDecoderSessionEmitDecodedFrame(s->session, frame, st, 0, st ? NULL : pb);
	if (pb) CVPixelBufferRelease(pb);
	av_frame_unref(s->frm); av_frame_unref(s->sw);
	return 0;
}

static OSStatus Invalidate(CMBaseObjectRef o)
{
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	if (s->apple.d && xec_apple_base(&s->apple)->invalidate) xec_apple_base(&s->apple)->invalidate(VTVideoDecoderGetCMBaseObject(s->apple.d));
	return 0;
}
static void Finalize(CMBaseObjectRef o)
{
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	if (s->gpu_frames || s->cpu_frames)
		os_log(xec_log(), "xeprores: session %{public}.4s %dx%d done: %llu GPU (Vulkan compute) + %llu CPU frames, %d errors; per frame: decode %.2f ms, download %.2f ms, repack %.2f ms",
		       (const char *)&(uint32_t){ CFSwapInt32HostToBig(s->codec) }, s->w, s->h, (unsigned long long)s->gpu_frames, (unsigned long long)s->cpu_frames, s->errors,
		       s->ns_dec / 1e6 / (s->gpu_frames + s->cpu_frames), s->ns_xfer / 1e6 / (s->gpu_frames + s->cpu_frames), s->ns_pack / 1e6 / (s->gpu_frames + s->cpu_frames));
	close_codec(s);
	av_frame_free(&s->frm); av_frame_free(&s->sw); av_packet_free(&s->pkt);
	if (s->apple.d) CFRelease(s->apple.d);
	if (s->fd) CFRelease(s->fd);
}
static CFStringRef CopyDebugDescription(CMBaseObjectRef o) { return CFStringCreateWithFormat(NULL, NULL, CFSTR("<XeProRes Vulkan-compute decoder %p>"), o); }
static OSStatus CopyProperty(CMBaseObjectRef o, CFStringRef key, CFAllocatorRef a, void *out)
{
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	if (s->apple.d) return xec_apple_base(&s->apple)->copyProperty ? xec_apple_base(&s->apple)->copyProperty(VTVideoDecoderGetCMBaseObject(s->apple.d), key, a, out) : kVTPropertyNotSupportedErr;
	if (CFEqual(key, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder)) { *(CFBooleanRef *)out = kCFBooleanTrue; return 0; }
	return kVTPropertyNotSupportedErr;
}
static OSStatus FinishDelayedFrames(VTVideoDecoderRef d) { Dec *s = dec(d); return s->apple.d && xec_apple_cls(&s->apple)->finishDelayedFrames ? xec_apple_cls(&s->apple)->finishDelayedFrames(s->apple.d) : 0; }
static OSStatus CopySupportedPropertyDictionary(VTVideoDecoderRef d, CFDictionaryRef *out)
{
	(void)d;
	const void *ik[] = { kVTPropertyReadWriteStatusKey }, *iv[] = { kVTPropertyReadWriteStatus_ReadOnly };
	CFDictionaryRef ro = CFDictionaryCreate(NULL, ik, iv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *k[] = { kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder }, *v[] = { ro };
	*out = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFRelease(ro);
	return 0;
}
static OSStatus SetProperties(VTVideoDecoderRef d, CFDictionaryRef p) { Dec *s = dec(d); return s->apple.d && xec_apple_cls(&s->apple)->setProperties ? xec_apple_cls(&s->apple)->setProperties(s->apple.d, p) : 0; }
static OSStatus CopySerializableProperties(VTVideoDecoderRef d, CFAllocatorRef a, CFDictionaryRef *out)
{ Dec *s = dec(d); if (s->apple.d && xec_apple_cls(&s->apple)->copySerializableProperties) return xec_apple_cls(&s->apple)->copySerializableProperties(s->apple.d, a, out); *out = NULL; return 0; }
static Boolean CanAcceptFormatDescription(VTVideoDecoderRef d, CMFormatDescriptionRef fd)
{
	Dec *s = dec(d);
	if (s->apple.d) return xec_apple_cls(&s->apple)->canAcceptFormatDescription ? xec_apple_cls(&s->apple)->canAcceptFormatDescription(s->apple.d, fd) : false;
	if (!s->fd || CMFormatDescriptionGetMediaSubType(fd) != s->codec) return false;
	CMVideoDimensions a = CMVideoFormatDescriptionGetDimensions(fd);
	return a.width == s->w && a.height == s->h;
}

static const struct __attribute__((aligned(8))) { uint32_t pad; CMBaseClass c; } kBase = { 0, { 1, sizeof(Dec), NULL, Invalidate, Finalize,
    CopyDebugDescription, CopyProperty, NULL, NULL, NULL } };
static const struct __attribute__((aligned(8))) { uint32_t pad; VTVideoDecoderClass c; } kDecC = { 0, { 1, StartSession, DecodeFrame,
    CopySupportedPropertyDictionary, SetProperties, CopySerializableProperties, CanAcceptFormatDescription, FinishDelayedFrames, { 0 } } };
static const VTVideoDecoderVTable kVT = { 0, &kBase.c, &kDecC.c };

__attribute__((visibility("default"))) OSStatus XeProResDec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out)
{
	if (!out) return kVTParameterErr;
	if (!(c == 'apco' || c == 'apcs' || c == 'apcn' || c == 'apch' || c == 'ap4h' || c == 'ap4x')) return kVTCouldNotFindVideoDecoderErr;
	if (getenv("XEPRORES_OFF") || getenv("XECOMPUTE_OFF")) return kVTCouldNotFindVideoDecoderErr;   // Apple's decoder takes it
	xec_av_log_init();
	CMBaseObjectRef o = NULL;
	OSStatus r = CMDerivedObjectCreate(a, &kVT, VTVideoDecoderGetClassID(), &o);
	if (r || !o) return r ? r : kVTAllocationFailedErr;
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	memset(s, 0, sizeof *s);
	s->frm = av_frame_alloc(); s->sw = av_frame_alloc(); s->pkt = av_packet_alloc();
	if (!s->frm || !s->sw || !s->pkt) { CFRelease(o); return kVTAllocationFailedErr; }
	*out = (VTVideoDecoderRef)o;
	return 0;
}

__attribute__((visibility("default"))) int XeProRes_Register(int force)
{
	static int done = -1;
	if (done >= 0) return done;
	done = 0;
	if (getenv("XEPRORES_OFF") || getenv("XECOMPUTE_OFF")) return 0;
	if (!force && !xec_flag_ok(XEC_FLAG_PRORES)) return 0;
	const FourCharCode codecs[] = { 'apco', 'apcs', 'apcn', 'apch', 'ap4h', 'ap4x' };
	done = xec_register(codecs, 6, CFSTR("io.hackintosh.xevtcompute.prores"), XeProResDec_CreateInstance);
	os_log(xec_log(), "xeprores: registered %d ProRes decoders in pid %d", done, getpid());
	return done;
}
