// linclr: GPU time of a clear-only Metal pass (XeMTL -> vkCmdClearColorImage) on a linear IOSurface target and on a
// private (tiled) RGBA16F target, W x H, N reps; checks the IOSurface pixels on the CPU afterwards (exit 1 on mismatch).
// usage: linclr [W H N]
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <stdio.h>
#include <stdlib.h>
static double pass(id<MTLCommandQueue> q, id<MTLTexture> t, MTLClearColor c) {
  id<MTLCommandBuffer> cb = [q commandBuffer];
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
  rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear;
  rp.colorAttachments[0].storeAction = MTLStoreActionStore; rp.colorAttachments[0].clearColor = c;
  [[cb renderCommandEncoderWithDescriptor:rp] endEncoding];
  [cb commit]; [cb waitUntilCompleted];
  return (cb.GPUEndTime - cb.GPUStartTime) * 1e3;
}
int main(int argc, char **argv) { @autoreleasepool {
  int W = argc > 2 ? atoi(argv[1]) : 3840, H = argc > 2 ? atoi(argv[2]) : 1648, N = argc > 3 ? atoi(argv[3]) : 20;
  id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue];
  IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(W), (id)kIOSurfaceHeight: @(H),
      (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') });
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
  d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeShared;
  id<MTLTexture> ts = [dev newTextureWithDescriptor:d iosurface:s plane:0];
  MTLTextureDescriptor *p = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:W height:H mipmapped:NO];
  p.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsagePixelFormatView; p.storageMode = MTLStorageModePrivate;
  id<MTLTexture> tp = [dev newTextureWithDescriptor:p];
  const char *nm[2] = { "IOSurface BGRA8 (linear)", "private RGBA16F +storage" }; id<MTLTexture> tt[2] = { ts, tp };
  MTLClearColor cc[2] = { MTLClearColorMake(0, 0, 0, 0), MTLClearColorMake(0, 0, 0, 1) };
  for (int k = 0; k < 2; k++) for (int c = 0; c < 2; c++) {
    double best = 1e9, sum = 0; pass(q, tt[k], cc[c]);
    for (int i = 0; i < N; i++) { double t = pass(q, tt[k], cc[c]); sum += t; if (t < best) best = t; }
    printf("clear %-26s %dx%d to (0,0,0,%d): best %.3f ms avg %.3f ms (%.1f GB/s best)\n", nm[k], W, H, c, best, sum / N,
           (double)W * H * (k ? 8 : 4) / best / 1e6);
  }
  // correctness: clear to a distinct colour, read back every pixel
  pass(q, ts, MTLClearColorMake(1.0, 0.5, 0.0, 1.0));
  IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); size_t bpr = IOSurfaceGetBytesPerRow(s); const uint8_t *b = IOSurfaceGetBaseAddress(s);
  long bad = 0; for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { const uint8_t *px = b + y * bpr + x * 4;
    if (px[0] != 0 || abs(px[1] - 128) > 1 || px[2] != 255 || px[3] != 255) bad++; }
  IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
  printf("pixels: %ld bad of %d -> %s\n", bad, W * H, bad ? "MISMATCH" : "OK");
  // ordering inside ONE command buffer: clear-only pass (red) then a LOAD pass blending 50 % white over it, 20 rounds
  NSError *e = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
    "vertex float4 v(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return float4(p * 2 - 1, 0, 1); }\n"
    "fragment float4 f() { return float4(1, 1, 1, 0.5); }" options:nil error:&e];
  MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [lib newFunctionWithName:@"v"];
  pd.fragmentFunction = [lib newFunctionWithName:@"f"]; pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  pd.colorAttachments[0].blendingEnabled = YES; pd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
  pd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  pd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne; pd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorZero;
  id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:pd error:&e];
  long bad2 = 0;
  for (int r = 0; r < 20 && ps; r++) {
    id<MTLCommandBuffer> cb = [q commandBuffer];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = ts;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(r & 1 ? 1 : 0, 0, r & 1 ? 0 : 1, 1);
    [[cb renderCommandEncoderWithDescriptor:rp] endEncoding];
    MTLRenderPassDescriptor *rp2 = [MTLRenderPassDescriptor new]; rp2.colorAttachments[0].texture = ts;
    rp2.colorAttachments[0].loadAction = MTLLoadActionLoad; rp2.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp2]; [re setRenderPipelineState:ps];
    [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
    [cb commit]; [cb waitUntilCompleted];
    IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); b = IOSurfaceGetBaseAddress(s);
    int er = r & 1 ? 255 : 128, eb = r & 1 ? 128 : 255;   // BGRA bytes: b g r a
    for (int y = 0; y < H; y += 7) for (int x = 0; x < W; x += 5) { const uint8_t *px = b + y * bpr + x * 4;
      if (abs(px[0] - eb) > 2 || abs(px[1] - 128) > 2 || abs(px[2] - er) > 2) bad2++; }
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
  }
  // timing: one LOAD pass with K full-screen blended triangles on the IOSurface (shadow path when enabled)
  for (int K = 1; K <= 8 && ps; K *= 2) { double best = 1e9;
    for (int it = 0; it < 8; it++) { id<MTLCommandBuffer> cb = [q commandBuffer];
      MTLRenderPassDescriptor *rp2 = [MTLRenderPassDescriptor new]; rp2.colorAttachments[0].texture = ts;
      rp2.colorAttachments[0].loadAction = MTLLoadActionLoad; rp2.colorAttachments[0].storeAction = MTLStoreActionStore;
      id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp2]; [re setRenderPipelineState:ps];
      for (int k = 0; k < K; k++) [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
      [re endEncoding]; [cb commit]; [cb waitUntilCompleted]; double t = (cb.GPUEndTime - cb.GPUStartTime) * 1e3; if (t < best) best = t; }
    printf("LOAD pass, %d blended full-screen layer(s) on IOSurface %dx%d: best %.3f ms\n", K, W, H, best); }
  printf("clear+blend in one command buffer, 20 rounds: %ld bad samples -> %s\n", bad2, (bad2 || !ps) ? "MISMATCH" : "OK");
  return (bad || bad2 || !ps) ? 1 : 0;
} }
