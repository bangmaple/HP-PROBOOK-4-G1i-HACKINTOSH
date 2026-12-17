// SPDX-License-Identifier: MIT
// xec_mp4v.c: VideoToolbox decoder for MPEG-4 Part 2 video ('mp4v': Simple and Advanced Simple profile, which covers
// DivX 4/5/6 and Xvid streams carried as mp4v).
//
// NOT hardware decode of any kind: the Arc 140T media engine has no MPEG-4 Part 2 and there is no practical GPU path, so
// this is FFmpeg 9.0.2's mpeg4 decoder (LGPL-2.1+, statically linked) on the CPU. What it adds over Apple's own
// software decoder: libavcodec decodes straight into IOSurface-backed pixel buffers (custom get_buffer2: the decoder's
// picture IS the emitted buffer, no copy), and Advanced Simple Profile (B-frames, quarter-pel, GMC, interlace), which
// Apple's decoder refuses (session create -8969 on an ASP clip, tested). Single-threaded by default (see below).
//
// Output: 'y420' (kCVPixelFormatType_420YpCbCr8Planar, video range); VideoToolbox converts for clients that ask for
// another format. Two modes, chosen at the first DecodeFrame of a session:
//  - default: one thread; every sample is answered before DecodeFrame returns with the picture that sample decoded, in
//    DECODE order (as Apple's decoders do; the client reorders by presentation time). The picture is taken from the
//    buffer libavcodec allocated while decoding the sample, not from libavcodec's delayed display-order output.
//  - frame threads, EXPERIMENTAL, off unless XEMP4V_THREADS=1 (tests only) and the first sample has
//    kVTDecodeFrame_EnableAsynchronousDecompression and _EnableTemporalProcessing: libavcodec's display-order output,
//    each picture emitted with its own sample's frame token. Off by default because VideoToolbox (26.7.3) never calls
//    a third-party decoder's FinishDelayedFrames, so the last pictures were never emitted (client hang, traced).
// Never worse than Apple's software decoder: object types other than Simple/Advanced Simple, non-rectangular shapes,
// non-4:2:0, MPEG-1/2 carried as 'mp4v' (esds objectTypeIndication != 0x20), a failing first picture, or 8 failing
// pictures in a row hand the session to Apple's MPEG-4 decoder (com.apple.videotoolbox.videodecoder.mp4v).
#include "xec.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/sysctl.h>
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>

#define PEND 64

typedef struct {
	VTVideoDecoderSession session;
	CMVideoFormatDescriptionRef fd;
	int32_t w, h;
	uint8_t *extradata; int extradata_size;
	int checked;                   // stream headers checked (profile/shape/chroma)
	AVCodecContext *cc;
	AVPacket *pkt;
	AVFrame *out;
	int threaded;                  // -1: not decided yet
	// zero-copy pool (y420, IOSurface, extended pixels to libavcodec's aligned size)
	pthread_mutex_t pool_lock;
	CVPixelBufferPoolRef pool; int pool_w, pool_h, pool_aw, pool_ah;
	// sync mode: the first picture allocated while decoding the current sample
	int in_sample; CVPixelBufferRef cur;
	// threaded mode: frame tokens without a picture yet, in decode order
	struct { VTVideoDecoderFrame f; uint64_t seq; } pend[PEND]; int npend; uint64_t seq;
	XecApple apple;
	int fails_in_row, decoded;
	uint64_t frames, dropped;
} Dec;
static Dec *dec(VTVideoDecoderRef d) { return (Dec *)CMBaseObjectGetDerivedStorage(VTVideoDecoderGetCMBaseObject(d)); }

// ---- stream checks ------------------------------------------------------------------------------------------------
typedef struct { const uint8_t *p; size_t n, bit; } Bits;
static unsigned rb(Bits *b, int k) { unsigned v = 0; while (k--) { v <<= 1; if (b->bit < b->n * 8) v |= (b->p[b->bit >> 3] >> (7 - (b->bit & 7))) & 1; b->bit++; } return v; }

