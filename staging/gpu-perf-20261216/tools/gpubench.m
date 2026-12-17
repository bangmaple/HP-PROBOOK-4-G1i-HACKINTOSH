// gpubench: Metal micro and scenario benchmarks for XeMTL (Arc 140T). Our own code, no downloads.
// build: clang -fobjc-arc -O2 -o gpubench gpubench.m -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo
// usage: gpubench micro            submit latency, dispatch cost, FMA, bandwidth, fill, sample (linear vs tiled), uploads,
//                                  new-surface import, render-to-surface; one line per test
//        gpubench compile          unique shader compile + pipeline, then the same again (in-process and disk cache)
//        gpubench combined [s] [tiles] [vfmt]
//                                  "video playing + scrolling": every 16.7 ms a NV12 4K frame (decoder pool of 4, seed moves),
//                                  a scrolled 1920x1200 BGRA surface (CPU raster, whole surface rewritten) and [tiles] fresh
//                                  512x512 tile surfaces (Chrome CPU raster churn), composited by a render pass into one of 3
//                                  IOSurface framebuffers (WindowServer). Reports frame time percentiles, misses > 16.7 ms,
//                                  per-phase time and GT clock. vfmt: nv12 (default), bgra (video as single plane), none.
// Exit 0 = values checked OK (render-to-surface and combined compare pixels).
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <CoreVideo/CoreVideo.h>
#import <sys/resource.h>
#import <sys/sysctl.h>
#import <mach/mach_time.h>
#import <stdio.h>
#import <stdlib.h>
#import "xemtl_load.h"
#import <string.h>
#import <unistd.h>

static double now_ms(void) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return mach_absolute_time() * (double)tb.numer / tb.denom / 1e6; }
static double cpu_ms(void) { struct rusage u; getrusage(RUSAGE_SELF, &u);
    return (u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1e3 + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e3; }
static int gt_act(void) { int v = 0; size_t n = sizeof v; return sysctlbyname("debug.xegfx_gt_act", &v, &n, NULL, 0) ? -1 : v; }
static int cmpd(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static double pct(double *v, int n, double p) { if (n <= 0) return 0; qsort(v, n, sizeof *v, cmpd); int i = (int)(p * (n - 1) + 0.5); return v[i]; }

static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLLibrary> lib;
static const char *kSrc =
"#include <metal_stdlib>\nusing namespace metal;\n"
"struct VO { float4 p [[position]]; float2 uv; };\n"
"vertex VO vq(uint v [[vertex_id]], constant float4 *r [[buffer(0)]]) {\n"   // r = x0,y0,x1,y1 in NDC
"  float2 t = float2((v & 1) ? 1.0 : 0.0, (v & 2) ? 1.0 : 0.0); VO o;\n"
"  o.p = float4(mix(r->x, r->z, t.x), mix(r->y, r->w, t.y), 0, 1); o.uv = float2(t.x, 1.0 - t.y); return o; }\n"
"fragment float4 fcol(VO i [[stage_in]]) { return float4(i.uv, 0.5, 0.25); }\n"
"fragment float4 ftex(VO i [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(filter::linear);\n"
"  return t.sample(s, i.uv); }\n"
"fragment float4 fyuv(VO i [[stage_in]], texture2d<float> y [[texture(0)]], texture2d<float> c [[texture(1)]]) {\n"
"  constexpr sampler s(filter::linear); float Y = y.sample(s, i.uv).r - 0.0625; float2 C = c.sample(s, i.uv).rg - 0.5;\n"
"  return float4(1.164*Y + 1.596*C.y, 1.164*Y - 0.392*C.x - 0.813*C.y, 1.164*Y + 2.017*C.x, 1); }\n"
"kernel void kempty(device uint *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { if (i == 0xffffffff) o[0] = 1; }\n"
"kernel void kfma(device float4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
"  float4 a = float4(i) * 1e-7, b = float4(0.999, 0.998, 0.997, 0.996), c = float4(1e-3);\n"
"  for (int k = 0; k < 256; k++) { a = fma(a, b, c); c = fma(c, b, a); } o[i] = a + c; }\n"   // 512 fma4 = 4096 flop/thread
"kernel void kcopy(device const float4 *s [[buffer(0)]], device float4 *d [[buffer(1)]], uint i [[thread_position_in_grid]]) { d[i] = s[i]; }\n"
"kernel void kread(texture2d<float, access::read> t [[texture(0)]], device float4 *o [[buffer(0)]], constant uint2 *p [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = t.read(p[i]); }\n";

static id<MTLComputePipelineState> cps(NSString *n) { NSError *e; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:n] error:&e];
    if (!p) { printf("pipeline %s failed: %s\n", n.UTF8String, e.description.UTF8String); exit(2); } return p; }
