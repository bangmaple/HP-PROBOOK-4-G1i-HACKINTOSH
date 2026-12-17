// SPDX-License-Identifier: MIT
// ffclip <out.mov> <kind> [WxH] [frames]: test clips encoded with FFmpeg 9.0.2's libavcodec (test build, static) and
// written by AVAssetWriter in passthrough, so Apple's demuxer/decoders read them like any QuickTime file.
//   kind: mp4v-sp      MPEG-4 Part 2 Simple profile (I/P), VOL in esds (global header)
//         mp4v-asp     Advanced Simple: 2 B-frames, quarter-pel, 4MV, esds
//         mp4v-inband  ASP with B-frames, no esds: VOL/VOS only in-band in the first sample (Xvid/DivX-in-AVI style)
//         mp4v-il      ASP, interlaced DCT + interlaced ME, B-frames
//         prores-il    ProRes 422 HQ (apch) interlaced, top field first (prores_ks)
#import <AVFoundation/AVFoundation.h>
#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>
static uint32_t rng = 777;
static inline uint32_t rnd(void) { rng = rng * 1664525u + 1013904223u; return rng >> 8; }
static void fill(AVFrame *f, int i, int w, int h, int bits) {
  const int sh = bits - 8;
  int cx = w / 4 + i * w / 64, cy = h / 2 + (i % 7) * 3, r2 = (h / 5) * (h / 5);
  for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
    int v = 16 + (x * 200 / w + y * 19 / h + i * 3) % 220, dx = x - cx, dy = y - cy;
    if (dx * dx + dy * dy < r2) v = 200 - (i % 50);
    if (x > w * 3 / 4 && ((x / 4 + y / 4 + i) & 1)) v = 40;
    v += (int)(rnd() % 9) - 4; v = v < 16 ? 16 : v > 235 ? 235 : v;
    if (bits > 8) ((uint16_t *)(f->data[0] + y * f->linesize[0]))[x] = (uint16_t)(v << sh); else f->data[0][y * f->linesize[0] + x] = (uint8_t)v;
  }
  const int cw = f->format == AV_PIX_FMT_YUV420P ? (w + 1) / 2 : (w + 1) / 2, ch = f->format == AV_PIX_FMT_YUV420P ? (h + 1) / 2 : h;
  for (int p = 1; p < 3; p++) for (int y = 0; y < ch; y++) for (int x = 0; x < cw; x++) {
    int v = 128 + (p == 1 ? (x * 60 / cw - 30) : (y * 60 / ch - 30)) + (int)((i * 2) % 21) - 10;
    if (bits > 8) ((uint16_t *)(f->data[p] + y * f->linesize[p]))[x] = (uint16_t)(v << sh); else f->data[p][y * f->linesize[p] + x] = (uint8_t)v;
  }
}
static void put_len(NSMutableData *d, uint32_t n) { uint8_t b[4] = { 0x80 | ((n >> 21) & 0x7f), 0x80 | ((n >> 14) & 0x7f), 0x80 | ((n >> 7) & 0x7f), n & 0x7f }; [d appendBytes:b length:4]; }
static NSData *esds(const uint8_t *dsi, int n) {   // ISO 14496-1 ES_Descriptor in an esds payload (version/flags first)
  NSMutableData *dcd = [NSMutableData data];
  uint8_t h[13] = { 0x20, 0x11, 0, 0x10, 0, 0, 0x4c, 0x4b, 0x40, 0, 0x4c, 0x4b, 0x40 };   // MPEG-4 Visual, visual stream
  [dcd appendBytes:h length:13];
  uint8_t t5 = 5; [dcd appendBytes:&t5 length:1]; put_len(dcd, n); [dcd appendBytes:dsi length:n];
  NSMutableData *es = [NSMutableData data];
  uint8_t esh[3] = { 0, 1, 0 }; [es appendBytes:esh length:3];
  uint8_t t4 = 4; [es appendBytes:&t4 length:1]; put_len(es, (uint32_t)dcd.length); [es appendData:dcd];
  uint8_t sl[3] = { 6, 1, 2 }; [es appendBytes:sl length:1]; put_len(es, 1); [es appendBytes:sl + 2 length:1];
  NSMutableData *out = [NSMutableData dataWithLength:4];
  uint8_t t3 = 3; [out appendBytes:&t3 length:1]; put_len(out, (uint32_t)es.length); [out appendData:es];
  return out;
}
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 3) { fprintf(stderr, "usage: ffclip out.mov mp4v-sp|mp4v-asp|mp4v-inband|mp4v-il|prores-il [WxH] [frames]\n"); return 2; }
    int w = 720, h = 576, n = 60; if (argc > 3) sscanf(argv[3], "%dx%d", &w, &h); if (argc > 4) n = atoi(argv[4]);
    const char *k = argv[2]; int prores = !strcmp(k, "prores-il"), inband = !strcmp(k, "mp4v-inband"), il = !strcmp(k, "mp4v-il") || prores;
    const AVCodec *c = avcodec_find_encoder_by_name(prores ? "prores_ks" : "mpeg4");
    AVCodecContext *cc = avcodec_alloc_context3(c);
    cc->width = w; cc->height = h; cc->time_base = (AVRational){ 1, 25 }; cc->framerate = (AVRational){ 25, 1 };
    cc->pix_fmt = prores ? AV_PIX_FMT_YUV422P10 : AV_PIX_FMT_YUV420P;
    if (prores) { cc->profile = 3; cc->flags |= AV_CODEC_FLAG_INTERLACED_DCT; cc->field_order = AV_FIELD_TT; }
    else {
      cc->bit_rate = (int64_t)w * h * 25 / 4; cc->gop_size = 25;
      if (strcmp(k, "mp4v-sp")) { cc->max_b_frames = 2; cc->flags |= AV_CODEC_FLAG_QPEL | AV_CODEC_FLAG_4MV; }
      if (il) cc->flags |= AV_CODEC_FLAG_INTERLACED_DCT | AV_CODEC_FLAG_INTERLACED_ME;
      if (!inband) cc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    }
    if (avcodec_open2(cc, c, NULL) < 0) { fprintf(stderr, "encoder open failed\n"); return 1; }
    NSDictionary *ext = nil;
    if (prores) ext = @{(id)kCMFormatDescriptionExtension_FieldCount: @2, (id)kCMFormatDescriptionExtension_FieldDetail: (id)kCMFormatDescriptionFieldDetail_TemporalTopFirst};
    else if (cc->extradata_size) ext = @{(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: @{@"esds": esds(cc->extradata, cc->extradata_size)}};
    CMVideoFormatDescriptionRef fd = NULL;
    CMVideoFormatDescriptionCreate(NULL, prores ? 'apch' : kCMVideoCodecType_MPEG4Video, w, h, (__bridge CFDictionaryRef)ext, &fd);
    NSURL *u = [NSURL fileURLWithPath:@(argv[1])]; [[NSFileManager defaultManager] removeItemAtURL:u error:nil];
    AVAssetWriter *wr = [AVAssetWriter assetWriterWithURL:u fileType:AVFileTypeQuickTimeMovie error:nil];
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:nil sourceFormatHint:fd];
    [wr addInput:in]; [wr startWriting]; [wr startSessionAtSourceTime:kCMTimeZero];
    AVFrame *f = av_frame_alloc(); f->format = cc->pix_fmt; f->width = w; f->height = h; av_frame_get_buffer(f, 0);
    AVPacket *p = av_packet_alloc(); int written = 0;
    for (int i = 0; i <= n; i++) {
      if (i < n) { av_frame_make_writable(f); fill(f, i, w, h, prores ? 10 : 8); f->pts = i; if (il) f->flags |= AV_FRAME_FLAG_INTERLACED | AV_FRAME_FLAG_TOP_FIELD_FIRST; }
      avcodec_send_frame(cc, i < n ? f : NULL);
      while (avcodec_receive_packet(cc, p) >= 0) {
        CMBlockBufferRef bb = NULL; CMBlockBufferCreateWithMemoryBlock(NULL, NULL, p->size, NULL, NULL, 0, p->size, kCMBlockBufferAssureMemoryNowFlag, &bb);
        CMBlockBufferReplaceDataBytes(p->data, bb, 0, p->size);
        int64_t dts = p->dts == AV_NOPTS_VALUE ? p->pts : p->dts;
        CMSampleTimingInfo ti = { CMTimeMake(1, 25), CMTimeMake(p->pts + 2, 25), CMTimeMake(dts + 2, 25) };   // +2: dts >= 0
        size_t sz = p->size; CMSampleBufferRef sb = NULL;
        CMSampleBufferCreateReady(NULL, bb, fd, 1, 1, &ti, 1, &sz, &sb);
        if (!(p->flags & AV_PKT_FLAG_KEY)) {
          CFArrayRef att = CMSampleBufferGetSampleAttachmentsArray(sb, true);
          CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(att, 0), kCMSampleAttachmentKey_NotSync, kCFBooleanTrue);
        }
        while (!in.readyForMoreMediaData) usleep(1000);
        if (![in appendSampleBuffer:sb]) fprintf(stderr, "append failed: %s\n", wr.error.description.UTF8String);
        CFRelease(sb); CFRelease(bb); av_packet_unref(p); written++;
      }
    }
    [in markAsFinished]; dispatch_semaphore_t s = dispatch_semaphore_create(0);
    [wr finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(s); }]; dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    printf("%s: %s %dx%d %d samples%s, status %ld %s\n", argv[1], k, w, h, written, cc->extradata_size ? " (esds)" : "", (long)wr.status, wr.error ? wr.error.description.UTF8String : "");
    return wr.status == AVAssetWriterStatusCompleted ? 0 : 1;
  }
}