// 1 ok, 0 not ours, -1 no VOL/VOS found
static int check_headers(const uint8_t *p, size_t n, char *why, size_t wn)
{
	int seen = -1;
	for (size_t i = 0; i + 4 < n; i++) {
		if (p[i] || p[i + 1] || p[i + 2] != 1) continue;
		const uint8_t c = p[i + 3];
		if (c == 0xB0 && i + 4 < n) {            // visual_object_sequence: profile_and_level_indication
			const uint8_t pl = p[i + 4];
			const int simple = pl >= 0x01 && pl <= 0x08, asp = pl >= 0xF0 && pl <= 0xF7;
			if (!simple && !asp && pl != 0 && pl != 0xFF) { snprintf(why, wn, "profile_and_level 0x%02x", pl); return 0; }
			seen = 1;
		} else if (c >= 0x20 && c <= 0x2F) {     // video_object_layer
			Bits b = { p + i + 4, n - i - 4, 0 };
			rb(&b, 1);
			const unsigned ot = rb(&b, 8), verid_present = rb(&b, 1);
			if (verid_present) rb(&b, 7);
			if (rb(&b, 4) == 15) rb(&b, 16);
			if (rb(&b, 1)) {                     // vol_control_parameters
				const unsigned chroma = rb(&b, 2);
				rb(&b, 1);
				if (rb(&b, 1)) rb(&b, 79);
				if (chroma != 1) { snprintf(why, wn, "chroma_format %u", chroma); return 0; }
			}
			const unsigned shape = rb(&b, 2);
			if (ot != 0 && ot != 1 && ot != 17) { snprintf(why, wn, "video_object_type %u", ot); return 0; }
			if (shape != 0) { snprintf(why, wn, "video_object_layer_shape %u", shape); return 0; }
			return 1;
		}
	}
	return seen;
}

// esds (ISO 14496-1 ES_Descriptor) -> objectTypeIndication + DecoderSpecificInfo
static int desc_len(const uint8_t **p, const uint8_t *e) { int l = 0; for (int k = 0; k < 4 && *p < e; k++) { uint8_t c = *(*p)++; l = (l << 7) | (c & 0x7f); if (!(c & 0x80)) break; } return l; }
static int parse_esds(const uint8_t *p, size_t n, int *oti, const uint8_t **dsi, int *dsi_len)
{
	const uint8_t *e = p + n;
	*oti = -1; *dsi = NULL; *dsi_len = 0;
	if (n < 5) return -1;
	p += 4;                                       // version + flags
	if (*p++ != 0x03) return -1;
	desc_len(&p, e);
	if (e - p < 3) return -1;
	p += 2; const uint8_t fl = *p++;
	if (fl & 0x80) p += 2;
	if (fl & 0x40) { if (p >= e) return -1; p += 1 + *p; }
	if (fl & 0x20) p += 2;
	if (p >= e || *p++ != 0x04) return -1;
	desc_len(&p, e);
	if (e - p < 13) return -1;
	*oti = p[0];
	p += 13;
	if (p < e && *p == 0x05) {
		p++;
		int l = desc_len(&p, e);
		if (l > 0 && l <= e - p) { *dsi = p; *dsi_len = l; }
	}
	return 0;
}

// ---- output buffers -------------------------------------------------------------------------------------------------
static void pb_free(void *opaque, uint8_t *data)
{
	(void)data;
	CVPixelBufferRef pb = opaque;
	CVPixelBufferUnlockBaseAddress(pb, 0);
	CVPixelBufferRelease(pb);
}