static id<MTLRenderPipelineState> rps(NSString *f, MTLPixelFormat pf, BOOL blend) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"vq"]; d.fragmentFunction = [lib newFunctionWithName:f];
    d.colorAttachments[0].pixelFormat = pf;
    if (blend) { d.colorAttachments[0].blendingEnabled = YES; d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
    NSError *e; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&e];
    if (!p) { printf("render pipeline %s failed: %s\n", f.UTF8String, e.description.UTF8String); exit(2); } return p; }
static void quad(id<MTLRenderCommandEncoder> re, float x0, float y0, float x1, float y1) {
    float r[4] = { x0, y0, x1, y1 }; [re setVertexBytes:r length:sizeof r atIndex:0];
    [re drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; }
static IOSurfaceRef mksurf(int w, int h) {
    NSDictionary *p = @{ (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4,
                         (id)kIOSurfaceBytesPerRow: @(((w * 4) + 63) & ~63), (id)kIOSurfacePixelFormat: @(kCVPixelFormatType_32BGRA) };
    return IOSurfaceCreate((__bridge CFDictionaryRef)p); }
static id<MTLTexture> surftex(IOSurfaceRef s, int w, int h, MTLTextureUsage u) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    d.usage = u; d.storageMode = MTLStorageModeShared; return [dev newTextureWithDescriptor:d iosurface:s plane:0]; }
static id<MTLTexture> privtex(int w, int h, MTLTextureUsage u) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    d.usage = u; d.storageMode = MTLStorageModePrivate; return [dev newTextureWithDescriptor:d]; }
static double run_cb(void (^enc)(id<MTLCommandBuffer>)) {   // wall ms commit -> completed
    id<MTLCommandBuffer> cb = [q commandBuffer]; enc(cb); double t = now_ms(); [cb commit]; [cb waitUntilCompleted];
    if (cb.status == MTLCommandBufferStatusError) printf("  command buffer error: %s\n", cb.error.description.UTF8String);
    return now_ms() - t; }
static double best_of(int n, double (^f)(void)) { double b = 1e30; for (int i = 0; i < n; i++) { double t = f(); if (t < b) b = t; } return b; }

