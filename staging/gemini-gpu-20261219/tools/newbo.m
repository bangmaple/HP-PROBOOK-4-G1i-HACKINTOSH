// newbo: cost of a submit that uses a brand-new MTLBuffer (first bind) vs size and storage mode.
// Build: clang -fobjc-arc -O2 -o newbo newbo.m -framework Metal -framework Foundation -framework IOKit
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <IOKit/IOKitLib.h>
#include "xemtl_load.h"
static double now(void){ return CFAbsoluteTimeGetCurrent()*1000.0; }
int main(int argc, char **argv) { @autoreleasepool {
  id<MTLDevice> d = xemtl_device(); id<MTLCommandQueue> q = [d newCommandQueue];
  int sizes[] = {16, 24, 32, 64}; int only = argc > 1 ? atoi(argv[1]) : 0; int mo = argc > 2 ? atoi(argv[2]) : -1; MTLResourceOptions modes[] = {MTLResourceStorageModePrivate, MTLResourceStorageModeShared};
  for (int m = 0; m < 2; m++) for (int si = 0; si < 4; si++) {
    if ((only && sizes[si] != only) || (mo >= 0 && m != mo)) continue; double sum = 0, mx = 0; int n = 20;
    for (int i = 0; i < n; i++) { @autoreleasepool {
      id<MTLBuffer> b = [d newBufferWithLength:(NSUInteger)sizes[si] << 20 options:modes[m]];
      double t0 = now();
      id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
      [e fillBuffer:b range:NSMakeRange(0, 4096) value:i]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
      double dt = now() - t0; sum += dt; if (dt > mx) mx = dt; } }
    printf("%s %3d MB new buffer per submit: avg %.2f ms max %.2f ms\n", m ? "shared " : "private", sizes[si], sum/n, mx); fflush(stdout);
  }
}}
