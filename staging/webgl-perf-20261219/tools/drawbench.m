// drawbench: per-draw CPU cost of a Metal driver in ANGLE's WebGL pattern (one drawIndexed per object, only the
// default-uniform bytes change between draws; same pipeline, vertex/index buffers, texture, sampler).
// build: clang -fobjc-arc -O2 -o drawbench drawbench.m -framework Metal -framework Foundation -framework IOKit
// usage: drawbench [mode] [draws/frame] [frames]
//   mode bytes  : setVertexBytes(192 B) + setFragmentBytes(64 B) before every draw (ANGLE default uniforms)
//        offset : uniforms in one buffer, setVertexBufferOffset + setFragmentBufferOffset before every draw
//        vbytes : only setVertexBytes per draw (fragment uniforms constant)
//        static : no state change between draws (driver floor)
// GB_DRIVER=<file> loads that driver copy instead of the installed one (xemtl_load.h).
// Prints encode us/draw (CPU wall inside the encoder), frame ms, draws/s and process CPU us/draw, then checks the
// pixels of the last frame against the CPU-computed image. Exit 0 = pixels OK.
#import <Metal/Metal.h>
#import <sys/resource.h>
#import <mach/mach_time.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import "xemtl_load.h"

static double now_us(void) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return mach_absolute_time() * (double)tb.numer / tb.denom / 1e3; }
static int cmpd(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static double median(double *v, int n) { qsort(v, n, sizeof *v, cmpd); return n ? v[n / 2] : 0; }
static double cpu_us(void) { struct rusage u; getrusage(RUSAGE_SELF, &u);
    return (u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1e6 + (u.ru_utime.tv_usec + u.ru_stime.tv_usec); }

static const char *kSrc =
"#include <metal_stdlib>\nusing namespace metal;\n"
"struct VI { float2 p [[attribute(0)]]; };\n"
"struct VU { float4 cell; float4 pad[11]; };\n"           // 192 B, like a few matrices of default uniforms
"struct FU { float4 col; float4 pad[3]; };\n"             // 64 B
"struct VO { float4 p [[position]]; float2 uv; };\n"
"vertex VO dv(VI i [[stage_in]], constant VU &u [[buffer(0)]]) {\n"
"  VO o; float2 q = u.cell.xy + i.p * u.cell.z; o.p = float4(q * 2.0 - 1.0, 0, 1); o.p.y = -o.p.y; o.uv = i.p; return o; }\n"
"fragment float4 df(VO i [[stage_in]], constant FU &u [[buffer(0)]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) {\n"
"  return t.sample(s, i.uv) * u.col; }\n";

enum { W = 1200, H = 900, COLS = 200, CELL = 6 };   // 200 x 150 cells of 6 px = 30000 objects; quad = 4x4 px in a cell
typedef struct { float cell[4]; float pad[44]; } VU;
typedef struct { float col[4]; float pad[12]; } FU;

static void cellu(int i, VU *v, FU *f) {
    memset(v, 0, sizeof *v); memset(f, 0, sizeof *f);
    int cx = i % COLS, cy = i / COLS;
    v->cell[0] = (cx * CELL + 1) / (float)W; v->cell[1] = (cy * CELL + 1) / (float)H; v->cell[2] = 4.0f / W;
    f->col[0] = ((i * 37 + 60) % 251) / 250.0f; f->col[1] = ((i * 91 + 120) % 241) / 240.0f; f->col[2] = ((i * 13 + 30) % 199) / 198.0f; f->col[3] = 1;
}

int main(int argc, char **argv) { @autoreleasepool {
    const char *mode = argc > 1 ? argv[1] : "bytes";
    int N = argc > 2 ? atoi(argv[2]) : 30000, F = argc > 3 ? atoi(argv[3]) : 30;
    if (N > COLS * (H / CELL)) N = COLS * (H / CELL);
    int mBytes = !strcmp(mode, "bytes"), mOff = !strcmp(mode, "offset"), mV = !strcmp(mode, "vbytes"), mStatic = !strcmp(mode, "static");
    if (!(mBytes || mOff || mV || mStatic)) { printf("unknown mode %s\n", mode); return 2; }
    id<MTLDevice> dev = xemtl_device(); id<MTLCommandQueue> q = [dev newCommandQueue];
    printf("device: %s  mode %s  draws/frame %d  frames %d\n", dev.name.UTF8String, mode, N, F);
    NSError *e; id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSrc) options:nil error:&e];
    if (!lib) { printf("library failed: %s\n", e.description.UTF8String); return 2; }
    MTLVertexDescriptor *vd = [MTLVertexDescriptor new];
    vd.attributes[0].format = MTLVertexFormatFloat2; vd.attributes[0].bufferIndex = 1; vd.layouts[1].stride = 8;
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [lib newFunctionWithName:@"dv"]; pd.fragmentFunction = [lib newFunctionWithName:@"df"];
    pd.vertexDescriptor = vd; pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:pd error:&e];
    if (!ps) { printf("pipeline failed: %s\n", e.description.UTF8String); return 2; }
    // W != H: quad in [0,1]^2 scaled by cell.z (4/W) in x; y gets 4/W too, so make y extent W/H longer in the buffer
    float ys = (float)W / H, quad[8] = { 0, 0, 1, 0, 0, ys, 1, ys }; uint16_t idx[6] = { 0, 1, 2, 2, 1, 3 };
    id<MTLBuffer> vb = [dev newBufferWithBytes:quad length:sizeof quad options:MTLResourceStorageModeShared];
    id<MTLBuffer> ib = [dev newBufferWithBytes:idx length:sizeof idx options:MTLResourceStorageModeShared];
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:NO];
    id<MTLTexture> tex = [dev newTextureWithDescriptor:td]; uint32_t texel[16]; for (int i = 0; i < 16; i++) texel[i] = 0xffffffffu;
    [tex replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:texel bytesPerRow:16];
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; id<MTLSamplerState> smp = [dev newSamplerStateWithDescriptor:sd];
    td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> rt = [dev newTextureWithDescriptor:td];
    VU *vu = malloc(sizeof(VU) * N); FU *fu = malloc(sizeof(FU) * N);
    for (int i = 0; i < N; i++) cellu(i, &vu[i], &fu[i]);
    id<MTLBuffer> ubv = [dev newBufferWithBytes:vu length:sizeof(VU) * N options:MTLResourceStorageModeShared];
    id<MTLBuffer> ubf = [dev newBufferWithBytes:fu length:sizeof(FU) * N options:MTLResourceStorageModeShared];
    double encSum = 0, frSum = 0, encMin = 1e18, cpu0 = 0, wall0 = 0; int measured = 0;
    double *encV = malloc(sizeof(double) * F), *frV = malloc(sizeof(double) * F);
    for (int f = 0; f < F + 3; f++) @autoreleasepool {
        if (f == 3) { cpu0 = cpu_us(); wall0 = now_us(); }   // 3 warm-up frames (pipeline/descriptor caches)
        double t0 = now_us();
        id<MTLCommandBuffer> cb = [q commandBuffer];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionClear;
        rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> en = [cb renderCommandEncoderWithDescriptor:rp];
        [en setRenderPipelineState:ps]; [en setVertexBuffer:vb offset:0 atIndex:1];
        [en setFragmentTexture:tex atIndex:0]; [en setFragmentSamplerState:smp atIndex:0];
        if (mOff || mStatic) { [en setVertexBuffer:ubv offset:0 atIndex:0]; [en setFragmentBuffer:ubf offset:0 atIndex:0]; }
        if (mV) [en setFragmentBuffer:ubf offset:0 atIndex:0];
        double te = now_us();
        for (int i = 0; i < N; i++) {
            if (mBytes || mV) [en setVertexBytes:&vu[i] length:sizeof(VU) atIndex:0];
            if (mBytes) [en setFragmentBytes:&fu[i] length:sizeof(FU) atIndex:0];
            if (mOff) { [en setVertexBufferOffset:sizeof(VU) * i atIndex:0]; [en setFragmentBufferOffset:sizeof(FU) * i atIndex:0]; }
            [en drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:6 indexType:MTLIndexTypeUInt16 indexBuffer:ib indexBufferOffset:0];
        }
        double enc = now_us() - te;
        [en endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) { printf("command buffer failed: %s\n", cb.error.description.UTF8String); return 1; }
        double fr = now_us() - t0;
        if (f >= 3) { encSum += enc; frSum += fr; if (enc < encMin) encMin = enc; encV[measured] = enc; frV[measured] = fr; measured++; }
    }
    double cpu = cpu_us() - cpu0, wall = now_us() - wall0; long draws = (long)N * measured;
    printf("encode   %.3f us/draw (min frame %.3f)  -> %.2f M draws/s encode-only\n", encSum / draws, encMin / N, draws / encSum);
    printf("frame    %.2f ms avg (encode %.2f + submit/GPU %.2f) -> %.0f fps, %.2f M draws/s end-to-end\n",
           frSum / measured / 1e3, encSum / measured / 1e3, (frSum - encSum) / measured / 1e3, measured / (wall / 1e6), draws / wall);
    printf("median   encode %.3f us/draw (%.2f M draws/s), frame %.2f ms\n", median(encV, measured) / N, N / median(encV, measured), median(frV, measured) / 1e3);
    printf("cpu      %.3f us/draw process CPU (user+sys)\n", cpu / draws);
    // pixel check of the last frame: centre of each cell = round(255*col), background black
    id<MTLBuffer> rb = [dev newBufferWithLength:W * H * 4 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
    [bl copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1)
               toBuffer:rb destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * H * 4];
    [bl endEncoding]; [cb commit]; [cb waitUntilCompleted];
    const uint8_t *px = rb.contents; long bad = 0, checked = 0; uint64_t h = 1469598103934665603ull;
    for (long k = 0; k < (long)W * H * 4; k++) { h ^= px[k]; h *= 1099511628211ull; }
    for (int i = 0; i < N; i++) {
        int cx = i % COLS, cy = i / COLS; int x = cx * CELL + 3, y = cy * CELL + 3; const uint8_t *p = px + ((long)y * W + x) * 4;
        if (mStatic && i) continue;   // static: every draw uses cell 0's uniforms -> only cell 0 is drawn
        FU fe; VU ve; cellu(mStatic || mV ? 0 : i, &ve, &fe);   // vbytes: fragment uniforms stay cell 0's
        for (int c = 0; c < 3; c++) { int want = (int)(fe.col[c] * 255.0f + 0.5f); if (abs(p[c] - want) > 1) { bad++; break; } }
        checked++;
        // background corner of the cell must stay black
        const uint8_t *b = px + ((long)(cy * CELL) * W + cx * CELL + 5) * 4; if (b[0] || b[1] || b[2]) { bad++; }
    }
    printf("pixels   %ld cells checked, %ld bad, image fnv %016llx -> %s\n", checked, bad, (unsigned long long)h, bad ? "MISMATCH" : "OK");
    return bad ? 1 : 0;
}}
