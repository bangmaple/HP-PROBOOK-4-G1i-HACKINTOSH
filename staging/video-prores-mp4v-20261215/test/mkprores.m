// SPDX-License-Identifier: MIT
// mkprores <out.mov> <apcn|apch|apcs|apco|ap4h|ap4x> [WxH] [frames] [alpha]: synthetic ProRes clip from Apple's own
// ProRes encoder (AVAssetWriter). Content: gradients, moving discs, fine detail and deterministic noise (camera-like), so
// the clip exercises every quantiser range; 'alpha' gives ap4h/ap4x a varying alpha channel.
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
static uint32_t rng = 12345;
static inline uint32_t rnd(void) { rng = rng * 1664525u + 1013904223u; return rng >> 8; }
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 3) { fprintf(stderr, "usage: mkprores out.mov apcn|apch|apcs|apco|ap4h|ap4x [WxH] [frames] [alpha]\n"); return 2; }
    int w = 1920, h = 1080, n = 24; if (argc > 3) sscanf(argv[3], "%dx%d", &w, &h); if (argc > 4) n = atoi(argv[4]);
    int alpha = argc > 5 && !strcmp(argv[5], "alpha");
    NSString *codec = @(argv[2]);
    NSURL *u = [NSURL fileURLWithPath:@(argv[1])]; [[NSFileManager defaultManager] removeItemAtURL:u error:nil];
    NSError *e = nil; AVAssetWriter *wr = [AVAssetWriter assetWriterWithURL:u fileType:AVFileTypeQuickTimeMovie error:&e];
    NSDictionary *vs = @{AVVideoCodecKey: codec, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h)};
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:vs];
    AVAssetWriterInputPixelBufferAdaptor *ad = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in
      sourcePixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(w),
                                    (id)kCVPixelBufferHeightKey: @(h), (id)kCVPixelBufferIOSurfacePropertiesKey: @{}}];
    if (![wr canAddInput:in]) { fprintf(stderr, "cannot add input for %s\n", argv[2]); return 1; }
    [wr addInput:in]; [wr startWriting]; [wr startSessionAtSourceTime:kCMTimeZero];
    for (int i = 0; i < n; i++) {
      while (!in.readyForMoreMediaData) usleep(1000);
      CVPixelBufferRef pb = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, ad.pixelBufferPool, &pb);
      if (!pb) { fprintf(stderr, "no pixel buffer (writer status %ld %s)\n", (long)wr.status, wr.error.description.UTF8String); return 1; }
      CVPixelBufferLockBaseAddress(pb, 0);
      uint8_t *b = CVPixelBufferGetBaseAddress(pb); size_t rb = CVPixelBufferGetBytesPerRow(pb);
      int cx = w / 4 + i * w / (2 * n), cy = h / 2, r2 = (h / 5) * (h / 5);
      for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        uint8_t *p = b + y * rb + x * 4;
        int R = x * 255 / w, G = y * 255 / h, B = ((x + y + i * 9) & 255);
        if ((x / 8 + y / 8) % 2 && x > w * 3 / 4) R = G = B = (x ^ y) & 1 ? 235 : 20;          // fine detail
        int dx = x - cx, dy = y - cy;
        if (dx * dx + dy * dy < r2) { R = 230; G = 40 + (i * 5) % 100; B = 60; }                  // moving disc
        int nz = (int)(rnd() % 17) - 8;                                                       // sensor noise
        R += nz; G += nz; B += nz;
        p[0] = (uint8_t)(B < 0 ? 0 : B > 255 ? 255 : B); p[1] = (uint8_t)(G < 0 ? 0 : G > 255 ? 255 : G);
        p[2] = (uint8_t)(R < 0 ? 0 : R > 255 ? 255 : R);
        p[3] = alpha ? (uint8_t)((x * 255 / w + i * 11) & 255) : 255;
      }
      CVPixelBufferUnlockBaseAddress(pb, 0);
      [ad appendPixelBuffer:pb withPresentationTime:CMTimeMake(i, 24)]; CVPixelBufferRelease(pb);
    }
    [in markAsFinished]; dispatch_semaphore_t s = dispatch_semaphore_create(0);
    [wr finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(s); }]; dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    printf("%s: %s %dx%d %d frames%s, status %ld %s\n", argv[1], argv[2], w, h, n, alpha ? " alpha" : "", (long)wr.status, wr.error ? wr.error.description.UTF8String : "");
    return wr.status == AVAssetWriterStatusCompleted ? 0 : 1;
  }
}
