// hostrace (core15 copy: prints the producer's commit time) (from vramrace): producer GPU-renders an IOSurface, consumer samples it in another process.
// vramrace (original note): cross-process stale-pixel test for XeMTL's family-VRAM tag (gpu-glitch-20261218).
// Uploader (this process) CPU-fills a global BGRA IOSurface with value v(i), queues a long GPU job, then samples the
// surface (surface-in -> copy pages -> family VRAM, async in 601ea68b) and tells a reader child process to go. The
// child samples the same surface through its own texture: if the uploader already published the VRAM tag, the child
// skips its upload and reads the family VRAM on its own GPU context. Correct = v(i); stale = an older value.
// build: clang -fobjc-arc -O1 -o vramrace vramrace.m -framework Metal -framework Foundation -framework IOSurface -framework IOKit
// usage: GB_DRIVER=<XeMTLDriver> vramrace [iters] [spin]   exit 0 = no stale reads, 1 = stale reads seen
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <spawn.h>
#import <stdio.h>
#import <stdlib.h>
#import <unistd.h>
#import <mach/mach_time.h>
#import "xemtl_load.h"
#import <dlfcn.h>
#import <stdatomic.h>
extern char **environ;
// shader source copied verbatim from gpubench.m: XeMTL here only runs libraries already in its compile cache
static const char *kGB =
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
enum { W = 1024, H = 1024, NPT = 64 };
static double now_ms(void) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return mach_absolute_time() * (double)tb.numer / tb.denom / 1e6; }
static id<MTLComputePipelineState> pipe_(id<MTLDevice> d, const char *n) {
    NSError *e = nil; static id<MTLLibrary> lib; if (!lib) lib = [d newLibraryWithSource:@(kGB) options:nil error:&e];
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@(n)] error:&e];
    if (!p) { printf("pipeline %s failed: %s\n", n, e.description.UTF8String); exit(2); } return p;
}
static void fill(IOSurfaceRef s, unsigned v) {
    IOSurfaceLock(s, 0, NULL); uint32_t *b = IOSurfaceGetBaseAddress(s); size_t row = IOSurfaceGetBytesPerRow(s) / 4;
    const uint32_t px = 0xff000000u | (v << 16) | (v << 8) | v;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) b[y * row + x] = px;
    IOSurfaceUnlock(s, 0, NULL);
}
// sample NPT texels through a texture on s; returns the encoded command buffer (committed)
static id<MTLBuffer> g_pts;
static id<MTLCommandBuffer> sample(id<MTLCommandQueue> q, id<MTLComputePipelineState> rd, id<MTLTexture> t, id<MTLBuffer> out) {
    if (!g_pts) { g_pts = [q.device newBufferWithLength:NPT * 8 options:MTLResourceStorageModeShared]; uint32_t *p = g_pts.contents;
        for (int i = 0; i < NPT; i++) { p[2 * i] = (i * 97u) % W; p[2 * i + 1] = (i * 61u) % H; } }
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:rd]; [ce setTexture:t atIndex:0]; [ce setBuffer:out offset:0 atIndex:0]; [ce setBuffer:g_pts offset:0 atIndex:1];
    [ce dispatchThreads:MTLSizeMake(NPT, 1, 1) threadsPerThreadgroup:MTLSizeMake(NPT, 1, 1)]; [ce endEncoding]; [cb commit]; return cb;
}

