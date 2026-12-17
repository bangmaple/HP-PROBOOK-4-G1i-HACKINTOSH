// SPDX-License-Identifier: MIT
// vtoopcheck: is IntelXe hardware decode reachable OUT of process (the path Safari and other XeMTL-less clients take)?
//   vtoopcheck status                     kernel nub + keys, VTIsHardwareDecodeSupported with in-process registration off
//   vtoopcheck decode <clip> [--inproc]   decode a clip (mkclip / any .mov/.mp4) with default and RequireHW specs;
//                                         prints HW / out-of-process flags, frames, ms per frame, output IOSurface
//   vtoopcheck selftest-hook <libintelxeav1dec.dylib>
//                                         dlopen the system build and run its registry takeover in THIS process
//                                         (proves the FigRegistry lookup and slot layout on this macOS build; harmless:
//                                         this process decodes remotely anyway)
// Without --inproc it sets XEMTL_NO_VIDEODEC=1 before VideoToolbox starts, so XeMTLDriver does not register the
// decoders in this process (Fromnowon 0033 opt-out) and VideoToolbox has to use the out-of-process AVD items.
#import <AVFoundation/AVFoundation.h>
#import <IOKit/IOKitLib.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <sys/stat.h>
#include <mach/mach_time.h>

static const char *fcc(FourCharCode c) { static char b[5]; uint32_t be = CFSwapInt32HostToBig(c); memcpy(b, &be, 4); b[4] = 0; return b; }

static int status(void) {
  io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("IntelAccelerator"));
  printf("== kernel nub (IOService named IntelAccelerator): %s\n", s ? "present" : "ABSENT (NVRAM xegfx-vt-oop / media GT / core)");
  if (s) {
    const char *keys[] = { "XeGfxVTOOP", "IOAVDHEVCDecodeCapabilities", "IOAVDH264DecodeCapabilities", "IOAVDAV1DecodeCapabilities" };
    for (int i = 0; i < 4; i++) {
      CFStringRef k = CFStringCreateWithCString(NULL, keys[i], kCFStringEncodingUTF8);
      CFTypeRef v = IORegistryEntryCreateCFProperty(s, k, NULL, 0);
      printf("  %-30s %s\n", keys[i], v ? "yes" : "no");
      if (v) CFRelease(v);
      CFRelease(k);
    }
    IOObjectRelease(s);
  }
  struct stat sb;
  printf("== /Library/GPUBundles/xemtl/enable-vt-oop: %s\n", stat("/Library/GPUBundles/xemtl/enable-vt-oop", &sb) ? "absent" : (sb.st_uid ? "present but NOT root-owned" : "present"));
  printf("== VTIsHardwareDecodeSupported (%s)\n", getenv("XEMTL_NO_VIDEODEC") ? "in-process registration off" : "in-process registration allowed");
  FourCharCode c[] = { 'avc1', 'hvc1', 'vp09', 'av01' };
  for (int i = 0; i < 4; i++) printf("  %s %s\n", fcc(c[i]), VTIsHardwareDecodeSupported(c[i]) ? "YES" : "no");
  return 0;
}

static int g_out; static IOSurfaceRef g_surf; static OSType g_pf;
static void cb(void *r, void *s, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime p, CMTime d) {
  if (st || !ib) return;
  g_out++; g_pf = CVPixelBufferGetPixelFormatType(ib); g_surf = CVPixelBufferGetIOSurface(ib);
}

static void run(CMFormatDescriptionRef fd, NSArray *a, NSDictionary *spec, const char *label) {
  g_out = 0; g_surf = NULL;
  VTDecompressionSessionRef s = NULL; VTDecompressionOutputCallbackRecord r = { cb, NULL };
  NSDictionary *dst = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
  OSStatus st = VTDecompressionSessionCreate(NULL, fd, (__bridge CFDictionaryRef)spec, (__bridge CFDictionaryRef)dst, &r, &s);
  if (st) { printf("  %-10s session FAIL %d\n", label, (int)st); return; }
  uint64_t t0 = mach_absolute_time();
  for (id sb in a) VTDecompressionSessionDecodeFrame(s, (__bridge CMSampleBufferRef)sb, kVTDecodeFrame_EnableAsynchronousDecompression, NULL, NULL);
  VTDecompressionSessionWaitForAsynchronousFrames(s);
  mach_timebase_info_data_t tb; mach_timebase_info(&tb);
  double ms = (double)(mach_absolute_time() - t0) * tb.numer / tb.denom / 1e6;
  CFBooleanRef hw = NULL, oop = NULL;
  VTSessionCopyProperty(s, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &hw);
  VTSessionCopyProperty(s, CFSTR("UsingSandboxedVideoDecoder"), NULL, &oop);
  printf("  %-10s %d/%lu frames, %.2f ms/frame, HW=%s out-of-process=%s, output %s%s\n", label, g_out, (unsigned long)a.count,
         a.count ? ms / a.count : 0, hw == kCFBooleanTrue ? "YES" : "no", oop == kCFBooleanTrue ? "yes" : "no", fcc(g_pf), g_surf ? " IOSurface" : "");
  if (hw) CFRelease(hw);
  if (oop) CFRelease(oop);
  VTDecompressionSessionInvalidate(s); CFRelease(s);
}

static int decode(const char *path) {
  AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(path)] options:nil];
  AVAssetTrack *t = [as tracksWithMediaType:AVMediaTypeVideo].firstObject;
  if (!t) { printf("no video track in %s\n", path); return 1; }
  AVAssetReader *rd = [AVAssetReader assetReaderWithAsset:as error:nil];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
  [rd addOutput:o]; [rd startReading];
  NSMutableArray *a = [NSMutableArray array]; CMSampleBufferRef sb;
  while ((sb = [o copyNextSampleBuffer])) {
    if (CMSampleBufferGetFormatDescription(sb) && CMSampleBufferGetTotalSampleSize(sb) > 0) [a addObject:(__bridge_transfer id)sb]; else CFRelease(sb);
  }
  if (!a.count) { printf("no samples\n"); return 1; }
  CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)a[0]);
  CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fd);
  printf("== %s: %s %dx%d, %lu samples (%s)\n", path, fcc(CMFormatDescriptionGetMediaSubType(fd)), dim.width, dim.height,
         (unsigned long)a.count, getenv("XEMTL_NO_VIDEODEC") ? "in-process registration off" : "in-process allowed");
  run(fd, a, @{}, "default");
  run(fd, a, @{ (id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES }, "RequireHW");
  return 0;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: vtoopcheck status | decode <clip> [--inproc] | selftest-hook <dylib>\n"); return 2; }
    BOOL inproc = argc > 3 && !strcmp(argv[3], "--inproc");
    if (!inproc) setenv("XEMTL_NO_VIDEODEC", "1", 1);
    if (!strcmp(argv[1], "status")) return status();
    if (!strcmp(argv[1], "decode") && argc > 2) return decode(argv[2]);
    if (!strcmp(argv[1], "selftest-hook") && argc > 2) {
      void *h = dlopen(argv[2], RTLD_NOW | RTLD_LOCAL);
      if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }
      int (*f)(int) = dlsym(h, "XeVTOOP_HookSelfTest");
      if (!f) { printf("no XeVTOOP_HookSelfTest\n"); return 1; }
      int n = f(1);
      printf("registry takeover in this process: %d/4 AVD items patched%s\n", n, n == 4 ? " (FigRegistry lookup + factory slot OK on this build)" : "");
      return n == 4 ? 0 : 1;
    }
    fprintf(stderr, "bad arguments\n"); return 2;
  }
}
