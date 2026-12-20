// bigreuse: pixel check for render targets placed in RE-USED memory (ANV big-BO cache, browser-gpu-20261219).
// Each iteration creates a W x H 4x MSAA RGBA8 colour + 4x Depth32F target (32 MB each at 2048x1024) and a resolve
// texture, then frees them all, so iteration n+1 gets the BOs iteration n freed when the cache is on.
//   pass 1: colour Clear(c_n), depth Clear(1.0), draw a left-half quad at z=0.5 with depth LESS (passes) and a
//           full quad at z=0.75 with depth LESS (passes only on the right half) -> left = A_n, right = B_n
//   pass 2 (new targets): colour DontCare, depth DontCare + full quad colour D_n, depth test ALWAYS -> all = D_n
// Every pixel of the resolve is checked.  exit 0 = all iterations correct.
// Build: clang -fobjc-arc -O2 -o bigreuse bigreuse.m -framework Metal -framework Foundation
// Run:   XEMTL_ICD_LIB=<anv dylib> [ANV_BOLOG=file] ./bigreuse [iters] [w] [h]
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>

static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
  "struct V { float4 p [[position]]; };\n"
  "vertex V vs(uint vid [[vertex_id]], constant float4 &r [[buffer(0)]]) {\n"
  "  float2 c[6] = { float2(r.x,r.y), float2(r.z,r.y), float2(r.x,r.w), float2(r.z,r.y), float2(r.z,r.w), float2(r.x,r.w) };\n"
  "  V o; o.p = float4(c[vid], 0.0, 1.0); return o; }\n"
  "struct Z { float z; };\n"
  "vertex V vsz(uint vid [[vertex_id]], constant float4 &r [[buffer(0)]], constant float &z [[buffer(1)]]) {\n"
  "  float2 c[6] = { float2(r.x,r.y), float2(r.z,r.y), float2(r.x,r.w), float2(r.z,r.y), float2(r.z,r.w), float2(r.x,r.w) };\n"
  "  V o; o.p = float4(c[vid], z, 1.0); return o; }\n"
  "fragment float4 fs(constant float4 &col [[buffer(0)]]) { return col; }\n";

static uint32_t pack(float r, float g, float b) {  // BGRA8 little endian word as read back
  return 0xff000000u | ((uint32_t)(r * 255 + .5f) << 16) | ((uint32_t)(g * 255 + .5f) << 8) | (uint32_t)(b * 255 + .5f);
}

int main(int argc, char **argv) { @autoreleasepool {
  int iters = argc > 1 ? atoi(argv[1]) : 20, W = argc > 2 ? atoi(argv[2]) : 2048, H = argc > 3 ? atoi(argv[3]) : 1024;
  id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
  NSError *err = nil;
  id<MTLLibrary> lib = [dev newLibraryWithSource:src options:nil error:&err];
  if (!lib) { printf("library: %s\n", err.localizedDescription.UTF8String); return 2; }
  MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
  pd.vertexFunction = [lib newFunctionWithName:@"vsz"]; pd.fragmentFunction = [lib newFunctionWithName:@"fs"];
  pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; pd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
  pd.rasterSampleCount = 4;
  id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:pd error:&err];
  if (!ps) { printf("pipeline: %s\n", err.localizedDescription.UTF8String); return 2; }
  MTLDepthStencilDescriptor *dl = [MTLDepthStencilDescriptor new]; dl.depthCompareFunction = MTLCompareFunctionLess; dl.depthWriteEnabled = YES;
  MTLDepthStencilDescriptor *da = [MTLDepthStencilDescriptor new]; da.depthCompareFunction = MTLCompareFunctionAlways; da.depthWriteEnabled = YES;
  id<MTLDepthStencilState> dsl = [dev newDepthStencilStateWithDescriptor:dl], dsa = [dev newDepthStencilStateWithDescriptor:da];
  id<MTLCommandQueue> q = [dev newCommandQueue];
  uint32_t *px = malloc((size_t)W * H * 4); int bad_total = 0; double tsum = 0;
  for (int it = 0; it < iters; it++) for (int pass = 1; pass <= 2; pass++) @autoreleasepool {
    float k = (float)(it % 7) / 7.0f;
    float A[4] = { 1, k, 0, 1 }, B[4] = { 0, 1, k, 1 }, C[4] = { k, 0, 1, 1 }, D[4] = { 1 - k, 1, 1, 1 };
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    td.textureType = MTLTextureType2DMultisample; td.sampleCount = 4; td.storageMode = MTLStorageModePrivate; td.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> msaa = [dev newTextureWithDescriptor:td];
    td.pixelFormat = MTLPixelFormatDepth32Float; id<MTLTexture> dep = [dev newTextureWithDescriptor:td];
    MTLTextureDescriptor *rd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    rd.storageMode = MTLStorageModeShared; rd.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> res = [dev newTextureWithDescriptor:rd];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = msaa; rp.colorAttachments[0].resolveTexture = res;
    rp.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
    rp.depthAttachment.texture = dep; rp.depthAttachment.storeAction = MTLStoreActionDontCare;
    if (pass == 1) {
      rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(C[0], C[1], C[2], 1);
      rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.clearDepth = 1.0;
    } else {
      rp.colorAttachments[0].loadAction = MTLLoadActionDontCare; rp.depthAttachment.loadAction = MTLLoadActionDontCare;
    }
    double t0 = CFAbsoluteTimeGetCurrent();
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp];
    [e setRenderPipelineState:ps];
    float full[4] = { -1, -1, 1, 1 }, left[4] = { -1, -1, 0, 1 };
    if (pass == 1) {
      float z1 = 0.5f, z2 = 0.75f;
      [e setDepthStencilState:dsl];
      [e setVertexBytes:left length:16 atIndex:0]; [e setVertexBytes:&z1 length:4 atIndex:1]; [e setFragmentBytes:A length:16 atIndex:0];
      [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
      [e setVertexBytes:full length:16 atIndex:0]; [e setVertexBytes:&z2 length:4 atIndex:1]; [e setFragmentBytes:B length:16 atIndex:0];
      [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
    } else {
      float z = 0.3f;
      [e setDepthStencilState:dsa];
      [e setVertexBytes:full length:16 atIndex:0]; [e setVertexBytes:&z length:4 atIndex:1]; [e setFragmentBytes:D length:16 atIndex:0];
      [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
    }
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    tsum += CFAbsoluteTimeGetCurrent() - t0;
    if (cb.error) { printf("iter %d pass %d: command buffer error %s\n", it, pass, cb.error.localizedDescription.UTF8String); return 3; }
    [res getBytes:px bytesPerRow:W * 4 fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0];
    uint32_t wl = pass == 1 ? pack(A[0], A[1], A[2]) : pack(D[0], D[1], D[2]);
    uint32_t wr = pass == 1 ? pack(B[0], B[1], B[2]) : wl;
    int bad = 0;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
      uint32_t want = x < W / 2 ? wl : wr, got = px[(size_t)y * W + x];
      if (got != want) { if (bad < 3) printf("iter %d pass %d: (%d,%d) got %08x want %08x\n", it, pass, x, y, got, want); bad++; }
    }
    bad_total += bad;
  }
  printf("bigreuse %dx%d 4x: %d iterations x 2 passes, avg %.2f ms per pass (alloc+draw+resolve), %d bad pixels -> %s\n",
         W, H, iters, tsum * 1000 / (iters * 2), bad_total, bad_total ? "MISMATCH" : "OK");
  return bad_total ? 1 : 0;
} }
