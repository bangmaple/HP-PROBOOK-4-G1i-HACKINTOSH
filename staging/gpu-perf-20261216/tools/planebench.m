// planebench: what a video frame costs a Metal client (WindowServer, Chrome's GPU process) on XeMTL.
// Each frame the CPU changes one row of a 3840x2160 IOSurface (like a decoder writing a new picture: the seed moves),
// then a compute pass samples the surface through Metal textures made with newTextureWithDescriptor:iosurface:plane:.
// Reports CPU ms per frame of this process (user+sys) and checks every sampled value against what was written
// (rows at the top, middle, bottom and the changed row, in every plane), so it is also the correctness test for a
// patched driver. Formats: BGRA (single plane, control), NV12 '420v' (8-bit 4:2:0, 2 planes), P010 'x420' (10-bit).
// build: clang -fobjc-arc -O1 -o planebench planebench.m -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo
// usage: planebench [frames]   (default 120). Exit 0 = all values correct.
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <CoreVideo/CoreVideo.h>
#import <sys/resource.h>
#import <mach/mach_time.h>
#import <stdio.h>
#import <stdlib.h>
#import "xemtl_load.h"

static const char *kSrc = "#include <metal_stdlib>\nusing namespace metal;\n"
    "kernel void rd(texture2d<float, access::read> t [[texture(0)]], device float4 *out [[buffer(0)]], constant uint2 *pts [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
    "    out[i] = t.read(pts[i]);\n}\n";

static double cpu_ms(void) {
    struct rusage u; getrusage(RUSAGE_SELF, &u);
    return (u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1e3 + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e3;
}
static double now_ms(void) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return mach_absolute_time() * (double)tb.numer / tb.denom / 1e6; }

typedef struct { const char *name; OSType fmt; int planes; MTLPixelFormat pf[2]; int bpe[2]; } Case;

