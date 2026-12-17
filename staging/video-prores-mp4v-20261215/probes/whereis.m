// whereis <clip>: creates a default (no-spec) VT session for the clip's first sample, decodes one frame, then reports
// whether Apple's decoder bundle for the codec got loaded into THIS process (in-process decode) and lists the
// VTDecoderXPCService pids before/after (out-of-process decode spawns/uses one).
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mach-o/dyld.h>
static int one(const char *path) {
  @autoreleasepool {
    AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(path)] options:nil];
    AVAssetTrack *t = [as tracksWithMediaType:AVMediaTypeVideo].firstObject;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:as error:nil];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
    [r addOutput:o]; [r startReading];
    CMSampleBufferRef sb = [o copyNextSampleBuffer];
    while (sb && (!CMSampleBufferGetFormatDescription(sb) || !CMSampleBufferGetNumSamples(sb))) { CFRelease(sb); sb = [o copyNextSampleBuffer]; }
    system("pgrep -l VTDecoderXPCService | sed 's/^/before: /'");
    VTDecompressionSessionRef s = NULL;
    OSStatus st = VTDecompressionSessionCreate(NULL, CMSampleBufferGetFormatDescription(sb), NULL, NULL, NULL, &s);
    printf("session %d\n", (int)st);
    if (!st) { st = VTDecompressionSessionDecodeFrameWithOutputHandler(s, sb, 0, NULL, ^(OSStatus e, VTDecodeInfoFlags f, CVImageBufferRef img, CMTime a, CMTime b) { printf("frame %d %p\n", (int)e, img); }); printf("decode %d\n", (int)st); }
    for (uint32_t i = 0; i < _dyld_image_count(); i++) { const char *n = _dyld_get_image_name(i); if (strstr(n, "Plug-Ins") || strstr(n, "xemtl")) printf("in-process image: %s\n", n); }
    system("pgrep -l VTDecoderXPCService | sed 's/^/after: /'");
    if (s) { VTDecompressionSessionWaitForAsynchronousFrames(s); VTDecompressionSessionInvalidate(s); CFRelease(s); }
    return 0;
  }
}
int main(int argc, char **argv) { for (int i = 1; i < argc; i++) { printf("== %s\n", argv[i]); one(argv[i]); sleep(2); } return 0; }