static int make_pool(Dec *s, int w, int h, int aw, int ah)
{
	if (s->pool && s->pool_w == w && s->pool_h == h && s->pool_aw == aw && s->pool_ah == ah) return 0;
	if (s->pool) CVPixelBufferPoolRelease(s->pool);
	s->pool = NULL;
	const int32_t pf = kCVPixelFormatType_420YpCbCr8Planar, a64 = 64, er = aw - w, eb = ah - h + 2;
	CFNumberRef nw = CFNumberCreate(NULL, kCFNumberSInt32Type, &w), nh = CFNumberCreate(NULL, kCFNumberSInt32Type, &h),
	            f = CFNumberCreate(NULL, kCFNumberSInt32Type, &pf), al = CFNumberCreate(NULL, kCFNumberSInt32Type, &a64),
	            ner = CFNumberCreate(NULL, kCFNumberSInt32Type, &er), neb = CFNumberCreate(NULL, kCFNumberSInt32Type, &eb);
	CFDictionaryRef io = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *k[] = { kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey,
	                    kCVPixelBufferPlaneAlignmentKey, kCVPixelBufferBytesPerRowAlignmentKey, kCVPixelBufferMetalCompatibilityKey,
	                    kCVPixelBufferExtendedPixelsRightKey, kCVPixelBufferExtendedPixelsBottomKey };
	const void *v[] = { nw, nh, f, io, al, al, kCFBooleanTrue, ner, neb };
	CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, v, 9, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CVReturn r = CVPixelBufferPoolCreate(NULL, NULL, attrs, &s->pool);
	CFRelease(attrs); CFRelease(io); CFRelease(nw); CFRelease(nh); CFRelease(f); CFRelease(al); CFRelease(ner); CFRelease(neb);
	if (r || !s->pool) { s->pool = NULL; return -1; }
	s->pool_w = w; s->pool_h = h; s->pool_aw = aw; s->pool_ah = ah;
	return 0;
}

// libavcodec's picture buffers are IOSurface-backed pixel buffers (planar 4:2:0): the decoded picture is the output
static int get_buffer2(AVCodecContext *cc, AVFrame *fr, int flags)
{
	Dec *s = cc->opaque;
	if (fr->format != AV_PIX_FMT_YUV420P) return avcodec_default_get_buffer2(cc, fr, flags);
	int aw = fr->width, ah = fr->height, la[AV_NUM_DATA_POINTERS];
	avcodec_align_dimensions2(cc, &aw, &ah, la);
	CVPixelBufferRef pb = NULL;
	pthread_mutex_lock(&s->pool_lock);
	int r = make_pool(s, fr->width, fr->height, aw, ah);
	if (!r && CVPixelBufferPoolCreatePixelBuffer(NULL, s->pool, &pb)) r = -1;
	pthread_mutex_unlock(&s->pool_lock);
	if (r || !pb) return AVERROR(ENOMEM);
	if (CVPixelBufferLockBaseAddress(pb, 0)) { CVPixelBufferRelease(pb); return AVERROR(ENOMEM); }
	for (int p = 0; p < 3; p++) {
		fr->data[p] = CVPixelBufferGetBaseAddressOfPlane(pb, p);
		fr->linesize[p] = (int)CVPixelBufferGetBytesPerRowOfPlane(pb, p);
		if (!fr->data[p] || ((uintptr_t)fr->data[p] & 63) || (la[p] && fr->linesize[p] % la[p]) || fr->linesize[p] < (p ? aw / 2 : aw)) {
			CVPixelBufferUnlockBaseAddress(pb, 0); CVPixelBufferRelease(pb);
			return AVERROR(EINVAL);
		}
	}
	fr->buf[0] = av_buffer_create(fr->data[0], (size_t)fr->linesize[0] * ah, pb_free, pb, 0);
	if (!fr->buf[0]) { CVPixelBufferUnlockBaseAddress(pb, 0); CVPixelBufferRelease(pb); return AVERROR(ENOMEM); }
	if (!s->threaded && s->in_sample && !s->cur) s->cur = CVPixelBufferRetain(pb);
	return 0;
}

static void close_codec(Dec *s) { avcodec_free_context(&s->cc); }