// value written at (x, y) of plane p in frame f; the changed row carries the frame number
static unsigned val(int p, int x, int y, int f, int chg, int bits) {
    unsigned v = (y == chg) ? (unsigned)(f * 7 + p * 3 + 11) : (unsigned)(x * 3 + y * 5 + p * 17);
    return bits == 16 ? (v & 0x3ff) << 6 : v & 0xff;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        const int frames = argc > 1 ? atoi(argv[1]) : 120, W = 3840, H = 2160;
        id<MTLDevice> dev = xemtl_device(); printf("device %s\n", dev.name.UTF8String);
        NSError *e = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSrc) options:nil error:&e];
        id<MTLComputePipelineState> ps = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"rd"] error:&e];
        if (!ps) { printf("pipeline failed: %s\n", e.description.UTF8String); return 2; }
        id<MTLCommandQueue> q = [dev newCommandQueue];
        const Case cases[] = {
            { "BGRA 3840x2160 (1 plane)", kCVPixelFormatType_32BGRA, 1, { MTLPixelFormatBGRA8Unorm }, { 4 } },
            { "NV12 3840x2160 (2 planes)", kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 2, { MTLPixelFormatR8Unorm, MTLPixelFormatRG8Unorm }, { 1, 2 } },
            { "P010 3840x2160 (2 planes)", kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, 2, { MTLPixelFormatR16Unorm, MTLPixelFormatRG16Unorm }, { 2, 4 } },
        };
        int bad = 0;
        for (unsigned ci = 0; ci < sizeof cases / sizeof cases[0]; ci++) @autoreleasepool {
            const Case *c = &cases[ci];
            CVPixelBufferRef pb = NULL;
            NSDictionary *attr = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
            if (CVPixelBufferCreate(NULL, W, H, c->fmt, (__bridge CFDictionaryRef)attr, &pb) || !pb) { printf("%s: CVPixelBufferCreate failed\n", c->name); bad++; continue; }
            IOSurfaceRef s = CVPixelBufferGetIOSurface(pb);
            id<MTLTexture> tex[2] = { nil, nil };
            int pw[2], ph[2]; size_t bpr[2];
            for (int p = 0; p < c->planes; p++) {
                pw[p] = (int)IOSurfaceGetWidthOfPlane(s, p); ph[p] = (int)IOSurfaceGetHeightOfPlane(s, p); bpr[p] = IOSurfaceGetBytesPerRowOfPlane(s, p);
                if (c->planes == 1) { pw[p] = W; ph[p] = H; bpr[p] = IOSurfaceGetBytesPerRow(s); }
                MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:c->pf[p] width:pw[p] height:ph[p] mipmapped:NO];
                d.usage = MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeShared;
                tex[p] = [dev newTextureWithDescriptor:d iosurface:s plane:p];
                if (!tex[p]) { printf("%s: plane %d texture failed\n", c->name, p); bad++; }
            }
            if (!tex[0] || (c->planes == 2 && !tex[1])) { CVPixelBufferRelease(pb); continue; }
            // sample points: corners, middle, last row (offset/row math), and the changed row (chosen per frame)
            enum { NP = 8 };
            id<MTLBuffer> out[2], pts[2];
            for (int p = 0; p < c->planes; p++) { out[p] = [dev newBufferWithLength:NP * 16 options:MTLResourceStorageModeShared]; pts[p] = [dev newBufferWithLength:NP * 8 options:MTLResourceStorageModeShared]; }
            const int bits = c->bpe[0] == 2 || c->bpe[0] == 4 && c->planes == 2 ? 16 : 8;
            const int comps[2] = { c->planes == 1 ? 4 : 1, 2 };
            // initial fill of every plane
            IOSurfaceLock(s, 0, NULL);
            for (int p = 0; p < c->planes; p++) {
                uint8_t *b = c->planes == 1 ? IOSurfaceGetBaseAddress(s) : IOSurfaceGetBaseAddressOfPlane(s, p);
                for (int y = 0; y < ph[p]; y++) for (int x = 0; x < pw[p]; x++) for (int k = 0; k < comps[p]; k++) {
                    const unsigned v = val(p, x * comps[p] + k, y, 0, -1, bits);
                    if (bits == 16) ((uint16_t *)(b + y * bpr[p]))[x * comps[p] + k] = (uint16_t)v; else b[y * bpr[p] + x * comps[p] + k] = (uint8_t)v;
                }
            }
            IOSurfaceUnlock(s, 0, NULL);
            double cpu0 = 0, wall0 = 0; int errs = 0;
            for (int f = 1; f <= frames + 5; f++) @autoreleasepool {
                if (f == 6) { cpu0 = cpu_ms(); wall0 = now_ms(); }   // 5 warm-up frames (texture creation, first import)
                IOSurfaceLock(s, 0, NULL);
                int chg[2];
                for (int p = 0; p < c->planes; p++) {
                    chg[p] = (f * 37) % ph[p];
                    uint8_t *b = c->planes == 1 ? IOSurfaceGetBaseAddress(s) : IOSurfaceGetBaseAddressOfPlane(s, p);
                    const int prev = ((f - 1) * 37) % ph[p];
                    for (int x = 0; x < pw[p] * comps[p]; x++) {   // restore the previous changed row, write this frame's
                        if (bits == 16) { ((uint16_t *)(b + prev * bpr[p]))[x] = (uint16_t)val(p, x, prev, 0, -1, bits); ((uint16_t *)(b + chg[p] * bpr[p]))[x] = (uint16_t)val(p, x, chg[p], f, chg[p], bits); }
                        else { b[prev * bpr[p] + x] = (uint8_t)val(p, x, prev, 0, -1, bits); b[chg[p] * bpr[p] + x] = (uint8_t)val(p, x, chg[p], f, chg[p], bits); }
                    }
                }
                IOSurfaceUnlock(s, 0, NULL);
                id<MTLCommandBuffer> cb = [q commandBuffer];
                id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
                [ce setComputePipelineState:ps];
                for (int p = 0; p < c->planes; p++) {
                    uint32_t *pt = pts[p].contents; const int xs[NP] = { 0, pw[p] - 1, pw[p] / 2, 0, pw[p] - 1, 5, pw[p] / 3, pw[p] - 2 };
                    const int ys[NP] = { 0, 0, ph[p] / 2, ph[p] - 1, ph[p] - 1, chg[p], chg[p], (chg[p] + 1) % ph[p] };
                    for (int i = 0; i < NP; i++) { pt[2 * i] = (uint32_t)xs[i]; pt[2 * i + 1] = (uint32_t)ys[i]; }
                    [ce setTexture:tex[p] atIndex:0]; [ce setBuffer:out[p] offset:0 atIndex:0]; [ce setBuffer:pts[p] offset:0 atIndex:1];
                    [ce dispatchThreads:MTLSizeMake(NP, 1, 1) threadsPerThreadgroup:MTLSizeMake(NP, 1, 1)];
                    [ce memoryBarrierWithScope:MTLBarrierScopeBuffers];
                }
                [ce endEncoding]; [cb commit]; [cb waitUntilCompleted];
                for (int p = 0; p < c->planes; p++) {
                    const uint32_t *pt = pts[p].contents; const float *o = out[p].contents;
                    for (int i = 0; i < NP; i++) for (int k = 0; k < comps[p]; k++) {
                        const int x = (int)pt[2 * i], y = (int)pt[2 * i + 1];
                        // BGRA: Metal returns (R,G,B,A) = bytes (2,1,0,3)
                        const int byte = c->planes == 1 ? (k == 0 ? 2 : k == 2 ? 0 : k) : k;
                        const unsigned want = val(p, x * comps[p] + byte, y, f, chg[p], bits);
                        const double scale = bits == 16 ? 65535.0 : 255.0;
                        const unsigned got = (unsigned)(o[i * 4 + k] * scale + 0.5);
                        if (got != want) { if (errs++ < 6) printf("  MISMATCH %s frame %d plane %d (%d,%d) comp %d: got %u want %u\n", c->name, f, p, x, y, k, got, want); }
                    }
                }
            }
            const double cpu = cpu_ms() - cpu0, wall = now_ms() - wall0;
            printf("%-28s planes %d alloc %6.1f MB: CPU %6.2f ms/frame, wall %6.2f ms/frame, %s\n", c->name, c->planes,
                   IOSurfaceGetAllocSize(s) / 1048576.0, cpu / frames, wall / frames, errs ? "VALUES WRONG" : "values OK");
            if (errs) bad++;
            CVPixelBufferRelease(pb);
        }
        printf(bad ? "RESULT: FAIL (%d)\n" : "RESULT: PASS\n", bad);
        return bad ? 1 : 0;
    }
}