static int micro(void) {
    int bad = 0;
    // 1. submit latency: empty command buffer commit -> completed
    { double v[200]; for (int i = 0; i < 200; i++) v[i] = run_cb(^(id<MTLCommandBuffer> cb) { (void)cb; });
      double c0 = cpu_ms(), t0 = now_ms(); id<MTLCommandBuffer> last;
      for (int i = 0; i < 200; i++) { last = [q commandBuffer]; [last commit]; } [last waitUntilCompleted];
      printf("submit: empty cb round trip med %.3f ms p90 %.3f; 200 back-to-back %.1f us/cb (CPU %.1f us/cb)\n", pct(v, 200, .5), pct(v, 200, .9),
             (now_ms() - t0) * 1e3 / 200, (cpu_ms() - c0) * 1e3 / 200); }
    id<MTLComputePipelineState> pe = cps(@"kempty"), pf = cps(@"kfma"), pc = cps(@"kcopy");
    id<MTLBuffer> small = [dev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
    // 2. dispatch cost: one tiny dispatch round trip, and 1000 tiny dispatches in one encoder
    { double v[100]; for (int i = 0; i < 100; i++) v[i] = run_cb(^(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
          [ce setComputePipelineState:pe]; [ce setBuffer:small offset:0 atIndex:0]; [ce dispatchThreads:MTLSizeMake(64,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)]; [ce endEncoding]; });
      double c0 = cpu_ms();
      double t = best_of(3, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
          [ce setComputePipelineState:pe]; [ce setBuffer:small offset:0 atIndex:0];
          for (int i = 0; i < 1000; i++) [ce dispatchThreads:MTLSizeMake(64,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)]; [ce endEncoding]; }); });
      printf("dispatch: 1-dispatch cb med %.3f ms; 1000 dispatches/cb %.2f us each GPU+submit (encode CPU %.2f us each incl. 3 runs)\n",
             pct(v, 100, .5), t, (cpu_ms() - c0) * 1e3 / 3000); }
    // 3. FMA throughput
    { const NSUInteger n = 1 << 20; id<MTLBuffer> o = [dev newBufferWithLength:n * 16 options:MTLResourceStorageModePrivate];
      int g0 = gt_act();
      double t = best_of(5, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
          [ce setComputePipelineState:pf]; [ce setBuffer:o offset:0 atIndex:0]; [ce dispatchThreads:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(256,1,1)]; [ce endEncoding]; }); });
      printf("fma: %.0f GFLOPS fp32 (%.2f ms for %.1f GFLOP; GT act %d -> %d MHz)\n", n * 4096.0 / t / 1e6, t, n * 4096.0 / 1e9, g0, gt_act()); }
    // 4. bandwidth: compute copy and blit copy of 256 MB, private and shared
    for (int sh = 0; sh < 2; sh++) {
      const NSUInteger n = 256u << 20; MTLResourceOptions ro = sh ? MTLResourceStorageModeShared : MTLResourceStorageModePrivate;
      id<MTLBuffer> a = [dev newBufferWithLength:n options:ro], b = [dev newBufferWithLength:n options:ro];
      double tc = best_of(4, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
          [ce setComputePipelineState:pc]; [ce setBuffer:a offset:0 atIndex:0]; [ce setBuffer:b offset:0 atIndex:1];
          [ce dispatchThreads:MTLSizeMake(n / 16,1,1) threadsPerThreadgroup:MTLSizeMake(256,1,1)]; [ce endEncoding]; }); });
      double tb = best_of(4, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
          [be copyFromBuffer:a sourceOffset:0 toBuffer:b destinationOffset:0 size:n]; [be endEncoding]; }); });
      double tf = best_of(4, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
          [be fillBuffer:b range:NSMakeRange(0, n) value:0x5a]; [be endEncoding]; }); });
      printf("bandwidth %s 256 MB: compute copy %.1f GB/s (r+w), blit copy %.1f GB/s (r+w), blit fill %.1f GB/s\n", sh ? "shared " : "private",
             2.0 * n / tc / 1e6, 2.0 * n / tb / 1e6, n / tf / 1e6);
    }
    // 5/6. fill and sample: private (driver's choice of tiling) vs IOSurface (linear host pages) render targets and sources
    { const int W = 1920, H = 1200, L = 20;
      id<MTLRenderPipelineState> rcol = rps(@"fcol", MTLPixelFormatBGRA8Unorm, YES), rtex = rps(@"ftex", MTLPixelFormatBGRA8Unorm, NO);
      IOSurfaceRef s1 = mksurf(W, H), s2 = mksurf(W, H);
      id<MTLTexture> rtP = privtex(W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead), rtS = surftex(s1, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
      id<MTLTexture> srcP = privtex(W, H, MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget), srcS = surftex(s2, W, H, MTLTextureUsageShaderRead);
      // linear images in other memory: a private buffer, a shared buffer, and page-aligned malloc memory (host import, like IOSurface)
      const size_t lbpr = ((W * 4) + 255) & ~255, lsz = lbpr * H; void *hostmem = NULL; posix_memalign(&hostmem, 16384, (lsz + 16383) & ~16383);
      id<MTLBuffer> lbP = [dev newBufferWithLength:lsz options:MTLResourceStorageModePrivate], lbS = [dev newBufferWithLength:lsz options:MTLResourceStorageModeShared],
          lbH = [dev newBufferWithBytesNoCopy:hostmem length:(lsz + 16383) & ~16383 options:MTLResourceStorageModeShared deallocator:nil];
      MTLTextureDescriptor *ld = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
      ld.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; ld.storageMode = MTLStorageModePrivate;
      id<MTLTexture> rtLP = [lbP newTextureWithDescriptor:ld offset:0 bytesPerRow:lbpr]; ld.storageMode = MTLStorageModeShared;
      id<MTLTexture> rtLS = [lbS newTextureWithDescriptor:ld offset:0 bytesPerRow:lbpr], rtLH = lbH ? [lbH newTextureWithDescriptor:ld offset:0 bytesPerRow:lbpr] : nil;
      id<MTLTexture> rtSh = [dev newTextureWithDescriptor:ld];
      id<MTLTexture> rts[6] = { rtP, rtS, rtLP, rtLS, rtLH, rtSh }, srcs[2] = { srcP, srcS };
      const char *nm[6] = { "private", "IOSurface", "lin-privbuf", "lin-shrdbuf", "lin-hostptr", "shared-tex" };
      for (int r = 0; r < 6; r++) {
          if (!rts[r]) { printf("render target %s: not created\n", nm[r]); continue; }
          if (r >= 2 && !getenv("GB_ALLRT")) { id<MTLTexture> rt = rts[r];
              double tf = best_of(4, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
                  rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
                  id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:rcol];
                  for (int i = 0; i < L; i++) quad(re, -1, -1, 1, 1); [re endEncoding]; }); });
              printf("fill (blend) into %-11s 1920x1200 x%d: %.2f Gpix/s (%.2f ms)\n", nm[r], L, (double)W * H * L / tf / 1e6, tf);
              continue; }
          id<MTLTexture> rt = rts[r];
          double tf = best_of(4, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
              rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
              id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:rcol];
              for (int i = 0; i < L; i++) quad(re, -1, -1, 1, 1); [re endEncoding]; }); });
          printf("fill (blend) into %-9s 1920x1200 x%d: %.2f Gpix/s (%.2f ms)\n", nm[r], L, (double)W * H * L / tf / 1e6, tf);
          for (int s = 0; s < 2; s++) {
              id<MTLTexture> src = srcs[s];
              double ts = best_of(4, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
                  rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionDontCare; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
                  id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:rtex]; [re setFragmentTexture:src atIndex:0];
                  for (int i = 0; i < L; i++) quad(re, -1, -1, 1, 1); [re endEncoding]; }); });
              printf("sample %-9s -> %-9s 1920x1200 x%d: %.2f Gtex/s (%.2f ms, %.2f ms per full-screen layer)\n", nm[s], nm[r], L, (double)W * H * L / ts / 1e6, ts, ts / L);
          }
      }
      // 7. uploads: replaceRegion into a shared texture, buffer->private texture blit
      { id<MTLTexture> sh; MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
        d.storageMode = MTLStorageModeShared; d.usage = MTLTextureUsageShaderRead; sh = [dev newTextureWithDescriptor:d];
        uint8_t *px = malloc((size_t)W * H * 4); memset(px, 0x33, (size_t)W * H * 4);
        double v[40], c0 = cpu_ms(); for (int i = 0; i < 40; i++) { px[i] = i; double t = now_ms(); [sh replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:px bytesPerRow:W * 4]; v[i] = now_ms() - t; }
        double cr = (cpu_ms() - c0) / 40;
        id<MTLBuffer> ub = [dev newBufferWithBytes:px length:(size_t)W * H * 4 options:MTLResourceStorageModeShared];
        double tb = best_of(5, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
            [be copyFromBuffer:ub sourceOffset:0 sourceBytesPerRow:W * 4 sourceBytesPerImage:(size_t)W * H * 4 sourceSize:MTLSizeMake(W, H, 1) toTexture:srcP destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
            [be endEncoding]; }); });
        printf("upload 1920x1200 BGRA: replaceRegion(shared tex) med %.2f ms (CPU %.2f ms); buffer->private texture blit %.2f ms (%.1f GB/s)\n",
               pct(v, 40, .5), cr, tb, W * H * 4.0 / tb / 1e6);
        free(px); }
      // 8. new-surface churn: fresh IOSurface + texture + one sampled draw, per surface (Chrome CPU-raster tiles)
      for (int sz = 0; sz < 2; sz++) { const int tw = sz ? 1920 : 512, th = sz ? 1200 : 512; double v[60], c0 = cpu_ms();
        for (int i = 0; i < 60; i++) @autoreleasepool { double t = now_ms(); IOSurfaceRef s = mksurf(tw, th);
            IOSurfaceLock(s, 0, NULL); memset(IOSurfaceGetBaseAddress(s), i, IOSurfaceGetAllocSize(s)); IOSurfaceUnlock(s, 0, NULL);
            id<MTLTexture> tx = surftex(s, tw, th, MTLTextureUsageShaderRead);
            run_cb(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
                rp.colorAttachments[0].texture = rtP; rp.colorAttachments[0].loadAction = MTLLoadActionLoad; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
                id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:rtex]; [re setFragmentTexture:tx atIndex:0];
                quad(re, -1, -1, -0.5, -0.5); [re endEncoding]; });
            tx = nil; CFRelease(s); v[i] = now_ms() - t; }
        printf("new surface %dx%d (create+fill+texture+draw+free): med %.2f ms p90 %.2f (CPU %.2f ms each)\n", tw, th, pct(v, 60, .5), pct(v, 60, .9), (cpu_ms() - c0) / 60); }
      // 9. render-to-surface + CPU read (an app drawing into an IOSurface that another process shows)
      { double v[40]; int errs = 0;
        for (int i = 0; i < 40; i++) { const float g = (i % 10) / 10.0f; double t = now_ms();
            run_cb(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
                rp.colorAttachments[0].texture = rtS; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(0, g, 0, 1);
                rp.colorAttachments[0].storeAction = MTLStoreActionStore; [[cb renderCommandEncoderWithDescriptor:rp] endEncoding]; });
            IOSurfaceLock(s1, kIOSurfaceLockReadOnly, NULL); const uint8_t *b = IOSurfaceGetBaseAddress(s1);
            const size_t bpr = IOSurfaceGetBytesPerRow(s1); const uint8_t want = (uint8_t)(g * 255 + 0.5);
            const uint8_t got = b[(H - 1) * bpr + (W - 1) * 4 + 1]; if (abs((int)got - want) > 1 && errs++ < 3) printf("  render-to-surface MISMATCH frame %d: G %u want %u\n", i, got, want);
            IOSurfaceUnlock(s1, kIOSurfaceLockReadOnly, NULL); v[i] = now_ms() - t; }
        printf("render-to-surface 1920x1200 clear + CPU read back: med %.2f ms p90 %.2f, %s\n", pct(v, 40, .5), pct(v, 40, .9), errs ? "VALUES WRONG" : "values OK");
        bad += errs != 0; }
      CFRelease(s1); CFRelease(s2);
    }
    return bad;
}