static int open_codec(Dec *s, int threaded)
{
	close_codec(s);
	const AVCodec *c = avcodec_find_decoder(AV_CODEC_ID_MPEG4);
	if (!c || !(s->cc = avcodec_alloc_context3(c))) return -1;
	s->cc->codec_tag = MKTAG('m', 'p', '4', 'v');
	s->cc->width = s->w; s->cc->height = s->h;
	s->cc->opaque = s;
	s->cc->get_buffer2 = get_buffer2;
	if (s->extradata_size) {
		s->cc->extradata = av_mallocz(s->extradata_size + AV_INPUT_BUFFER_PADDING_SIZE);
		if (!s->cc->extradata) { close_codec(s); return -1; }
		memcpy(s->cc->extradata, s->extradata, s->extradata_size);
		s->cc->extradata_size = s->extradata_size;
	}
	if (threaded) {
		int n = 0; size_t l = sizeof n;
		sysctlbyname("hw.ncpu", &n, &l, NULL, 0);
		s->cc->thread_type = FF_THREAD_FRAME;
		s->cc->thread_count = n > 1 ? (n > 8 ? 8 : n) : 1;
		s->cc->flags |= AV_CODEC_FLAG_COPY_OPAQUE;
	} else s->cc->thread_count = 1;
	if (avcodec_open2(s->cc, c, NULL) < 0) { close_codec(s); return -1; }
	s->threaded = threaded;
	return 0;
}

static void attach(Dec *s, CVPixelBufferRef pb, const AVFrame *f)
{
	static const CFStringRef *keys[] = { &kCVImageBufferColorPrimariesKey, &kCVImageBufferTransferFunctionKey, &kCVImageBufferYCbCrMatrixKey,
	                                     &kCVImageBufferFieldCountKey, &kCVImageBufferFieldDetailKey, &kCVImageBufferPixelAspectRatioKey,
	                                     &kCVImageBufferCleanApertureKey, &kCVImageBufferChromaLocationTopFieldKey };
	int have_matrix = 0;
	for (size_t i = 0; i < sizeof keys / sizeof keys[0]; i++) {
		CFTypeRef v = CMFormatDescriptionGetExtension(s->fd, *keys[i]);
		if (v) { CVBufferSetAttachment(pb, *keys[i], v, kCVAttachmentMode_ShouldPropagate); have_matrix |= *keys[i] == kCVImageBufferYCbCrMatrixKey; }
	}
	if (!have_matrix) {
		const int cs = f ? f->colorspace : AVCOL_SPC_UNSPECIFIED;
		CFStringRef m = cs == AVCOL_SPC_BT709 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 :
		                cs == AVCOL_SPC_BT470BG || cs == AVCOL_SPC_SMPTE170M ? kCVImageBufferYCbCrMatrix_ITU_R_601_4 :
		                s->h > 576 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4;
		CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, m, kCVAttachmentMode_ShouldPropagate);
	}
}

static int to_apple(Dec *s, const char *why)
{
	if (s->apple.d) return 0;
	int r = xec_apple_start(&s->apple, XEC_APPLE_MP4V, kCMVideoCodecType_MPEG4Video, s->session, s->fd);
	os_log(xec_log(), "xemp4v: session handed to Apple's MPEG-4 decoder (%{public}s)%{public}s", why, r ? " - NOT available" : "");
	if (!r) close_codec(s);
	return r;
}

static OSStatus StartSession(VTVideoDecoderRef d, VTVideoDecoderSession session, CMVideoFormatDescriptionRef fd)
{
	Dec *s = dec(d);
	if (CMFormatDescriptionGetMediaSubType(fd) != kCMVideoCodecType_MPEG4Video) return kVTVideoDecoderBadDataErr;
	CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fd);
	if (dim.width <= 0 || dim.height <= 0 || dim.width > 4096 || dim.height > 4096) return kVTVideoDecoderUnsupportedDataFormatErr;
	s->session = session; s->w = dim.width; s->h = dim.height;
	s->fd = (CMVideoFormatDescriptionRef)CFRetain(fd);
	CFDictionaryRef atoms = CMFormatDescriptionGetExtension(fd, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
	CFDataRef esds = atoms && CFGetTypeID(atoms) == CFDictionaryGetTypeID() ? CFDictionaryGetValue(atoms, CFSTR("esds")) : NULL;
	if (esds && CFGetTypeID(esds) == CFDataGetTypeID()) {
		int oti; const uint8_t *dsi; int dl;
		if (parse_esds(CFDataGetBytePtr(esds), CFDataGetLength(esds), &oti, &dsi, &dl) == 0) {
			if (oti != 0x20) {
				char w[48]; snprintf(w, sizeof w, "esds objectTypeIndication 0x%02x", oti);
				return to_apple(s, w) ? kVTVideoDecoderUnsupportedDataFormatErr : 0;
			}
			if (dl > 0 && (s->extradata = malloc(dl))) { memcpy(s->extradata, dsi, dl); s->extradata_size = dl; }
		}
	}
	if (getenv("XEC_TEST_HANDOVER")) return to_apple(s, "XEC_TEST_HANDOVER") ? kVTVideoDecoderUnsupportedDataFormatErr : 0;   // tests
	if (s->extradata_size) {
		char why[64] = "";
		int c = check_headers(s->extradata, s->extradata_size, why, sizeof why);
		if (c == 0) return to_apple(s, why) ? kVTVideoDecoderUnsupportedDataFormatErr : 0;
		s->checked = c == 1;
	}
	return 0;
}

