// bocount: submit cost vs number of live allocations in the process.
// Build: clang -fobjc-arc -O2 -o bocount bocount.m -framework Metal -framework Foundation -framework IOKit
// Run: ./bocount [kind=buf|tex] [sizeKB=64] : prints ms per commit+wait for N live allocations.
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <IOKit/IOKitLib.h>
#include "xemtl_load.h"
#import <IOSurface/IOSurface.h>
static double now(void){ return CFAbsoluteTimeGetCurrent()*1000.0; }
int main(int argc, char **argv) { @autoreleasepool {
  const char *kind = argc > 1 ? argv[1] : "buf"; int kb = argc > 2 ? atoi(argv[2]) : 64;
  id<MTLDevice> d = xemtl_device(); id<MTLCommandQueue> q = [d newCommandQueue];
  id<MTLBuffer> tgt = [d newBufferWithLength:4096 options:MTLResourceStorageModePrivate];
  NSMutableArray *keep = [NSMutableArray array];
  int steps[] = {0, 100, 300, 600, 1000, 1500, 2000};
  for (int si = 0; si < 7; si++) {
    while ((int)keep.count < steps[si]) {
      if (kind[0] == 't') { int w = 128; MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:kb*1024/4/w mipmapped:NO];
        td.storageMode = MTLStorageModePrivate; td.usage = MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead; [keep addObject:[d newTextureWithDescriptor:td]]; }
      else if (kind[0] == 'm') { int w = 256, h = kb*1024/4/w/4; if (h < 1) h = 1;
        MTLTextureDescriptor *cd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO]; cd.textureType = MTLTextureType2DMultisample; cd.sampleCount = 4; cd.storageMode = MTLStorageModePrivate; cd.usage = MTLTextureUsageRenderTarget;
        MTLTextureDescriptor *dd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:w height:h mipmapped:NO]; dd.textureType = MTLTextureType2DMultisample; dd.sampleCount = 4; dd.storageMode = MTLStorageModePrivate; dd.usage = MTLTextureUsageRenderTarget;
        id<MTLTexture> c = [d newTextureWithDescriptor:cd], z = [d newTextureWithDescriptor:dd]; [keep addObject:c]; [keep addObject:z];
        id<MTLCommandBuffer> cb = [q commandBuffer]; MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = c; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionDontCare;
        rp.depthAttachment.texture = z; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.storeAction = MTLStoreActionDontCare;
        [[cb renderCommandEncoderWithDescriptor:rp] endEncoding]; [cb commit]; }
      else if (kind[0] == 's') { int w = 256, h = kb*1024/4/w; IOSurfaceRef sf = IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth:@(w),(id)kIOSurfaceHeight:@(h),(id)kIOSurfaceBytesPerElement:@4,(id)kIOSurfacePixelFormat:@((int)'BGRA')});
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO]; td.storageMode = MTLStorageModeShared; td.usage = MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
        id<MTLTexture> t = [d newTextureWithDescriptor:td iosurface:sf plane:0]; CFRelease(sf); [keep addObject:t];
        id<MTLCommandBuffer> cb = [q commandBuffer]; MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        [[cb renderCommandEncoderWithDescriptor:rp] endEncoding]; [cb commit]; }
      else [keep addObject:[d newBufferWithLength:kb*1024 options:MTLResourceStorageModePrivate]];
    }
    double best = 1e9, sum = 0; int n = 60;
    for (int i = 0; i < n; i++) { double t0 = now();
      id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
      [e fillBuffer:tgt range:NSMakeRange(0, 4096) value:i]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
      double dt = now() - t0; sum += dt; if (dt < best) best = dt; }
    printf("%s %dKB live %5d : avg %.3f ms  min %.3f ms per submit\n", kind, kb, steps[si], sum/n, best); fflush(stdout);
  }
}}