// child = producer (like Chrome's GPU process): kfma busy work + a render pass that clears the surface to red=v, commit,
// waitUntilScheduled (what Chrome does before handing the surface to CoreAnimation), then tell the consumer.
static int producer(uint32_t sid, int rfd, int wfd, int useEvent, uint32_t spinN) {
    IOSurfaceRef s = IOSurfaceLookup(sid); if (!s) { printf("producer: lookup %u failed\n", sid); return 2; }
    id<MTLDevice> d = xemtl_device(); id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLComputePipelineState> sp = pipe_(d, "kfma");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [d newTextureWithDescriptor:td iosurface:s plane:0];
    id<MTLBuffer> junk = [d newBufferWithLength:(NSUInteger)spinN * 1024 * 16 options:MTLResourceStorageModePrivate];
    id<MTLSharedEvent> ev = useEvent ? [d newSharedEvent] : nil; uint64_t evv = 0;
    unsigned v; char ok = 'R'; write(wfd, &ok, 1); double csum = 0; int cn = 0, early = 0;
    _Atomic unsigned long *ebd = dlsym(RTLD_DEFAULT, "xg_ebspy_done"), *ebb = dlsym(RTLD_DEFAULT, "xg_ebspy_begun");   // ebspy.dylib interposed: count execbuffers
    while (read(rfd, &v, 4) == 4 && v) @autoreleasepool {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        if (spinN) { id<MTLComputeCommandEncoder> be = [cb computeCommandEncoder]; [be setComputePipelineState:sp]; [be setBuffer:junk offset:0 atIndex:0];
            [be dispatchThreads:MTLSizeMake((NSUInteger)spinN * 1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)]; [be endEncoding]; }
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        rp.colorAttachments[0].clearColor = MTLClearColorMake(v / 255.0, 0.5, 0.25, 1.0);
        [[cb renderCommandEncoderWithDescriptor:rp] endEncoding];
        if (ev) [cb encodeSignalEvent:ev value:++evv];
        unsigned long e0 = ebd ? atomic_load(ebd) : 0, b0 = ebb ? atomic_load(ebb) : 0;
        double c0 = now_ms(); [cb commit]; [cb waitUntilScheduled]; csum += now_ms() - c0; cn++;
        if (ebd && atomic_load(ebd) == e0) { early++; printf("producer: early iter %d (execbuffer %s)\n", cn - 1, atomic_load(ebb) == b0 ? "not begun" : "begun, not returned"); }
        write(wfd, &v, 4);
    }
    printf("producer: commit+waitUntilScheduled avg %.3f ms over %d%s early_scheduled %d\n", cn ? csum / cn : 0, cn, ebd ? "" : " (no ebspy)", early);
    return 0;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        if (argc == 7 && !strcmp(argv[1], "--producer")) return producer((uint32_t)atoi(argv[2]), atoi(argv[3]), atoi(argv[4]), atoi(argv[5]), (uint32_t)atoi(argv[6]));
        const int iters = argc > 1 ? atoi(argv[1]) : 100; const char *spin = argc > 2 ? argv[2] : "1024"; const char *useEv = argc > 3 ? argv[3] : "0";
        IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(W), (id)kIOSurfaceHeight: @(H),
            (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA'), @"IOSurfaceIsGlobal": @YES });
        int p2c[2], c2p[2]; pipe(p2c); pipe(c2p);
        char a2[16], a3[16], a4[16]; snprintf(a2, 16, "%u", IOSurfaceGetID(s)); snprintf(a3, 16, "%d", p2c[0]); snprintf(a4, 16, "%d", c2p[1]);
        char *cargv[] = { argv[0], "--producer", a2, a3, a4, (char *)useEv, (char *)spin, NULL }; pid_t pid;
        if (posix_spawn(&pid, argv[0], NULL, NULL, cargv, environ)) { printf("spawn failed\n"); return 2; }
        id<MTLDevice> d = xemtl_device(); printf("device %s  (producer spin %s, shared event %s)\n", d.name.UTF8String, spin, useEv);
        id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLComputePipelineState> rd = pipe_(d, "kread");
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
        id<MTLBuffer> out = [d newBufferWithLength:NPT * 16 options:MTLResourceStorageModeShared];
        char r; if (read(c2p[0], &r, 1) != 1) { printf("producer died\n"); return 2; }
        int stale = 0, cpuStale = 0;
        for (int i = 0; i < iters; i++) @autoreleasepool {
            const unsigned v = 2 + (i % 250); write(p2c[1], &v, 4); unsigned got; if (read(c2p[0], &got, 4) != 4) { printf("producer died\n"); return 2; }
            id<MTLTexture> t = [d newTextureWithDescriptor:td iosurface:s plane:0];   // like a CA layer texture made per frame
            id<MTLCommandBuffer> cb = sample(q, rd, t, out); [cb waitUntilCompleted];
            const float *o = out.contents; unsigned bad = 0, seen = 0;
            for (int k = 0; k < NPT; k++) { unsigned g = (unsigned)(o[4 * k] * 255.0f + 0.5f); if (g != v) { bad++; seen = g; } }
            IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); const uint8_t *px = IOSurfaceGetBaseAddress(s); unsigned cpu = px[2]; IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
            if (cpu != v) cpuStale++;
            if (bad) { stale++; if (stale <= 5) printf("iter %d: consumer GPU read %u/%d texels old (saw %u, want %u; CPU now sees %u)\n", i, bad, NPT, seen, v, cpu); }
        }
        { unsigned z = 0; write(p2c[1], &z, 4); } close(p2c[1]); usleep(300000); kill(pid, SIGTERM); int st; waitpid(pid, &st, 0);
        printf("RESULT iters %d consumer_gpu_stale %d cpu_after_stale %d\n", iters, stale, cpuStale);
        return stale ? 1 : 0;
    }
}
