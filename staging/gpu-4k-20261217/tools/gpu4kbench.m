// gpu4kbench: per-head-size composite cost (linear vs Tile4 vs Tile4+de-tile), CPU/GPU frame copy, sustained 4K rate. Our code.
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
// ---- gpu4kbench: what a WindowServer-like composite costs per head size and render-target layout ----
// One "frame" = wallpaper (full screen, sampled from a private texture) + 3 app windows (each 60 % of the screen,
// sampled from linear IOSurfaces, as app backing stores are) blended on top + one 25 % layer (menu/Dock).
// Targets:  linear   = an IOSurface over host pages (what WindowServer renders the external heads into today)
//           tile4    = a private texture (ANV optimal tiling = Tile4 on Xe-LPG; what the HiDPI panel gets in place)
//           tile4+dt = tile4 then a GPU blit into the linear IOSurface (page-off style de-tile; Tile4 drawing with a
//                      linear scan-out)
//           lin+gcp  = linear, then a GPU blit linear->linear (an X11-style shadow copy done by the GPU, not the CPU)
// Also: CPU copy of one frame (memcpy and non-temporal) = X11 CPU shadow copy cost at that size; sustained 4K frame
// rate per target for [secs] with GT act samples.  Exit 0 = pixel check of the de-tile path passed.
static id<MTLRenderPipelineState> gTex, gTexB;
static void frame(id<MTLCommandBuffer> cb, id<MTLTexture> rt, id<MTLTexture> wall, NSArray<id<MTLTexture>> *win) {
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
    rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    [re setRenderPipelineState:gTex]; [re setFragmentTexture:wall atIndex:0]; quad(re, -1, -1, 1, 1);
    [re setRenderPipelineState:gTexB];
    const float o[3][2] = { { -0.9f, -0.7f }, { -0.6f, -0.4f }, { -0.3f, -0.6f } };
    for (int i = 0; i < 3; i++) { [re setFragmentTexture:win[i] atIndex:0]; quad(re, o[i][0], o[i][1], o[i][0] + 1.55f, o[i][1] + 1.55f); }
    [re setFragmentTexture:win[0] atIndex:0]; quad(re, -1, 0.5f, 1, 1);
    [re endEncoding];
}
static void blit(id<MTLCommandBuffer> cb, id<MTLTexture> from, id<MTLTexture> to, int w, int h) {
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:from sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1)
              toTexture:to destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [be endEncoding];
}
static void nt_copy(void *d, const void *s, size_t n) {   // movnti, like the accel's X11 copy
    long long *dd = d; const long long *ss = s;
    for (size_t i = 0; i < n / 8; i++) __builtin_nontemporal_store(ss[i], &dd[i]);
    __asm__ volatile("sfence" ::: "memory");
}
static int run4k(int argc, char **argv) {
    const double secs = argc > 1 ? atof(argv[1]) : 4.0;
    gTex = rps(@"ftex", MTLPixelFormatBGRA8Unorm, NO); gTexB = rps(@"ftex", MTLPixelFormatBGRA8Unorm, YES);
    const int sizes[5][2] = { { 1920, 1080 }, { 1920, 1200 }, { 3840, 2160 }, { 3840, 2400 }, { 0, 0 } };
    int bad = 0;
    // app windows: linear IOSurfaces 2560x1600, CPU-filled
    NSMutableArray<id<MTLTexture>> *win = [NSMutableArray new];
    for (int i = 0; i < 3; i++) { IOSurfaceRef s = mksurf(2560, 1600); IOSurfaceLock(s, 0, NULL);
        memset(IOSurfaceGetBaseAddress(s), 0x40 + 0x30 * i, IOSurfaceGetAllocSize(s)); IOSurfaceUnlock(s, 0, NULL);
        [win addObject:surftex(s, 2560, 1600, MTLTextureUsageShaderRead)]; }
    for (int k = 0; sizes[k][0]; k++) @autoreleasepool {
        const int W = sizes[k][0], H = sizes[k][1];
        id<MTLTexture> wall = privtex(W, H, MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget);
        IOSurfaceRef s = mksurf(W, H), s2 = mksurf(W, H);
        id<MTLTexture> lin = surftex(s, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
        id<MTLTexture> lin2 = surftex(s2, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
        id<MTLTexture> t4 = privtex(W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
        NSArray<id<MTLTexture>> *w3 = win;
        double tl = best_of(6, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { frame(cb, lin, wall, w3); }); });
        double tt = best_of(6, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { frame(cb, t4, wall, w3); }); });
        double td = best_of(6, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { frame(cb, t4, wall, w3); blit(cb, t4, lin, W, H); }); });
        double tdo = best_of(6, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { blit(cb, t4, lin, W, H); }); });
        double tg = best_of(6, ^{ return run_cb(^(id<MTLCommandBuffer> cb) { blit(cb, lin, lin2, W, H); }); });
        // CPU copies of one frame (cold-ish source: the GPU just wrote it)
        const size_t n = IOSurfaceGetAllocSize(s); void *dst = NULL; posix_memalign(&dst, 4096, n);
        IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); const void *src = IOSurfaceGetBaseAddress(s);
        double c1 = 1e30, c2 = 1e30; for (int r = 0; r < 5; r++) { double t = now_ms(); memcpy(dst, src, n); t = now_ms() - t; if (t < c1) c1 = t;
            t = now_ms(); nt_copy(dst, src, n); t = now_ms() - t; if (t < c2) c2 = t; }
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
        // de-tile correctness: draw a known clear colour into tile4, blit to linear, read back a few pixels
        run_cb(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
            rp.colorAttachments[0].texture = t4; rp.colorAttachments[0].loadAction = MTLLoadActionClear;
            rp.colorAttachments[0].clearColor = MTLClearColorMake(0.2, 0.6, 0.8, 1); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
            [[cb renderCommandEncoderWithDescriptor:rp] endEncoding]; blit(cb, t4, lin, W, H); });
        IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); const uint8_t *b = IOSurfaceGetBaseAddress(s); const size_t bpr = IOSurfaceGetBytesPerRow(s);
        int errs = 0; const int px[3][2] = { { 0, 0 }, { W - 1, H - 1 }, { W / 2 + 7, H - 3 } };
        for (int i = 0; i < 3; i++) { const uint8_t *p = b + (size_t)px[i][1] * bpr + (size_t)px[i][0] * 4;
            if (abs(p[0] - 204) > 1 || abs(p[1] - 153) > 1 || abs(p[2] - 51) > 1) errs++; }
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL); bad += errs != 0;
        printf("%dx%d frame (wall+3 win+bar): linear %.2f ms | tile4 %.2f ms | tile4+detile %.2f ms (detile alone %.2f) | "
               "GPU lin->lin copy %.2f ms | CPU copy %.1f MB memcpy %.2f ms, movnti %.2f ms | detile check %s\n",
               W, H, tl, tt, td, tdo, tg, n / 1048576.0, c1, c2, errs ? "WRONG" : "ok");
        if (W == 3840 && secs > 0) {   // sustained: back-to-back frames, 2 in flight, per target
            id<MTLTexture> tg3[3] = { lin, t4, t4 }; const char *nm[3] = { "linear", "tile4", "tile4+detile" };
            for (int m = 0; m < 3; m++) {
                int frames = 0, gmin = 99999, gmax = 0; long gsum = 0; int gn = 0; double t0 = now_ms(), next = t0;
                id<MTLCommandBuffer> prev = nil;
                while (now_ms() - t0 < secs * 1000) {
                    id<MTLCommandBuffer> cb = [q commandBuffer]; frame(cb, tg3[m], wall, w3); if (m == 2) blit(cb, t4, lin, W, H);
                    [cb commit]; if (prev) [prev waitUntilCompleted]; prev = cb; frames++;
                    if (now_ms() >= next) { int g = gt_act(); if (g > 0) { gsum += g; gn++; if (g < gmin) gmin = g; if (g > gmax) gmax = g; } next += 100; }
                }
                [prev waitUntilCompleted];
                const double el = now_ms() - t0;
                printf("  sustained %dx%d %-12s %.0f frames/s (%.2f ms/frame), GT act avg %ld min %d max %d MHz (%d samples)\n", W, H, nm[m],
                       frames * 1000.0 / el, el / frames, gn ? gsum / gn : 0, gn ? gmin : 0, gmax, gn);
            }
        }
        free(dst); CFRelease(s); CFRelease(s2);
    }
    return bad;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        dev = xemtl_device(); if (!dev) { printf("no Metal device\n"); return 3; }
        q = [dev newCommandQueue]; NSError *e;
        lib = [dev newLibraryWithSource:[NSString stringWithUTF8String:kSrc] options:nil error:&e];
        if (!lib) { printf("library: %s\n", e.description.UTF8String); return 2; }
        printf("device %s, GT act %d MHz\n", dev.name.UTF8String, gt_act());
        return run4k(argc, argv);
    }
}
