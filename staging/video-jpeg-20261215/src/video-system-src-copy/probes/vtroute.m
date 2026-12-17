// vtroute <clip.mov> : where does VideoToolbox run the decoder, and does it fall back when a factory fails?
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
static int g_fac = 0, g_out = 0;
static OSStatus DummyFactory(FourCharCode c, CFAllocatorRef a, void **out) {
  g_fac++; fprintf(stderr, "   [dummy factory called in pid %d for %.4s -> returning -12906]\n", getpid(), (char*)&(uint32_t){CFSwapInt32HostToBig(c)});
  return -12906; }
static void cb(void *r, void *s, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime p, CMTime d) { if (!st && ib) g_out++; }
static int countDecoders(void) { FILE *f = popen("pgrep -P 1 -x VTDecoderXPCService | wc -l", "r"); int n = 0; fscanf(f, "%d", &n); pclose(f); return n; }
static void run(CMFormatDescriptionRef fd, NSArray *samples, NSDictionary *spec, const char *label) {
  g_fac = 0; g_out = 0; int before = countDecoders();
  VTDecompressionSessionRef s = NULL; VTDecompressionOutputCallbackRecord r = { cb, NULL };
  OSStatus st = VTDecompressionSessionCreate(NULL, fd, (__bridge CFDictionaryRef)spec, NULL, &r, &s);
  if (st) { printf("%-28s create FAIL %d (dummy factory calls %d)\n", label, (int)st, g_fac); return; }
  for (id sb in samples) VTDecompressionSessionDecodeFrame(s, (__bridge CMSampleBufferRef)sb, 0, NULL, NULL);
  VTDecompressionSessionWaitForAsynchronousFrames(s);
  CFBooleanRef hw = NULL, sbx = NULL;
  VTSessionCopyProperty(s, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &hw);
  VTSessionCopyProperty(s, CFSTR("UsingSandboxedVideoDecoder"), NULL, &sbx);
  int after = countDecoders();
  printf("%-28s ok: %d frames, HW=%s Sandboxed(out-of-process)=%s, dummy-factory-calls=%d, VTDecoderXPCService count %d->%d\n", label, g_out,
    hw == kCFBooleanTrue ? "yes" : "no", sbx == kCFBooleanTrue ? "yes" : (sbx ? "no" : "n/a"), g_fac, before, after);
  VTDecompressionSessionInvalidate(s); CFRelease(s);
}
int main(int argc, char **argv) { @autoreleasepool {
  AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(argv[1])] options:nil];
  AVAssetTrack *t = [as tracksWithMediaType:AVMediaTypeVideo].firstObject;
  AVAssetReader *rd = [AVAssetReader assetReaderWithAsset:as error:nil];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
  [rd addOutput:o]; [rd startReading]; NSMutableArray *a = [NSMutableArray array]; CMSampleBufferRef sb;
  while ((sb = [o copyNextSampleBuffer])) { if (CMSampleBufferGetFormatDescription(sb) && CMSampleBufferGetTotalSampleSize(sb) > 0) [a addObject:(__bridge_transfer id)sb]; else CFRelease(sb); }
  CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)a[0]);
  FourCharCode cc = CMFormatDescriptionGetMediaSubType(fd);
  printf("clip %.4s, %lu samples, pid %d\n", (char*)&(uint32_t){CFSwapInt32HostToBig(cc)}, (unsigned long)a.count, getpid());
  if (argc > 2) { OSStatus (*bd)(CFURLRef) = dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderBundleDirectory");
    OSStatus (*inner)(CFURLRef, int) = (void *)((char *)bd - 0x36f); /* 25G342: internal add-search-path, skips the same-cert check */
    printf("bundle dir %s -> %d; HWsupported=%d\n", argv[2], (int)inner((__bridge CFURLRef)[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES], 1), VTIsHardwareDecodeSupported(cc));
    sleep(2); printf("after 2s HWsupported=%d\n", VTIsHardwareDecodeSupported(cc)); run(fd, a, @{}, "bundle default"); run(fd, a, @{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @YES}, "bundle EnableHW");
    run(fd, a, @{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES}, "bundle RequireHW"); return 0; }
  run(fd, a, @{}, "default");
  run(fd, a, @{@"EnableSandboxedVideoDecoder": @YES}, "EnableSandboxed"); run(fd, a, @{@"EnableSandboxedVideoDecoder": @NO}, "DisableSandboxed"); return 0;
  int32_t (*reg)(uint32_t, CFDictionaryRef, void *) = dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo");
  NSDictionary *info = @{@"CMClassImplementationID": @"probe.dummy.hw", @"VTRating": @1000, @"VTIsHardwareAccelerated": @YES};
  printf("register dummy HW decoder in-process -> %d\n", reg ? reg(cc, (__bridge CFDictionaryRef)info, (void*)DummyFactory) : -1);
  printf("VTIsHardwareDecodeSupported(%.4s) now %d\n", (char*)&(uint32_t){CFSwapInt32HostToBig(cc)}, VTIsHardwareDecodeSupported(cc));
  run(fd, a, @{}, "default+dummy");
  run(fd, a, @{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @YES}, "EnableHW+dummy");
  run(fd, a, @{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES}, "RequireHW+dummy");
  run(fd, a, @{@"EnableSandboxedVideoDecoder": @YES}, "EnableSandboxed+dummy");
  run(fd, a, @{@"EnableSandboxedVideoDecoder": @YES, (id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES}, "Sandboxed+RequireHW+dummy");
  return 0; } }
