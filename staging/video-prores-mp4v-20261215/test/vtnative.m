// SPDX-License-Identifier: MIT
// vtnative <clip.mov>: which pixel format Apple's (software) decoder emits natively for the clip's first frame, and the
// format description extensions. Uses Apple's decoder only (EnableHardwareAcceleratedVideoDecoder = false).
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
int main(int argc, char **argv) {
  @autoreleasepool {
    AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(argv[1])] options:nil];
    AVAssetTrack *t = [as tracksWithMediaType:AVMediaTypeVideo].firstObject;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:as error:nil];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
    [r addOutput:o]; [r startReading];
    CMSampleBufferRef sb = [o copyNextSampleBuffer];
    while (sb && (!CMSampleBufferGetFormatDescription(sb) || !CMSampleBufferGetNumSamples(sb))) { CFRelease(sb); sb = [o copyNextSampleBuffer]; }
    if (!sb) { printf("no sample: track %p status %ld %s\n", t, (long)r.status, r.error.description.UTF8String); return 1; }
    CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription(sb);
    CFShow(fd);
    NSDictionary *spec = @{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @NO};
    VTDecompressionSessionRef s = NULL;
    OSStatus st = VTDecompressionSessionCreate(NULL, fd, (__bridge CFDictionaryRef)spec, NULL, NULL, &s);
    if (st) { printf("session %d\n", (int)st); return 1; }
    __block OSType pf = 0;
    st = VTDecompressionSessionDecodeFrameWithOutputHandler(s, sb, 0, NULL, ^(OSStatus e, VTDecodeInfoFlags f, CVImageBufferRef img, CMTime pts, CMTime d) {
      if (img) { pf = CVPixelBufferGetPixelFormatType(img); CFShow(CVBufferCopyAttachments(img, kCVAttachmentMode_ShouldPropagate)); }
    });
    printf("decode %d native pixel format '%.4s'\n", (int)st, (char *)&(uint32_t){ CFSwapInt32HostToBig(pf) });
    return 0;
  }
}