static int compile_test(void) {
    char src[2048]; const unsigned salt = (unsigned)getpid() * 2654435761u ^ (unsigned)mach_absolute_time();
    const char *body = "#include <metal_stdlib>\nusing namespace metal;\nkernel void k(device float4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
        "  float4 a = float4(i) * %u.0e-9; for (int k = 0; k < 64; k++) a = sin(a) * 1.0001 + cos(a.yzwx) * %u.0e-6; o[i] = a; }\n"
        "struct VO { float4 p [[position]]; float2 uv; };\nvertex VO v(uint id [[vertex_id]]) { VO o; o.p = float4(float(id & 1), float(id >> 1), 0, 1) * %u.0e-9; o.uv = o.p.xy; return o; }\n"
        "fragment float4 f(VO i [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(filter::linear); return t.sample(s, i.uv) * %u.0e-9 + float4(i.uv, 0, 1); }\n";
    for (int pass = 0; pass < 3; pass++) {   // 0 = new source, 1 = same source again (in-process cache), 2 = fixed source (disk cache across runs)
        snprintf(src, sizeof src, body, pass == 2 ? 7u : salt, pass == 2 ? 7u : salt, pass == 2 ? 7u : salt, pass == 2 ? 7u : salt);
        NSError *e; double t0 = now_ms();
        id<MTLLibrary> l = [dev newLibraryWithSource:@(src) options:nil error:&e]; double t1 = now_ms();
        id<MTLComputePipelineState> cp = [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e]; double t2 = now_ms();
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [l newFunctionWithName:@"v"]; d.fragmentFunction = [l newFunctionWithName:@"f"];
        d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        id<MTLRenderPipelineState> rp = [dev newRenderPipelineStateWithDescriptor:d error:&e]; double t3 = now_ms();
        printf("compile %-26s library %.1f ms, compute pipeline %.1f ms, render pipeline %.1f ms%s\n",
               pass == 0 ? "(new source):" : pass == 1 ? "(same source again):" : "(fixed source, disk cache):", t1 - t0, t2 - t1, t3 - t2, (!l || !cp || !rp) ? "  FAILED" : "");
        if (!l || !cp || !rp) return 1;
    }
    return 0;
}

