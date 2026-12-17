// jpegcost: CPU cost of software JPEG decode on this machine, for camera-like MJPEG frames.
// Makes a WxH noisy natural-ish image, encodes it 4:2:2-ish JPEG at quality q via ImageIO, then decodes it
//  (a) N times with ImageIO (AppleJPEG, RGB out) measuring this process's CPU time, and
//  (b) N times through a VTDecompressionSession for 'jpeg' (420v out; any decoder) measuring wall time and the
//      process CPU time (if VT decodes out of process, (b) CPU is near 0 and wall time is the latency).
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreGraphics/CoreGraphics.h>
#include <sys/resource.h>
#include <mach/mach_time.h>
static double cpu(void) { struct rusage r; getrusage(RUSAGE_SELF, &r); return r.ru_utime.tv_sec + r.ru_utime.tv_usec/1e6 + r.ru_stime.tv_sec + r.ru_stime.tv_usec/1e6; }
static double now(void) { return [NSDate timeIntervalSinceReferenceDate]; }
static int gdec; static OSStatus gerr;
static void cb(void *a, void *b, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime p, CMTime d) { if (!st && ib) gdec++; else gerr = st; }
int main(int argc, char **argv) { @autoreleasepool {
  int W = argc > 1 ? atoi(argv[1]) : 1920, H = argc > 2 ? atoi(argv[2]) : 1080, N = argc > 4 ? atoi(argv[4]) : 60;
  double q = argc > 3 ? atof(argv[3]) : 0.85;
  size_t bpr = W * 4; uint8_t *px = malloc(bpr * H); uint32_t s = 1;
  for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { s = s * 1664525 + 1013904223; int n = (s >> 24) % 24;
    uint8_t *p = px + y * bpr + x * 4; p[0] = (x * 255 / W + n) & 255; p[1] = (y * 255 / H + n) & 255; p[2] = ((x ^ y) & 0x7f) + n; p[3] = 255; }
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx = CGBitmapContextCreate(px, W, H, 8, bpr, cs, kCGImageAlphaPremultipliedLast);
  CGImageRef img = CGBitmapContextCreateImage(ctx);
  NSMutableData *jd = [NSMutableData data];
  CGImageDestinationRef d = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jd, CFSTR("public.jpeg"), 1, NULL);
  CGImageDestinationAddImage(d, img, (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @(q)});
  CGImageDestinationFinalize(d); CFRelease(d);
  if (argc > 5) [jd writeToFile:@(argv[5]) atomically:YES];
  printf("frame %dx%d q=%.2f -> %lu bytes\n", W, H, q, (unsigned long)jd.length);
  // (a) ImageIO
  double c0 = cpu(), t0 = now();
  for (int i = 0; i < N; i++) { @autoreleasepool {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)jd, NULL);
    CGImageRef im = CGImageSourceCreateImageAtIndex(src, 0, (__bridge CFDictionaryRef)@{(id)kCGImageSourceShouldCacheImmediately: @YES});
    CFRelease(im); CFRelease(src); } }
  printf("ImageIO decode: %.2f ms CPU/frame, %.2f ms wall/frame\n", (cpu() - c0) * 1000 / N, (now() - t0) * 1000 / N);
  // (b) VideoToolbox 'jpeg'
  CMVideoFormatDescriptionRef fd = NULL; CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_JPEG, W, H, NULL, &fd);
  NSDictionary *pba = @{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
  VTDecompressionOutputCallbackRecord r = { cb, NULL }; VTDecompressionSessionRef ds = NULL;
  OSStatus st = VTDecompressionSessionCreate(NULL, fd, NULL, (__bridge CFDictionaryRef)pba, &r, &ds);
  if (st) { printf("VT session FAIL %d\n", (int)st); return 0; }
  CFBooleanRef hw = NULL; VTSessionCopyProperty(ds, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &hw);
  CMBlockBufferRef bb = NULL; CMBlockBufferCreateWithMemoryBlock(NULL, (void *)jd.bytes, jd.length, kCFAllocatorNull, NULL, 0, jd.length, 0, &bb);
  CMSampleBufferRef sb = NULL; size_t sz = jd.length; CMSampleBufferCreateReady(NULL, bb, fd, 1, 0, NULL, 1, &sz, &sb);
  VTDecompressionSessionDecodeFrame(ds, sb, 0, NULL, NULL); VTDecompressionSessionWaitForAsynchronousFrames(ds); gdec = 0;
  c0 = cpu(); t0 = now();
  for (int i = 0; i < N; i++) { VTDecompressionSessionDecodeFrame(ds, sb, 0, NULL, NULL); VTDecompressionSessionWaitForAsynchronousFrames(ds); }
  printf("VT jpeg decode (HW=%s): %d/%d ok err=%d, %.2f ms wall/frame, %.2f ms in-process CPU/frame\n", hw == kCFBooleanTrue ? "YES" : "no", gdec, N, (int)gerr,
         (now() - t0) * 1000 / N, (cpu() - c0) * 1000 / N);
}}