static void emit(Dec *s, VTVideoDecoderFrame f, OSStatus st, CVPixelBufferRef pb, const AVFrame *meta)
{
	if (pb) { attach(s, pb, meta); s->frames++; g_xec_stats.mp4_frames++; g_xec_stats.mp4_zero_copy++; }
	else s->dropped += !st;
	if (getenv("XEC_TRACE")) os_log(xec_log(), "xemp4v: emit %p st %d pb %p npend %d", f, (int)st, pb, s->npend);
	VTDecoderSessionEmitDecodedFrame(s->session, f, st, pb ? 0 : (st ? 0 : kVTDecodeInfo_FrameDropped), pb);
}

static void pend_remove(Dec *s, int i) { memmove(&s->pend[i], &s->pend[i + 1], (size_t)(s->npend - i - 1) * sizeof s->pend[0]); s->npend--; }

// threaded mode: everything libavcodec has output so far
static void receive_all(Dec *s)
{
	for (;;) {
		int r = avcodec_receive_frame(s->cc, s->out);
		if (r < 0) break;
		VTVideoDecoderFrame tok = (VTVideoDecoderFrame)s->out->opaque;
		int i = 0;
		while (i < s->npend && s->pend[i].f != tok) i++;
		CVPixelBufferRef pb = s->out->buf[0] ? av_buffer_get_opaque(s->out->buf[0]) : NULL;
		if (i < s->npend && pb) {   // a picture whose buffer is not one of ours cannot happen with yuv420p; else drop
			pend_remove(s, i);
			emit(s, tok, 0, s->out->format == AV_PIX_FMT_YUV420P ? pb : NULL, s->out);
		}
		av_frame_unref(s->out);
	}
	// tokens far behind the newest sample get no picture any more (skipped/undecodable samples)
	while (s->npend && s->seq - s->pend[0].seq > (uint64_t)(s->cc->thread_count + 4)) { emit(s, s->pend[0].f, 0, NULL, NULL); pend_remove(s, 0); }
}

