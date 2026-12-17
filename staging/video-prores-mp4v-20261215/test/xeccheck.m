// SPDX-License-Identifier: MIT
// xeccheck: in-process test of libxevtcompute.dylib against Apple's own (software) decoder, through VideoToolbox.
//   xeccheck <lib.dylib> <clip.mov|clip.mp4> [pixfmt] [async]
//     - reads the clip's compressed samples (AVAssetReader passthrough)
//     - decodes them with Apple's decoder (EnableHardwareAcceleratedVideoDecoder = false) and with ours (registered in
//       this process with VTIsHardwareAccelerated; session with RequireHardwareAcceleratedVideoDecoder = true)
//     - both asked for the same pixel format (default: x422 for ProRes 422, y416 for 4444, y420 for mp4v)
//     - compares every frame (matched by presentation time): per-plane PSNR, max |diff|, bit-exact count
//   'async' = kVTDecodeFrame_EnableAsynchronousDecompression | _EnableTemporalProcessing (mp4v: frame-thread mode)
//   Exit 0 if every frame decoded on both and min PSNR >= XECCHECK_MIN_PSNR (default 40 dB).
//   The library is used only in this process; with XEPRORES_CPU=1 the ProRes decoder stays on the CPU.
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <libavcodec/avcodec.h>
#include <math.h>
#include <sys/resource.h>
static double cpu_s(void) { struct rusage u; getrusage(RUSAGE_SELF, &u); return u.ru_utime.tv_sec + u.ru_stime.tv_sec + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6; }
typedef struct { uint64_t pr_gpu, pr_cpu, pr_apple, mp4_frames, mp4_zero_copy, mp4_apple; int gpu_fails; } XecStats;

static NSMutableDictionary *run(CMFormatDescriptionRef fd, NSArray *samples, int ours, OSType pf, BOOL async, double *secs, BOOL *hw, OSType *gotpf, double *cpu) {
  // ours: 0 = Apple's software decoder (EnableHardwareAcceleratedVideoDecoder = false), 1 = hardware required, 2 = no
  // specification (what an ordinary app gets: VideoToolbox's default)
  NSDictionary *spec = ours == 1 ? @{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES}
                     : ours == 2 ? nil : @{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @NO};
  NSDictionary *dst = @{(id)kCVPixelBufferPixelFormatTypeKey: @(pf), (id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
  VTDecompressionSessionRef s = NULL;
  OSStatus st = VTDecompressionSessionCreate(NULL, fd, (__bridge CFDictionaryRef)spec, (__bridge CFDictionaryRef)dst, NULL, &s);
  if (st) { printf("  %s: session create %d\n", ours ? "ours" : "apple", (int)st); return nil; }
  CFBooleanRef h = NULL;
  VTSessionCopyProperty(s, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &h);
  *hw = h == kCFBooleanTrue;
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  __block int errs = 0;
  NSDate *t0 = [NSDate date]; double c0 = cpu_s();
  VTDecodeFrameFlags fl = async ? (kVTDecodeFrame_EnableAsynchronousDecompression | kVTDecodeFrame_EnableTemporalProcessing) : 0;
  for (id o in samples) {
    CMSampleBufferRef sb = (__bridge CMSampleBufferRef)o;
    st = VTDecompressionSessionDecodeFrameWithOutputHandler(s, sb, fl, NULL, ^(OSStatus e, VTDecodeInfoFlags f, CVImageBufferRef img, CMTime pts, CMTime d) {
      if (e) { errs++; return; }
      if (!img) return;
      @synchronized (out) { out[@(CMTimeGetSeconds(pts))] = (__bridge id)img; }
    });
    if (st) errs++;
  }
  VTDecompressionSessionFinishDelayedFrames(s);
  VTDecompressionSessionWaitForAsynchronousFrames(s);
  *secs = -[t0 timeIntervalSinceNow]; *cpu = cpu_s() - c0;
  VTDecompressionSessionInvalidate(s); CFRelease(s);
  if (errs) printf("  %s: %d decode errors\n", ours ? "ours" : "apple", errs);
  if (out.count) *gotpf = CVPixelBufferGetPixelFormatType((__bridge CVPixelBufferRef)out.allValues.firstObject);
  return out;
}


// XECCHECK_REF=ffmpeg (mp4v): reference = FFmpeg's own mpeg4 decoder (the test build, plain software, display order),
// for streams Apple's decoder refuses (Advanced Simple Profile). Frames keyed by presentation time like the VT runs.
static NSMutableDictionary *ffref(CMFormatDescriptionRef fd, NSArray *samples) {
  const AVCodec *c = avcodec_find_decoder(AV_CODEC_ID_MPEG4);
  AVCodecContext *cc = avcodec_alloc_context3(c);
  CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fd);
  cc->width = dim.width; cc->height = dim.height; cc->thread_count = 1;
  NSDictionary *atoms = (__bridge NSDictionary *)CMFormatDescriptionGetExtension(fd, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
  NSData *e = atoms[@"esds"];
  if (e) {   // DecoderSpecificInfo = bytes after the 0x05 tag + length that follows the 13-byte DecoderConfigDescriptor
    const uint8_t *b = e.bytes; size_t n = e.length;
    for (size_t i = 4; i + 1 < n; i++) if (b[i] == 0x05 && i > 20) {
      size_t j = i + 1, l = 0; for (int k = 0; k < 4 && j < n; k++) { l = (l << 7) | (b[j] & 0x7f); if (!(b[j++] & 0x80)) break; }
      if (l && j + l <= n) { cc->extradata = av_mallocz(l + AV_INPUT_BUFFER_PADDING_SIZE); memcpy(cc->extradata, b + j, l); cc->extradata_size = (int)l; }
      break;
    }
  }
  avcodec_open2(cc, c, NULL);
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  AVPacket *pk = av_packet_alloc(); AVFrame *f = av_frame_alloc();
  for (NSUInteger i = 0; i <= samples.count; i++) {
    if (i < samples.count) {
      CMSampleBufferRef sb = (__bridge CMSampleBufferRef)samples[i];
      CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb); size_t n = CMBlockBufferGetDataLength(bb);
      av_new_packet(pk, (int)n); CMBlockBufferCopyDataBytes(bb, 0, n, pk->data);
      pk->pts = llround(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb)) * 1e6);
      avcodec_send_packet(cc, pk); av_packet_unref(pk);
    } else avcodec_send_packet(cc, NULL);
    while (avcodec_receive_frame(cc, f) >= 0) {
      CVPixelBufferRef pb = NULL;
      CVPixelBufferCreate(NULL, f->width, f->height, kCVPixelFormatType_420YpCbCr8Planar, NULL, &pb);
      CVPixelBufferLockBaseAddress(pb, 0);
      for (int p = 0; p < 3; p++) for (int y = 0; y < (p ? (f->height + 1) / 2 : f->height); y++)
        memcpy((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, p) + y * CVPixelBufferGetBytesPerRowOfPlane(pb, p), f->data[p] + y * f->linesize[p], p ? (f->width + 1) / 2 : f->width);
      CVPixelBufferUnlockBaseAddress(pb, 0);
      out[@(f->pts / 1e6)] = (__bridge_transfer id)pb;
      av_frame_unref(f);
    }
  }
  avcodec_free_context(&cc); av_packet_free(&pk); av_frame_free(&f);
  return out;
}

