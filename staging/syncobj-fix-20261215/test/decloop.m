// decloop <clip.mov> [loops] : the RustDesk pattern in a loop. Creates the Metal device (XeMTLDriver registers the IntelXe
// VT decoders), then per loop: hardware-required VTDecompressionSession -> decode 3 frames -> invalidate. The IntelXe
// decoder destroys its Vulkan device when its last session goes, so every loop is a Vulkan decode device create/destroy.
// Prints per-loop status and how many frames came back. Run it under destroycount.dylib to count bad SYNCOBJ_DESTROYs.
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <Metal/Metal.h>
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: decloop clip.mov [loops]\n"); return 2; }
    int loops = argc > 2 ? atoi(argv[2]) : 20, fails = 0, frames_total = 0;
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    printf("Metal device: %s\n", dev ? dev.name.UTF8String : "NONE");
    AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(argv[1])] options:nil];
    AVAssetTrack *t = [as tracksWithMediaType:AVMediaTypeVideo].firstObject;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:as error:nil];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
    [r addOutput:o]; [r startReading];
    NSMutableArray *sbs = [NSMutableArray array];
    for (CMSampleBufferRef sb; sbs.count < 3 && (sb = [o copyNextSampleBuffer]); ) {
      if (CMSampleBufferGetNumSamples(sb)) [sbs addObject:(__bridge_transfer id)sb]; else CFRelease(sb);
    }
    if (!sbs.count) { printf("no samples\n"); return 2; }
    CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)sbs[0]);
    NSDictionary *spec = @{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES};
    NSDictionary *attrs = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES};
    for (int i = 0; i < loops; i++) {
      VTDecompressionSessionRef s = NULL;
      OSStatus st = VTDecompressionSessionCreate(NULL, fd, (__bridge CFDictionaryRef)spec, (__bridge CFDictionaryRef)attrs, NULL, &s);
      __block int got = 0;
      if (!st) {
        for (id sb in sbs)
          VTDecompressionSessionDecodeFrameWithOutputHandler(s, (__bridge CMSampleBufferRef)sb, 0, NULL,
            ^(OSStatus e, VTDecodeInfoFlags f, CVImageBufferRef img, CMTime pts, CMTime d) { if (!e && img) got++; });
        VTDecompressionSessionWaitForAsynchronousFrames(s);
        VTDecompressionSessionInvalidate(s);
        CFRelease(s);
      }
      if (st || got == 0) fails++;
      frames_total += got;
      printf("loop %d: session %d frames %d\n", i, (int)st, got);
      usleep(100000);
    }
    printf("decloop: %d loops, %d failed, %d frames\n", loops, fails, frames_total);
    return fails ? 1 : 0;
  }
}
