// lazyreg <clip.mov> [mtl]: a pure-VT client. When XeMTLDriver gets loaded (as VT's own Metal device enumeration
// pulls it in), register a dummy HW decoder from the image-added callback - the same moment 0033 registers - and
// see whether the FIRST decompression session already considers it.
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <Metal/Metal.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
static int g_fac, g_loaded_at_create = -1, g_xemtl;
static OSStatus Dummy(FourCharCode c, CFAllocatorRef a, void **o) { g_fac++; return -12906; }
static void added(const struct mach_header *mh, intptr_t slide) {
  Dl_info i; if (!dladdr(mh, &i) || !strstr(i.dli_fname, "XeMTLDriver") || g_xemtl) return; g_xemtl = 1;
  int32_t (*reg)(uint32_t, CFDictionaryRef, void *) = dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo");
  NSDictionary *info = @{@"CMClassImplementationID": @"probe.lazy", @"VTRating": @1000, @"VTIsHardwareAccelerated": @YES};
  int st = reg ? reg('avc1', (__bridge CFDictionaryRef)info, (void *)Dummy) : -1;
  fprintf(stderr, "  [XeMTLDriver image added -> registered dummy avc1: %d]\n", st);
}
static void cb(void *r, void *s, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime p, CMTime d) {}
int main(int argc, char **argv) { @autoreleasepool {
  _dyld_register_func_for_add_image(added);
  if (argc > 2) { id d = MTLCreateSystemDefaultDevice(); printf("Metal device first: %s\n", [[d name] UTF8String]); }
  AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(argv[1])] options:nil];
  AVAssetReader *rd = [AVAssetReader assetReaderWithAsset:as error:nil];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[as tracksWithMediaType:AVMediaTypeVideo][0] outputSettings:nil];
  [rd addOutput:o]; [rd startReading]; CMSampleBufferRef sb; CMFormatDescriptionRef fd = NULL;
  while ((sb = [o copyNextSampleBuffer])) { if (CMSampleBufferGetTotalSampleSize(sb) > 0) { fd = (CMFormatDescriptionRef)CFRetain(CMSampleBufferGetFormatDescription(sb)); CFRelease(sb); break; } CFRelease(sb); }
  printf("XeMTL loaded before 1st session: %d\n", g_xemtl);
  for (int k = 0; k < 2; k++) {
    g_fac = 0; VTDecompressionSessionRef s = NULL; VTDecompressionOutputCallbackRecord r = { cb, NULL };
    OSStatus st = VTDecompressionSessionCreate(NULL, fd, NULL, NULL, &r, &s);
    printf("session %d: status %d, XeMTL loaded %d, dummy factory calls %d\n", k + 1, (int)st, g_xemtl, g_fac);
    if (s) { VTDecompressionSessionInvalidate(s); CFRelease(s); }
  }
  return 0; } }
