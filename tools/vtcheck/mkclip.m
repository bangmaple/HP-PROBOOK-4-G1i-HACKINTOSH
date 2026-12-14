// mkclip <out.mov> <h264|hevc|hevc10> [WxH] [frames]: synthetic test clip via AVAssetWriter (whatever encoder VT picks).
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <VideoToolbox/VideoToolbox.h>
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 3) { fprintf(stderr, "usage: mkclip out.mov h264|hevc|hevc10 [WxH] [frames]\n"); return 2; }
    int w = 1920, h = 1080, n = 120; if (argc > 3) sscanf(argv[3], "%dx%d", &w, &h); if (argc > 4) n = atoi(argv[4]);
    BOOL ten = !strcmp(argv[2], "hevc10");
    NSString *codec = !strcmp(argv[2], "h264") ? AVVideoCodecTypeH264 : AVVideoCodecTypeHEVC;
    NSURL *u = [NSURL fileURLWithPath:@(argv[1])]; [[NSFileManager defaultManager] removeItemAtURL:u error:nil];
    NSError *e = nil; AVAssetWriter *wr = [AVAssetWriter assetWriterWithURL:u fileType:AVFileTypeQuickTimeMovie error:&e];
    NSMutableDictionary *vs = [@{AVVideoCodecKey: codec, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h)} mutableCopy];
    if (ten) vs[AVVideoCompressionPropertiesKey] = @{AVVideoProfileLevelKey: (__bridge NSString *)kVTProfileLevel_HEVC_Main10_AutoLevel};
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:vs];
    OSType pf = ten ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    AVAssetWriterInputPixelBufferAdaptor *ad = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in
      sourcePixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey: @(pf), (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h),
                                    (id)kCVPixelBufferIOSurfacePropertiesKey: @{}}];
    [wr addInput:in]; [wr startWriting]; [wr startSessionAtSourceTime:kCMTimeZero];
    for (int i = 0; i < n; i++) {
      while (!in.readyForMoreMediaData) usleep(1000);
      CVPixelBufferRef pb = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, ad.pixelBufferPool, &pb);
      CVPixelBufferLockBaseAddress(pb, 0);
      for (size_t p = 0; p < CVPixelBufferGetPlaneCount(pb); p++) {
        uint8_t *b = CVPixelBufferGetBaseAddressOfPlane(pb, p); size_t rb = CVPixelBufferGetBytesPerRowOfPlane(pb, p), ph = CVPixelBufferGetHeightOfPlane(pb, p);
        for (size_t y = 0; y < ph; y++) for (size_t x = 0; x < rb; x++) b[y * rb + x] = (uint8_t)((x + y * 2 + i * 7) ^ (p ? 0x80 : (x / 64 + y / 64 + i) * 13));
      }
      CVPixelBufferUnlockBaseAddress(pb, 0);
      [ad appendPixelBuffer:pb withPresentationTime:CMTimeMake(i, 30)]; CVPixelBufferRelease(pb);
    }
    [in markAsFinished]; dispatch_semaphore_t s = dispatch_semaphore_create(0);
    [wr finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(s); }]; dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    printf("%s: %s %dx%d %d frames, status %ld %s\n", argv[1], argv[2], w, h, n, (long)wr.status, wr.error ? wr.error.description.UTF8String : "");
    return wr.status == AVAssetWriterStatusCompleted ? 0 : 1;
  }
}