static OSStatus DecodeFrame(VTVideoDecoderRef d, VTVideoDecoderFrame frame, CMSampleBufferRef sb, VTDecodeFrameFlags flags, VTDecodeInfoFlags *info)
{
	Dec *s = dec(d);
	if (s->apple.d) { g_xec_stats.mp4_apple++; return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info); }
	if (info) *info = 0;
	CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
	size_t n = bb ? CMBlockBufferGetDataLength(bb) : 0;
	if (!n || n > (64u << 20) || av_new_packet(s->pkt, (int)n) < 0) { emit(s, frame, kVTVideoDecoderBadDataErr, NULL, NULL); return 0; }
	CMBlockBufferCopyDataBytes(bb, 0, n, s->pkt->data);
	if (!s->checked) {
		char why[64] = "";
		int c = check_headers(s->pkt->data, n, why, sizeof why);
		if (c == 0) {
			av_packet_unref(s->pkt);
			if (!to_apple(s, why)) { g_xec_stats.mp4_apple++; return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info); }
			emit(s, frame, kVTVideoDecoderUnsupportedDataFormatErr, NULL, NULL);
			return 0;
		}
		s->checked = c == 1;
	}
	if (!s->cc) {
		// Frame threads only on request (XEMP4V_THREADS=1, tests): they hold pictures back, and on macOS 26.7.3
		// VTDecompressionSessionFinishDelayedFrames never reaches a third-party decoder object (traced 2026-12-15), so
		// the held pictures were never emitted and VTDecompressionSessionWaitForAsynchronousFrames hung.
		const int want_threads = (flags & kVTDecodeFrame_EnableAsynchronousDecompression) && (flags & kVTDecodeFrame_EnableTemporalProcessing) &&
		                         getenv("XEMP4V_THREADS") && !strcmp(getenv("XEMP4V_THREADS"), "1");
		if (open_codec(s, want_threads)) {
			av_packet_unref(s->pkt);
			if (!to_apple(s, "libavcodec open")) { g_xec_stats.mp4_apple++; return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info); }
			emit(s, frame, kVTVideoDecoderUnsupportedDataFormatErr, NULL, NULL);
			return 0;
		}
	}
	int r;
	if (!s->threaded) {
		s->in_sample = 1; s->cur = NULL;
		r = avcodec_send_packet(s->cc, s->pkt);
		s->in_sample = 0;
		while (avcodec_receive_frame(s->cc, s->out) >= 0) {   // libavcodec's display-order copy of a picture already emitted
			s->decoded++;
			av_frame_unref(s->out);
		}
		CVPixelBufferRef pb = s->cur; s->cur = NULL;
		if (r < 0 && !s->decoded && !s->frames) {
			if (pb) CVPixelBufferRelease(pb);
			av_packet_unref(s->pkt);
			if (!to_apple(s, "first picture failed")) { g_xec_stats.mp4_apple++; return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info); }
		}
		s->fails_in_row = r < 0 ? s->fails_in_row + 1 : 0;
		if (s->fails_in_row >= 8 && !to_apple(s, "8 pictures failed in a row")) {
			if (pb) CVPixelBufferRelease(pb);
			av_packet_unref(s->pkt);
			g_xec_stats.mp4_apple++;
			return xec_apple_cls(&s->apple)->decodeFrame(s->apple.d, frame, sb, flags, info);
		}
		if (flags & kVTDecodeFrame_DoNotOutputFrame) emit(s, frame, 0, NULL, NULL);
		else emit(s, frame, r < 0 ? kVTVideoDecoderBadDataErr : 0, r < 0 ? NULL : pb, NULL);
		if (pb) CVPixelBufferRelease(pb);
	} else {
		if (s->npend == PEND) { emit(s, s->pend[0].f, 0, NULL, NULL); pend_remove(s, 0); }
		s->pend[s->npend].f = frame; s->pend[s->npend++].seq = ++s->seq;
		s->pkt->opaque = frame;
		r = avcodec_send_packet(s->cc, s->pkt);
		if (r < 0) {
			int i = 0;
			while (i < s->npend && s->pend[i].f != frame) i++;
			if (i < s->npend) { pend_remove(s, i); emit(s, frame, kVTVideoDecoderBadDataErr, NULL, NULL); }
		}
		receive_all(s);
		if (info) *info = kVTDecodeInfo_Asynchronous;
	}
	av_packet_unref(s->pkt);
	return 0;
}