// ---- combined: video + scrolling + composite at 60 Hz ----
static int load(double secs, int layers) {
    const int W = 1920, H = 1200; IOSurfaceRef s = mksurf(W, H); id<MTLTexture> rt = surftex(s, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
    id<MTLRenderPipelineState> rcol = rps(@"fcol", MTLPixelFormatBGRA8Unorm, YES); double t0 = now_ms(); long n = 0; id<MTLCommandBuffer> last = nil;
    while (now_ms() - t0 < secs * 1000) @autoreleasepool {
        id<MTLCommandBuffer> cb = [q commandBuffer]; MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
        rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionLoad; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:rcol];
        for (int i = 0; i < layers; i++) quad(re, -1, -1, 1, 1); [re endEncoding]; [cb commit];
        if (last) [last waitUntilCompleted]; last = cb; n++; }
    [last waitUntilCompleted];
    printf("load: %ld command buffers of %d layers in %.1f s (%.1f ms each)\n", n, layers, secs, secs * 1000 / n);
    CFRelease(s); return 0;
}
// stress: 2 threads, each: new NV12 1920x1080 surface per iteration with its own content, plane textures, a compute
// read of both planes, commit, drop the textures and the surface at once (no wait), check the values when it completes.
// Exercises async surface-in against texture/surface lifetime and concurrent queues.
static int stress(int iters) {
    id<MTLComputePipelineState> prd = cps(@"kread"); __block int errs = 0;
    dispatch_group_t g = dispatch_group_create();
    for (int th = 0; th < 2; th++) dispatch_group_async(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        id<MTLCommandQueue> tq = [dev newCommandQueue];
        for (int i = 0; i < iters; i++) @autoreleasepool {
            const int W = 1920, H = 1080; CVPixelBufferRef pb = NULL;
            NSDictionary *attr = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
            CVPixelBufferCreate(NULL, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)attr, &pb);
            IOSurfaceRef s = CVPixelBufferGetIOSurface(pb); const uint8_t vy = (uint8_t)(i * 7 + th * 101), vc = (uint8_t)(i * 13 + th * 37 + 1);
            IOSurfaceLock(s, 0, NULL);
            memset(IOSurfaceGetBaseAddressOfPlane(s, 0), vy, IOSurfaceGetBytesPerRowOfPlane(s, 0) * H);
            memset(IOSurfaceGetBaseAddressOfPlane(s, 1), vc, IOSurfaceGetBytesPerRowOfPlane(s, 1) * H / 2);
            IOSurfaceUnlock(s, 0, NULL);
            id<MTLTexture> t[2]; MTLPixelFormat pf[2] = { MTLPixelFormatR8Unorm, MTLPixelFormatRG8Unorm };
            for (int p = 0; p < 2; p++) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf[p] width:W >> p height:H >> p mipmapped:NO];
                d.usage = MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeShared; t[p] = [dev newTextureWithDescriptor:d iosurface:s plane:p]; }
            id<MTLBuffer> o = [dev newBufferWithLength:2 * 4 * 16 options:MTLResourceStorageModeShared], pt = [dev newBufferWithLength:2 * 4 * 8 options:MTLResourceStorageModeShared];
            uint32_t *pp = pt.contents; const uint32_t xy[8] = { 0, 0, W / 2 - 1, H / 2 - 1, 7, H / 2 - 1, W / 2 - 1, 3 };
            for (int k = 0; k < 8; k++) pp[k] = xy[k]; memcpy(pp + 8, xy, sizeof xy);
            id<MTLCommandBuffer> cb = [tq commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder]; [ce setComputePipelineState:prd];
            for (int p = 0; p < 2; p++) { [ce setTexture:t[p] atIndex:0]; [ce setBuffer:o offset:p * 64 atIndex:0]; [ce setBuffer:pt offset:p * 32 atIndex:1];
                [ce dispatchThreads:MTLSizeMake(4,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)]; }
            [ce endEncoding]; [cb commit];
            t[0] = t[1] = nil; CVPixelBufferRelease(pb);   // drop everything while the GPU may still be copying
            [cb waitUntilCompleted];
            const float *r = o.contents;
            for (int k = 0; k < 4; k++) {
                if ((unsigned)(r[k * 4] * 255 + .5) != vy || (unsigned)(r[16 + k * 4] * 255 + .5) != vc || (unsigned)(r[16 + k * 4 + 1] * 255 + .5) != vc) {
                    if (__sync_fetch_and_add(&errs, 1) < 4) printf("  stress MISMATCH thread %d iter %d point %d: Y %.0f want %u, CbCr %.0f/%.0f want %u\n", th, i, k,
                        r[k * 4] * 255, vy, r[16 + k * 4] * 255, r[16 + k * 4 + 1] * 255, vc); break; } }
        } });
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
    printf("stress: 2 threads x %d new NV12 surfaces (upload, sample, drop): %s\n", iters, errs ? "VALUES WRONG" : "values OK");
    return errs != 0;
}
static int combined(double secs, int tiles, const char *vfmt) {
    const int W = 1920, H = 1200, VW = 3840, VH = 2160, NV = 4, NFB = 3;
    const int nv12 = !strcmp(vfmt, "nv12"), novideo = !strcmp(vfmt, "none");
    id<MTLRenderPipelineState> ryuv = rps(@"fyuv", MTLPixelFormatBGRA8Unorm, NO), rtex = rps(@"ftex", MTLPixelFormatBGRA8Unorm, NO),
        rtexb = rps(@"ftex", MTLPixelFormatBGRA8Unorm, YES);
    id<MTLComputePipelineState> prd = cps(@"kread");
    CVPixelBufferRef vpb[NV]; id<MTLTexture> vy[NV], vc[NV];
    for (int i = 0; i < NV && !novideo; i++) {
        NSDictionary *attr = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
        CVPixelBufferCreate(NULL, VW, VH, nv12 ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attr, &vpb[i]);
        IOSurfaceRef s = CVPixelBufferGetIOSurface(vpb[i]);
        IOSurfaceLock(s, 0, NULL);
        if (nv12) { memset(IOSurfaceGetBaseAddressOfPlane(s, 0), 0x80, IOSurfaceGetBytesPerRowOfPlane(s, 0) * VH); memset(IOSurfaceGetBaseAddressOfPlane(s, 1), 0x80, IOSurfaceGetBytesPerRowOfPlane(s, 1) * VH / 2); }
        else memset(IOSurfaceGetBaseAddress(s), 0x80, IOSurfaceGetAllocSize(s));
        IOSurfaceUnlock(s, 0, NULL);
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:nv12 ? MTLPixelFormatR8Unorm : MTLPixelFormatBGRA8Unorm width:VW height:VH mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeShared; vy[i] = [dev newTextureWithDescriptor:d iosurface:s plane:0];
        if (nv12) { d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG8Unorm width:VW / 2 height:VH / 2 mipmapped:NO];
            d.usage = MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeShared; vc[i] = [dev newTextureWithDescriptor:d iosurface:s plane:1]; }
    }
    IOSurfaceRef page = mksurf(W, H); id<MTLTexture> pageT = surftex(page, W, H, MTLTextureUsageShaderRead);
    uint8_t *content = malloc((size_t)H * 2 * IOSurfaceGetBytesPerRow(page)); const size_t pbpr = IOSurfaceGetBytesPerRow(page);
    for (int y = 0; y < H * 2; y++) memset(content + (size_t)y * pbpr, (y * 3) & 0xff, pbpr);   // a tall "page" to scroll through
    IOSurfaceRef fb[NFB]; id<MTLTexture> fbT[NFB];
    for (int i = 0; i < NFB; i++) { fb[i] = mksurf(W, H); fbT[i] = surftex(fb[i], W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead); }
    id<MTLBuffer> rdo = [dev newBufferWithLength:256 options:MTLResourceStorageModeShared], rdp = [dev newBufferWithLength:64 options:MTLResourceStorageModeShared];
    const int nf = (int)(secs * 60); double *ft = calloc(nf, sizeof(double)), *tup = calloc(nf, sizeof(double)), *tenc = calloc(nf, sizeof(double)), *tgpu = calloc(nf, sizeof(double)), *tcom = calloc(nf, sizeof(double));
    int miss = 0, errs = 0, gmin = 99999, gmax = 0; double gsum = 0; id<MTLCommandBuffer> prev = nil; int vr = 0;
    const double period = 1000.0 / 60; double next = now_ms() + period, c0 = cpu_ms(), w0 = now_ms();
    for (int f = 0; f < nf; f++) @autoreleasepool {
        const double fs = now_ms();
        // video decoder: next pool buffer, new picture (one changed row per plane; seed moves)
        const int vi = f % NV;
        if (!novideo) { IOSurfaceRef s = CVPixelBufferGetIOSurface(vpb[vi]); IOSurfaceLock(s, 0, NULL);
            if (nv12) { memset((uint8_t *)IOSurfaceGetBaseAddressOfPlane(s, 0) + (f % VH) * IOSurfaceGetBytesPerRowOfPlane(s, 0), f & 0xff, VW);
                        memset((uint8_t *)IOSurfaceGetBaseAddressOfPlane(s, 1) + (f % (VH / 2)) * IOSurfaceGetBytesPerRowOfPlane(s, 1), f & 0xff, VW); }
            else memset((uint8_t *)IOSurfaceGetBaseAddress(s) + (f % VH) * IOSurfaceGetBytesPerRow(s), f & 0xff, VW * 4);
            IOSurfaceUnlock(s, 0, NULL); }
        // scrolling app (CPU raster): rewrite the whole visible page at a new scroll offset
        const int off = (f * 8) % H; IOSurfaceLock(page, 0, NULL); memcpy(IOSurfaceGetBaseAddress(page), content + (size_t)off * pbpr, (size_t)H * pbpr); IOSurfaceUnlock(page, 0, NULL);
        // fresh tile surfaces (Chrome CPU raster tiles)
        NSMutableArray *tt = [NSMutableArray array]; IOSurfaceRef ts[16] = { 0 };
        for (int t = 0; t < tiles && t < 16; t++) { ts[t] = mksurf(512, 512); IOSurfaceLock(ts[t], 0, NULL); memset(IOSurfaceGetBaseAddress(ts[t]), (f + t) & 0xff, IOSurfaceGetAllocSize(ts[t])); IOSurfaceUnlock(ts[t], 0, NULL);
            [tt addObject:surftex(ts[t], 512, 512, MTLTextureUsageShaderRead)]; }
        const double t1 = now_ms(); tup[f] = t1 - fs;
        // WindowServer: composite video (back), page (front, half screen), tiles into framebuffer f % 3
        id<MTLCommandBuffer> cb = [q commandBuffer];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = fbT[f % NFB];
        rp.colorAttachments[0].loadAction = MTLLoadActionDontCare; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
        if (!novideo) { if (nv12) { [re setRenderPipelineState:ryuv]; [re setFragmentTexture:vy[vi] atIndex:0]; [re setFragmentTexture:vc[vi] atIndex:1]; }
                        else { [re setRenderPipelineState:rtex]; [re setFragmentTexture:vy[vi] atIndex:0]; }
                        quad(re, -1, -1, 1, 1); }
        [re setRenderPipelineState:rtex]; [re setFragmentTexture:pageT atIndex:0]; quad(re, 0, -1, 1, 1); [re setRenderPipelineState:rtexb];
        for (int t = 0; t < (int)tt.count; t++) { [re setFragmentTexture:tt[t] atIndex:0]; float x = -1 + 0.25f * (t % 4), y = -1 + 0.4f * (t / 4); quad(re, x, y, x + 0.25f, y + 0.4f); }
        [re endEncoding];
        // check: read the framebuffer's top-right pixel (the page: row `off`, value (off*3)&0xff in all channels)
        id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder]; [ce setComputePipelineState:prd]; [ce setTexture:fbT[f % NFB] atIndex:0];
        uint32_t *p = rdp.contents; p[0] = W - 1; p[1] = 0; [ce setBuffer:rdo offset:0 atIndex:0]; [ce setBuffer:rdp offset:0 atIndex:1];
        [ce dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [ce endEncoding];
        const double t1b = now_ms(); [cb commit]; const double t2 = now_ms(); tenc[f] = t1b - t1; tcom[f] = t2 - t1b;
        [cb waitUntilCompleted]; tgpu[f] = now_ms() - t2;   // WindowServer waits for its frame before handing it to the display
        { const float *o = rdo.contents; const unsigned want = (unsigned)((off * 3) & 0xff), got = (unsigned)(o[1] * 255 + 0.5);
          if (abs((int)got - (int)want) > 2 && errs++ < 4) printf("  composite MISMATCH frame %d: page pixel %u want %u\n", f, got, want); }
        for (int t = 0; t < 16; t++) if (ts[t]) CFRelease(ts[t]);
        const int g = gt_act(); if (g > 0) { gsum += g; gmin = g < gmin ? g : gmin; gmax = g > gmax ? g : gmax; }
        ft[f] = now_ms() - fs; if (ft[f] > period) miss++;
        (void)prev; (void)vr;
        double w = next - now_ms(); if (w > 0) usleep((useconds_t)(w * 1000)); next += period; if (now_ms() > next) next = now_ms() + period;
    }
    const double cpu = cpu_ms() - c0, wall = now_ms() - w0;
    printf("combined %s video, %d tiles/frame, %d frames: frame med %.2f p90 %.2f p99 %.2f max %.2f ms; misses (>16.7 ms) %d (%.1f%%)\n",
           vfmt, tiles, nf, pct(ft, nf, .5), pct(ft, nf, .9), pct(ft, nf, .99), pct(ft, nf, 1), miss, 100.0 * miss / nf);
    printf("  commit (surface-in happens here) med %.2f p90 %.2f p99 %.2f max %.2f ms\n", pct(tcom, nf, .5), pct(tcom, nf, .9), pct(tcom, nf, .99), pct(tcom, nf, 1));
    printf("  phases med/p90: CPU writes+tiles %.2f/%.2f, encode %.2f/%.2f, commit->GPU done %.2f/%.2f ms; process CPU %.1f%% of a core; GT act avg %.0f (%d-%d) MHz; %s\n",
           pct(tup, nf, .5), pct(tup, nf, .9), pct(tenc, nf, .5), pct(tenc, nf, .9), pct(tgpu, nf, .5), pct(tgpu, nf, .9), 100 * cpu / wall, gsum / nf, gmin, gmax,
           errs ? "VALUES WRONG" : "values OK");
    return errs != 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        dev = xemtl_device(); if (!dev) { printf("no Metal device\n"); return 2; }
        printf("device %s, pid %d, GT act %d MHz\n", dev.name.UTF8String, getpid(), gt_act());
        q = [dev newCommandQueue]; NSError *e; lib = [dev newLibraryWithSource:@(kSrc) options:nil error:&e];
        if (!lib) { printf("library failed: %s\n", e.description.UTF8String); return 2; }
        const char *m = argc > 1 ? argv[1] : "micro";
        int r = !strcmp(m, "micro") ? micro() : !strcmp(m, "compile") ? compile_test()
              : !strcmp(m, "stress") ? stress(argc > 2 ? atoi(argv[2]) : 200)
              : !strcmp(m, "load") ? load(argc > 2 ? atof(argv[2]) : 10, argc > 3 ? atoi(argv[3]) : 10)
              : !strcmp(m, "combined") ? combined(argc > 2 ? atof(argv[2]) : 10, argc > 3 ? atoi(argv[3]) : 4, argc > 4 ? argv[4] : "nv12") : 2;
        printf(r ? "RESULT: FAIL (%d)\n" : "RESULT: PASS\n", r);
        return r;
    }
}