typedef struct { double se; long n; int maxd; } Acc;
static void cmp_plane(const uint8_t *a, size_t ra, const uint8_t *b, size_t rb, int w, int h, int bps, Acc *c) {
  for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
    int va = bps == 2 ? ((const uint16_t *)(a + y * ra))[x] : a[y * ra + x], vb = bps == 2 ? ((const uint16_t *)(b + y * rb))[x] : b[y * rb + x];
    int d = abs(va - vb); c->se += (double)d * d; c->n++; if (d > c->maxd) c->maxd = d;
  }
}
static double psnr(const Acc *c, double peak) { return c->se == 0 ? 999 : 10 * log10(peak * peak * c->n / c->se); }

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 3) { fprintf(stderr, "usage: xeccheck lib.dylib clip [pixfmt] [async]\n"); return 2; }
    AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(argv[2])] options:nil];
    AVAssetTrack *t = [as tracksWithMediaType:AVMediaTypeVideo].firstObject;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:as error:nil];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
    [r addOutput:o]; [r startReading];
    NSMutableArray *samples = [NSMutableArray array]; CMFormatDescriptionRef fd = NULL;
    for (CMSampleBufferRef sb; (sb = [o copyNextSampleBuffer]); CFRelease(sb))
      if (CMSampleBufferGetNumSamples(sb) && CMSampleBufferGetDataBuffer(sb)) { if (!fd) fd = CMSampleBufferGetFormatDescription(sb); [samples addObject:(__bridge id)sb]; }
    if (!fd) { printf("no samples\n"); return 1; }
    FourCharCode c = CMFormatDescriptionGetMediaSubType(fd);
    CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fd);
    OSType pf = c == 'mp4v' ? kCVPixelFormatType_420YpCbCr8Planar : (c == 'ap4h' || c == 'ap4x') ? kCVPixelFormatType_4444AYpCbCr16 : kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange;
    if (argc > 3 && strlen(argv[3]) == 4) pf = CFSwapInt32BigToHost(*(uint32_t *)argv[3]);
    BOOL async = argc > 4 && !strcmp(argv[4], "async");
    printf("%s: '%.4s' %dx%d, %lu samples, compare as '%.4s'%s\n", argv[2], (char *)&(uint32_t){ CFSwapInt32HostToBig(c) }, dim.width, dim.height,
           (unsigned long)samples.count, (char *)&(uint32_t){ CFSwapInt32HostToBig(pf) }, async ? ", async+temporal" : "");
    printf("  VTIsHardwareDecodeSupported('%.4s') before registration: %s\n", (char *)&(uint32_t){ CFSwapInt32HostToBig(c) }, VTIsHardwareDecodeSupported(c) ? "YES" : "no");
    // XECCHECK_SYSTEM=require|default: test what the INSTALLED system does (out-of-process, VTDecoderXPCService); the
    // decoder under test is whatever VideoToolbox picks. Reference: FFmpeg (mp4v) or Apple's ProRes decoder object run
    // in this process through the library's hand-over (XEC_TEST_HANDOVER), since with enable-vt-prores-swslots even
    // Apple's software slot is served by the library out of process.
    // XECCHECK_METAL=1: create a Metal device first, as every real player app does. XeMTLDriver then loads the installed
    // libintelxeav1dec, whose chain attaches libxevtcompute in this process (in-process registration, flags permitting).
    if (getenv("XECCHECK_METAL")) {
      void *m = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW);
      void *(*mk)(void) = m ? (void *(*)(void))dlsym(m, "MTLCreateSystemDefaultDevice") : NULL;
      printf("  Metal device: %s\n", mk && mk() ? "created" : "NONE");
      usleep(1500000);   // the chain attaches on a dispatch queue
    }
    const char *sysm = getenv("XECCHECK_SYSTEM");
    int bmode = sysm ? (!strcmp(sysm, "require") ? 1 : 2) : 1;
    double ta = 0, tb = 0, ca = 0, cb = 0; BOOL hwa = NO, hwb = NO; OSType pfa = 0, pfb = 0;
    NSMutableDictionary *A = nil, *B = nil;
    if (sysm) {
      printf("  SYSTEM mode (%s): the decoder is whatever this installed system gives a plain process\n", bmode == 1 ? "hardware required" : "no specification");
      B = run(fd, samples, bmode, pf, async, &tb, &hwb, &pfb, &cb);
    }
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }
    int (*reg)(int) = dlsym(h, c == 'mp4v' ? "XeMp4v_Register" : "XeProRes_Register");
    void (*stats)(XecStats *) = dlsym(h, "XeCompute_Stats");
    const char *refk = getenv("XECCHECK_REF");
    BOOL useff = (sysm || (refk && !strcmp(refk, "ffmpeg"))) && c == 'mp4v';
    if (sysm && !useff) setenv("XEC_TEST_HANDOVER", "1", 1);   // reference = Apple's decoder, in this process
    if (!sysm || !useff) {
      printf("  registered %d\n", reg(1));
      printf("  VTIsHardwareDecodeSupported('%.4s') after registration (in-process): %s\n", (char *)&(uint32_t){ CFSwapInt32HostToBig(c) }, VTIsHardwareDecodeSupported(c) ? "YES" : "no");
    }
    if (useff) { A = ffref(fd, samples); ta = 1; pfa = kCVPixelFormatType_420YpCbCr8Planar; printf("  reference: FFmpeg's own mpeg4 decoder (test build), not Apple's\n"); }
    else A = run(fd, samples, sysm ? 1 : 0, pf, async, &ta, &hwa, &pfa, &ca);
    if (sysm && !useff) printf("  reference: Apple's ProRes decoder in this process (hand-over)\n");
    if (!sysm) B = run(fd, samples, 1, pf, async, &tb, &hwb, &pfb, &cb);
    printf("  CPU time per frame in this process (Apple's decoder runs in VTDecoderXPCService, not counted): apple %.2f ms, ours %.2f ms\n", ca * 1e3 / A.count, cb * 1e3 / (B.count ? B.count : 1));
    if (useff && A.count == B.count) {   // libavcodec's own output is in display order: pair by display index
      NSArray *ka = [A.allKeys sortedArrayUsingSelector:@selector(compare:)], *kb = [B.allKeys sortedArrayUsingSelector:@selector(compare:)];
      NSMutableDictionary *R = [NSMutableDictionary dictionary];
      for (NSUInteger i = 0; i < ka.count; i++) R[kb[i]] = A[ka[i]];
      A = R;
    }
    XecStats st = { 0 }; if (stats) stats(&st);
    printf("  apple: %lu frames %.1f fps HW=%s '%.4s' | ours: %lu frames %.1f fps HW=%s '%.4s'\n", (unsigned long)A.count, A.count / ta, hwa ? "YES" : "no",
           (char *)&(uint32_t){ CFSwapInt32HostToBig(pfa) }, (unsigned long)B.count, B.count / tb, hwb ? "YES" : "no", (char *)&(uint32_t){ CFSwapInt32HostToBig(pfb) });
    printf("  ours by path: prores GPU %llu CPU %llu Apple %llu, mp4v %llu (zero-copy %llu) Apple %llu, GPU failures %d\n", st.pr_gpu, st.pr_cpu, st.pr_apple,
           st.mp4_frames, st.mp4_zero_copy, st.mp4_apple, st.gpu_fails);
    double minp = 999, minpa = 999; int exact = 0, n = 0, maxd = 0;
    double want = getenv("XECCHECK_MIN_PSNR") ? atof(getenv("XECCHECK_MIN_PSNR")) : 40;
    for (NSNumber *k in [A.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      CVPixelBufferRef a = (__bridge CVPixelBufferRef)A[k], b = (__bridge CVPixelBufferRef)B[k];
      if (!b) { printf("  frame %.3f: missing in ours\n", k.doubleValue); minp = 0; continue; }
      CVPixelBufferLockBaseAddress(a, kCVPixelBufferLock_ReadOnly); CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
      int w = (int)CVPixelBufferGetWidth(a), hh = (int)CVPixelBufferGetHeight(a);
      Acc acc[4] = { 0 }; int np = 0; double peak = 255;
      OSType f = CVPixelBufferGetPixelFormatType(a);
      if (f == kCVPixelFormatType_4444AYpCbCr16) {   // A Y Cb Cr interleaved: compare per component
        np = 4; peak = 65535;
        for (int y = 0; y < hh; y++) for (int x = 0; x < w; x++) for (int q = 0; q < 4; q++) {
          int va = ((uint16_t *)((uint8_t *)CVPixelBufferGetBaseAddress(a) + y * CVPixelBufferGetBytesPerRow(a)))[4 * x + q];
          int vb = ((uint16_t *)((uint8_t *)CVPixelBufferGetBaseAddress(b) + y * CVPixelBufferGetBytesPerRow(b)))[4 * x + q];
          int d = abs(va - vb); acc[q].se += (double)d * d; acc[q].n++; if (d > acc[q].maxd) acc[q].maxd = d;
        }
      } else if (CVPixelBufferIsPlanar(a)) {
        np = (int)CVPixelBufferGetPlaneCount(a);
        int bps = (f == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange || f == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) ? 2 : 1;
        peak = bps == 2 ? 65535 : 255;
        for (int p = 0; p < np; p++) {
          int pw = (int)CVPixelBufferGetWidthOfPlane(a, p) * (np == 2 && p == 1 ? 2 : 1), ph = (int)CVPixelBufferGetHeightOfPlane(a, p);
          cmp_plane(CVPixelBufferGetBaseAddressOfPlane(a, p), CVPixelBufferGetBytesPerRowOfPlane(a, p), CVPixelBufferGetBaseAddressOfPlane(b, p),
                    CVPixelBufferGetBytesPerRowOfPlane(b, p), pw, ph, bps, &acc[p]);
        }
      } else { np = 1; cmp_plane(CVPixelBufferGetBaseAddress(a), CVPixelBufferGetBytesPerRow(a), CVPixelBufferGetBaseAddress(b), CVPixelBufferGetBytesPerRow(b), w * 4, hh, 1, &acc[0]); }
      CVPixelBufferUnlockBaseAddress(a, kCVPixelBufferLock_ReadOnly); CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
      int ex = 1; double fp = 999;
      for (int p = 0; p < np; p++) {
        double q = psnr(&acc[p], peak);
        if (f == kCVPixelFormatType_4444AYpCbCr16 && p == 0) { if (q < minpa) minpa = q; } else if (q < fp) fp = q;
        ex &= acc[p].se == 0; if (acc[p].maxd > maxd) maxd = acc[p].maxd;
      }
      if (fp < minp) minp = fp;
      exact += ex; n++;
      if (getenv("XECCHECK_VERBOSE") || n == 1) {
        printf("  frame %.3f:", k.doubleValue);
        for (int p = 0; p < np; p++) printf(" p%d %.2f dB max %d", p, psnr(&acc[p], peak), acc[p].maxd);
        printf("\n");
      }
    }
    BOOL want_hw = !getenv("XECCHECK_EXPECT_SW");
    BOOL ok = n == (int)samples.count && B.count == A.count && minp >= want && hwb == want_hw;
    printf("  RESULT %s: %d/%lu frames compared, bit-exact %d, min PSNR %.2f dB (Y'CbCr)%s, max |diff| %d (%s units)\n", ok ? "PASS" : "FAIL",
           n, (unsigned long)samples.count, exact, minp, minpa < 999 ? [NSString stringWithFormat:@", alpha %.2f dB", minpa].UTF8String : "", maxd,
           pf == kCVPixelFormatType_420YpCbCr8Planar ? "8-bit" : "16-bit");
    return ok ? 0 : 1;
  }
}
