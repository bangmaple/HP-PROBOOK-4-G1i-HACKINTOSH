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

enum { W = 1024, H = 1024 };
static double now_ms(void) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return mach_absolute_time() * (double)tb.numer / tb.denom / 1e6; }
static id<MTLComputePipelineState> pipe_(id<MTLDevice> d, const char *n) {
    NSError *e = nil; static id<MTLLibrary> lib; if (!lib) lib = [d newLibraryWithSource:@(kGB) options:nil error:&e];
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@(n)] error:&e];
    if (!p) { printf("pipeline %s failed: %s\n", n, e.description.UTF8String); exit(2); } return p;
}
// surfbench FRAMES SPIN CPU_US: Chrome-like producer loop. Each frame: CPU_US of CPU work (recording), then a command
// buffer with SPIN x 1024 kfma threads + a render pass into an IOSurface texture, commit (no wait). With
// /private/tmp/xemtl-sync-app-surf every commit waits for the GPU, so frame = CPU + GPU; without it frame = max(CPU, GPU).
// build: clang -fobjc-arc -O1 -o surfbench surfbench.m -framework Metal -framework Foundation -framework IOSurface -framework IOKit
int main(int argc, char **argv) { @autoreleasepool {
    setvbuf(stdout, NULL, _IONBF, 0);
    int frames = argc > 1 ? atoi(argv[1]) : 300; uint32_t spinN = argc > 2 ? (uint32_t)atoi(argv[2]) : 2048; int cpu_us = argc > 3 ? atoi(argv[3]) : 3000;
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(W), (id)kIOSurfaceHeight: @(H),
        (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') });
    id<MTLDevice> d = xemtl_device(); id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLComputePipelineState> sp = pipe_(d, "kfma");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [d newTextureWithDescriptor:td iosurface:s plane:0];
    id<MTLBuffer> junk = [d newBufferWithLength:(NSUInteger)(spinN ? spinN : 1) * 1024 * 16 options:MTLResourceStorageModePrivate];
    double commit_ms = 0, t0 = 0; id<MTLCommandBuffer> last = nil;
    for (int f = 0; f < frames + 10; f++) @autoreleasepool {
        if (f == 10) { [last waitUntilCompleted]; t0 = now_ms(); commit_ms = 0; }
        double c = now_ms(); while ((now_ms() - c) * 1000 < cpu_us) ;   // the app's own CPU work for the frame
        id<MTLCommandBuffer> cb = [q commandBuffer];
        if (spinN) { id<MTLComputeCommandEncoder> be = [cb computeCommandEncoder]; [be setComputePipelineState:sp]; [be setBuffer:junk offset:0 atIndex:0];
            [be dispatchThreads:MTLSizeMake((NSUInteger)spinN * 1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)]; [be endEncoding]; }
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        rp.colorAttachments[0].clearColor = MTLClearColorMake((f & 255) / 255.0, 0.5, 0.25, 1.0);
        [[cb renderCommandEncoderWithDescriptor:rp] endEncoding];
        double k = now_ms(); [cb commit]; commit_ms += now_ms() - k; last = cb;
    }
    [last waitUntilCompleted]; double el = now_ms() - t0;
    printf("surfbench frames %d spin %u cpu_us %d: %.1f fps, frame %.2f ms, commit avg %.3f ms\n", frames, spinN, cpu_us, frames * 1000.0 / el, el / frames, commit_ms / frames);
    return 0;
} }