static OSStatus FinishDelayedFrames(VTVideoDecoderRef d)
{
	Dec *s = dec(d);
	if (getenv("XEC_TRACE")) os_log(xec_log(), "xemp4v: FinishDelayedFrames threaded %d npend %d", s->threaded, s->npend);
	if (s->apple.d) return xec_apple_cls(&s->apple)->finishDelayedFrames ? xec_apple_cls(&s->apple)->finishDelayedFrames(s->apple.d) : 0;
	if (!s->cc || !s->threaded) return 0;        // sync mode holds nothing back
	avcodec_send_packet(s->cc, NULL);
	receive_all(s);
	while (s->npend) { emit(s, s->pend[0].f, 0, NULL, NULL); pend_remove(s, 0); }
	avcodec_flush_buffers(s->cc);                // out of draining mode; the next picture should be a key frame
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
	if (s->frames || s->dropped)
		os_log(xec_log(), "xemp4v: session %dx%d done: %llu pictures (zero-copy IOSurface, %{public}s), %llu dropped", s->w, s->h,
		       (unsigned long long)s->frames, s->threaded ? "frame threads" : "1 thread, decode order", (unsigned long long)s->dropped);
	close_codec(s);
	av_packet_free(&s->pkt); av_frame_free(&s->out);
	if (s->cur) CVPixelBufferRelease(s->cur);
	if (s->pool) CVPixelBufferPoolRelease(s->pool);
	pthread_mutex_destroy(&s->pool_lock);
	free(s->extradata);
	if (s->apple.d) CFRelease(s->apple.d);
	if (s->fd) CFRelease(s->fd);
}
static CFStringRef CopyDebugDescription(CMBaseObjectRef o) { return CFStringCreateWithFormat(NULL, NULL, CFSTR("<XeMP4V libavcodec decoder %p>"), o); }
static OSStatus CopyProperty(CMBaseObjectRef o, CFStringRef key, CFAllocatorRef a, void *out)
{
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	if (s->apple.d) return xec_apple_base(&s->apple)->copyProperty ? xec_apple_base(&s->apple)->copyProperty(VTVideoDecoderGetCMBaseObject(s->apple.d), key, a, out) : kVTPropertyNotSupportedErr;
	if (CFEqual(key, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder)) { *(CFBooleanRef *)out = kCFBooleanTrue; return 0; }
	return kVTPropertyNotSupportedErr;
}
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
	return s->fd && CFEqual(fd, s->fd);          // same headers only (a new esds needs a new decoder)
}

static const struct __attribute__((aligned(8))) { uint32_t pad; CMBaseClass c; } kBase = { 0, { 1, sizeof(Dec), NULL, Invalidate, Finalize,
    CopyDebugDescription, CopyProperty, NULL, NULL, NULL } };
static const struct __attribute__((aligned(8))) { uint32_t pad; VTVideoDecoderClass c; } kDecC = { 0, { 1, StartSession, DecodeFrame,
    CopySupportedPropertyDictionary, SetProperties, CopySerializableProperties, CanAcceptFormatDescription, FinishDelayedFrames, { 0 } } };
static const VTVideoDecoderVTable kVT = { 0, &kBase.c, &kDecC.c };

__attribute__((visibility("default"))) OSStatus XeMp4vDec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out)
{
	if (!out) return kVTParameterErr;
	if (c != kCMVideoCodecType_MPEG4Video) return kVTCouldNotFindVideoDecoderErr;
	if (getenv("XEMP4V_OFF") || getenv("XECOMPUTE_OFF")) return kVTCouldNotFindVideoDecoderErr;
	xec_av_log_init();
	CMBaseObjectRef o = NULL;
	OSStatus r = CMDerivedObjectCreate(a, &kVT, VTVideoDecoderGetClassID(), &o);
	if (r || !o) return r ? r : kVTAllocationFailedErr;
	Dec *s = CMBaseObjectGetDerivedStorage(o);
	memset(s, 0, sizeof *s);
	pthread_mutex_init(&s->pool_lock, NULL);
	s->threaded = -1;
	s->pkt = av_packet_alloc(); s->out = av_frame_alloc();
	if (!s->pkt || !s->out) { CFRelease(o); return kVTAllocationFailedErr; }
	*out = (VTVideoDecoderRef)o;
	return 0;
}

__attribute__((visibility("default"))) int XeMp4v_Register(int force)
{
	static int done = -1;
	if (done >= 0) return done;
	done = 0;
	if (getenv("XEMP4V_OFF") || getenv("XECOMPUTE_OFF")) return 0;
	if (!force && !xec_flag_ok(XEC_FLAG_MP4V)) return 0;
	const FourCharCode codecs[] = { kCMVideoCodecType_MPEG4Video };
	done = xec_register(codecs, 1, CFSTR("io.hackintosh.xevtcompute.mp4v"), XeMp4vDec_CreateInstance);
	os_log(xec_log(), "xemp4v: registered %d MPEG-4 Part 2 decoder in pid %d", done, getpid());
	return done;
}
