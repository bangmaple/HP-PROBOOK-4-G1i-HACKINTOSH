// clipcmp: rounded-clip correctness through XeMTL, offscreen, tiny (a few dozen small passes, well under 1 s of GPU work).
// Draws a circle clip (stencil S8 / D32S8 / D24S8, depth mask, discard, analytic coverage+blend, alpha-to-coverage, MSAA 4x resolve)
// into a PRIVATE texture and into an IOSURFACE texture (Chrome's path: linear, shadowed by the perf ICD), with white and non-zero
// clear colours, then compares every pixel with a CPU reference. Then a "painter" test: LOAD passes with scissored rects (+ CPU writes
// between passes) compared with a CPU model; this is the stale-tile case.
// build: clang -fobjc-arc -O1 -o clipcmp clipcmp.m -framework Metal -framework Foundation -framework IOKit -framework IOSurface
// run:   ./clipcmp           (installed driver, whichever ICD the env selects: XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel[_perf].dylib)
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import "xemtl_load.h"
static const char *kSrc = "#include <metal_stdlib>\nusing namespace metal;\n"
"struct U { float4 rect; float4 col; float4 circ; float2 size; float z; float pad; };\n"
"struct VO { float4 p [[position]]; };\n"
"vertex VO vr(uint v [[vertex_id]], constant U &u [[buffer(0)]]) { float2 t = float2((v & 1) ? 1.0 : 0.0, (v & 2) ? 1.0 : 0.0);\n"
"  float2 px = mix(u.rect.xy, u.rect.zw, t); VO o; o.p = float4(px.x / u.size.x * 2.0 - 1.0, 1.0 - px.y / u.size.y * 2.0, u.z, 1.0); return o; }\n"
"fragment float4 fsolid(VO i [[stage_in]], constant U &u [[buffer(0)]]) { return u.col; }\n"
"fragment float4 fin(VO i [[stage_in]], constant U &u [[buffer(0)]]) { if (length(i.p.xy - u.circ.xy) > u.circ.z) discard_fragment(); return u.col; }\n"
"fragment float4 fout(VO i [[stage_in]], constant U &u [[buffer(0)]]) { if (length(i.p.xy - u.circ.xy) <= u.circ.z) discard_fragment(); return u.col; }\n"
"fragment float4 fcov(VO i [[stage_in]], constant U &u [[buffer(0)]]) { float c = saturate(u.circ.z + 0.5 - length(i.p.xy - u.circ.xy)); return u.col * c; }\n"
"fragment float4 fa2c(VO i [[stage_in]], constant U &u [[buffer(0)]]) { float c = saturate(u.circ.z + 0.5 - length(i.p.xy - u.circ.xy)); return float4(u.col.rgb, c); }\n";
typedef struct { float rect[4], col[4], circ[4], size[2], z, pad; } U;
static id<MTLDevice> dev; static id<MTLLibrary> lib; static id<MTLCommandQueue> q;
enum { K_STENCIL, K_DEPTHMASK, K_COV, K_DISCARD, K_A2C };
static const char *kname[] = { "stencil", "depthmask", "analytic+blend", "discard", "alpha2cov" };
static const int W = 640, H = 640; static const float CX = 230, CY = 250, R = 90;
static int total_bad = 0;

static id<MTLRenderPipelineState> rps(NSString *f, int samples, MTLPixelFormat dsf, BOOL blend, BOOL a2c, BOOL colorWrite) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"vr"]; d.fragmentFunction = [lib newFunctionWithName:f];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; d.rasterSampleCount = samples; d.alphaToCoverageEnabled = a2c;
    if (!colorWrite) d.colorAttachments[0].writeMask = MTLColorWriteMaskNone;
    if (blend) { MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0]; c.blendingEnabled = YES;
        c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne; c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
    if (dsf == MTLPixelFormatStencil8) d.stencilAttachmentPixelFormat = dsf;
    else if (dsf != MTLPixelFormatInvalid) { d.depthAttachmentPixelFormat = dsf; d.stencilAttachmentPixelFormat = dsf; }
    NSError *e; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&e];
    if (!p) printf("pipeline %s failed: %s\n", f.UTF8String, e.description.UTF8String); return p;
}
static void draw(id<MTLRenderCommandEncoder> re, float x0, float y0, float x1, float y1, const float *col, float z) {
    U u = { {x0, y0, x1, y1}, {col[0], col[1], col[2], col[3]}, {CX, CY, R, 0}, {W, H}, z, 0 };
    [re setVertexBytes:&u length:sizeof u atIndex:0]; [re setFragmentBytes:&u length:sizeof u atIndex:0];
    [re drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
}
static IOSurfaceRef mksurf(int w, int h) {
    return IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') });
}
static id<MTLTexture> mktex(int w, int h, int samples, MTLPixelFormat f, IOSurfaceRef s) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    if (samples > 1) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = samples; d.storageMode = MTLStorageModePrivate; }
    else if (!s) d.storageMode = MTLStorageModePrivate;
    return s ? [dev newTextureWithDescriptor:d iosurface:s plane:0] : [dev newTextureWithDescriptor:d];
}
// read BGRA -> out RGBA
static void readback(id<MTLTexture> t, IOSurfaceRef s, uint8_t *out) {
    if (s) { IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); size_t pitch = IOSurfaceGetBytesPerRow(s); const uint8_t *b = IOSurfaceGetBaseAddress(s);
        for (int y = 0; y < H; y++) memcpy(out + y * W * 4, b + y * pitch, W * 4); IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL); }
    else { id<MTLBuffer> b = [dev newBufferWithLength:W * H * 4 options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * H * 4];
        [be endEncoding]; [cb commit]; [cb waitUntilCompleted]; memcpy(out, b.contents, W * H * 4); }
    for (int i = 0; i < W * H; i++) { uint8_t t0 = out[i * 4]; out[i * 4] = out[i * 4 + 2]; out[i * 4 + 2] = t0; }
}
static void runCase(int kind, BOOL ios, int samples, MTLPixelFormat dsf, const float *bg, const char *dsname) {
    char name[160]; snprintf(name, sizeof name, "%-14s %-3s %dx %-6s bg%s", kname[kind], ios ? "IOS" : "prv", samples, dsname, bg[0] > 0.9 ? "=white" : "=nonzero");
    if (dsf != MTLPixelFormatInvalid && ![dev supportsFeatureSet:MTLFeatureSet_macOS_GPUFamily1_v1]) { printf("%s: skip\n", name); return; }
    IOSurfaceRef s = ios ? mksurf(W, H) : NULL; id<MTLTexture> t = mktex(W, H, 1, MTLPixelFormatBGRA8Unorm, s);
    id<MTLTexture> ms = samples > 1 ? mktex(W, H, samples, MTLPixelFormatBGRA8Unorm, NULL) : nil;
    id<MTLTexture> ds = dsf != MTLPixelFormatInvalid ? mktex(W, H, samples, dsf, NULL) : nil;
    if (!t || (dsf != MTLPixelFormatInvalid && !ds)) { printf("%s: texture create failed\n", name); return; }
    if (ds && samples > 1) { }
    id<MTLRenderPipelineState> pSolid = rps(@"fsolid", samples, dsf, NO, NO, YES), pBgW = pSolid;
    id<MTLRenderPipelineState> pIn = rps(@"fin", samples, dsf, NO, NO, YES), pInNoC = rps(@"fin", samples, dsf, NO, NO, NO), pOutNoC = rps(@"fout", samples, dsf, NO, NO, NO);
    id<MTLRenderPipelineState> pCov = rps(@"fcov", samples, dsf, YES, NO, YES), pA2C = rps(@"fa2c", samples, dsf, NO, YES, YES);
    if (!pSolid || !pIn || !pCov || !pA2C) return;
    MTLDepthStencilDescriptor *dw = [MTLDepthStencilDescriptor new]; MTLStencilDescriptor *sw = [MTLStencilDescriptor new];
    sw.stencilCompareFunction = MTLCompareFunctionAlways; sw.depthStencilPassOperation = MTLStencilOperationReplace; dw.frontFaceStencil = dw.backFaceStencil = sw;
    MTLDepthStencilDescriptor *dr = [MTLDepthStencilDescriptor new]; MTLStencilDescriptor *sr = [MTLStencilDescriptor new];
    sr.stencilCompareFunction = MTLCompareFunctionEqual; dr.frontFaceStencil = dr.backFaceStencil = sr;
    MTLDepthStencilDescriptor *dzw = [MTLDepthStencilDescriptor new]; dzw.depthCompareFunction = MTLCompareFunctionAlways; dzw.depthWriteEnabled = YES;
    MTLDepthStencilDescriptor *dzt = [MTLDepthStencilDescriptor new]; dzt.depthCompareFunction = MTLCompareFunctionLess;
    float blue[4] = {0, 0, 1, 1};
    int passes = samples > 1 ? 1 : 3;     // single sample: pass0 clear+fillers, pass1/2 LOAD (shadow-eligible: previous pass had >= 4 draws)
    id<MTLCommandBuffer> cb = [q commandBuffer];
    for (int pass = 0; pass < passes; pass++) {
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        BOOL load = pass > 0;
        rp.colorAttachments[0].texture = ms ? ms : t; rp.colorAttachments[0].loadAction = load ? MTLLoadActionLoad : MTLLoadActionClear;
        rp.colorAttachments[0].clearColor = MTLClearColorMake(bg[0], bg[1], bg[2], bg[3]);
        if (ms) { rp.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; rp.colorAttachments[0].resolveTexture = t; }
        else rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        if (ds) { if (dsf != MTLPixelFormatStencil8) { rp.depthAttachment.texture = ds; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.clearDepth = 1.0; rp.depthAttachment.storeAction = MTLStoreActionDontCare; }
            rp.stencilAttachment.texture = ds; rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.clearStencil = 0; rp.stencilAttachment.storeAction = MTLStoreActionDontCare; }
        id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
        for (int f = 0; f < 6; f++) { [re setRenderPipelineState:pSolid]; [re setScissorRect:(MTLScissorRect){0, 0, 1, 1}]; draw(re, 0, 0, W, H, bg, 0.5f); }   // fillers: 1 px, bg colour
        [re setScissorRect:(MTLScissorRect){0, 0, (NSUInteger)W, (NSUInteger)H}];
        if (kind == K_STENCIL) {
            [re setStencilReferenceValue:1]; [re setDepthStencilState:[dev newDepthStencilStateWithDescriptor:dw]]; [re setRenderPipelineState:pInNoC]; draw(re, 0, 0, W, H, blue, 0.5f);
            [re setDepthStencilState:[dev newDepthStencilStateWithDescriptor:dr]]; [re setRenderPipelineState:pSolid]; draw(re, 0, 0, W, H, blue, 0.5f);
        } else if (kind == K_DEPTHMASK) {
            [re setDepthStencilState:[dev newDepthStencilStateWithDescriptor:dzw]]; [re setRenderPipelineState:pOutNoC]; draw(re, 0, 0, W, H, blue, 0.0f);
            [re setDepthStencilState:[dev newDepthStencilStateWithDescriptor:dzt]]; [re setRenderPipelineState:pSolid]; draw(re, 0, 0, W, H, blue, 0.5f);
        } else if (kind == K_COV) { [re setRenderPipelineState:pCov]; draw(re, 0, 0, W, H, blue, 0.5f); }
        else if (kind == K_DISCARD) { [re setRenderPipelineState:pIn]; draw(re, 0, 0, W, H, blue, 0.5f); }
        else { [re setRenderPipelineState:pA2C]; draw(re, 0, 0, W, H, blue, 0.5f); }
        [re endEncoding];
    }
    [cb commit]; [cb waitUntilCompleted];
    if (cb.error) { printf("%s: cb error %s\n", name, cb.error.description.UTF8String); return; }
    uint8_t *img = malloc(W * H * 4); readback(t, s, img);
    uint8_t eb[4] = { (uint8_t)(bg[0] * 255 + 0.5), (uint8_t)(bg[1] * 255 + 0.5), (uint8_t)(bg[2] * 255 + 0.5), (uint8_t)(bg[3] * 255 + 0.5) }, eblue[4] = {0, 0, 255, 255};
    int inBad = 0, outBad = 0, cornerBlue = 0, fx = -1, fy = -1;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        float d = hypotf(x + 0.5f - CX, y + 0.5f - CY); if (fabsf(d - R) < 1.6f) continue;
        const uint8_t *p = img + (y * W + x) * 4, *e = d < R ? eblue : eb; int bad = 0;
        for (int c = 0; c < 4; c++) if (abs((int)p[c] - (int)e[c]) > 3) bad = 1;
        if (bad) { if (d < R) inBad++; else { outBad++; if (fabsf(x - CX) < R && fabsf(y - CY) < R && p[2] > 200) cornerBlue++; } if (fx < 0) { fx = x; fy = y; } }
    }
    const uint8_t *c0 = img + ((int)(CY - R + 3) * W + (int)(CX - R + 3)) * 4, *m = img + ((int)CY * W + (int)CX) * 4, *o = img + 5 * 4;
    printf("%-44s %s  inside-bad %6d outside-bad %6d (square-corner blue %6d)  corner %3u,%3u,%3u,%3u centre %3u,%3u,%3u,%3u far-bg %3u,%3u,%3u,%3u%s", name,
           (inBad + outBad) ? "FAIL" : "ok  ", inBad, outBad, cornerBlue, c0[0], c0[1], c0[2], c0[3], m[0], m[1], m[2], m[3], o[0], o[1], o[2], o[3], "");
    if (fx >= 0) printf("  first bad (%d,%d) = %u,%u,%u,%u", fx, fy, img[(fy * W + fx) * 4], img[(fy * W + fx) * 4 + 1], img[(fy * W + fx) * 4 + 2], img[(fy * W + fx) * 4 + 3]);
    printf("\n"); total_bad += inBad + outBad; free(img);
}
// --- painter: LOAD passes with scissored rects, CPU writes between passes, CPU model ---
static uint32_t rng = 12345; static uint32_t rnd(void) { rng = rng * 1664525u + 1013904223u; return rng >> 8; }
static const float pal[8][4] = { {1,0,0,1}, {0,1,0,1}, {0,0,1,1}, {1,1,0,1}, {0,1,1,1}, {1,0,1,1}, {0,0,0,1}, {1,1,1,1} };
static void model_rect(uint8_t *m, int x0, int y0, int x1, int y1, const uint8_t *c) { for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) memcpy(m + (y * W + x) * 4, c, 4); }
static void pcolor(int k, uint8_t *c) { c[0] = pal[k][0] * 255; c[1] = pal[k][1] * 255; c[2] = pal[k][2] * 255; c[3] = 255; }
static int cmpimg(const char *name, const uint8_t *img, const uint8_t *m, int pass) {
    int bad = 0, x0 = W, y0 = H, x1 = -1, y1 = -1;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) if (memcmp(img + (y * W + x) * 4, m + (y * W + x) * 4, 4)) { bad++; if (x < x0) x0 = x; if (y < y0) y0 = y; if (x > x1) x1 = x; if (y > y1) y1 = y; }
    if (bad) printf("%s pass %d: FAIL %d bad px, bbox (%d,%d)-(%d,%d)\n", name, pass, bad, x0, y0, x1, y1); return bad;
}
static void painter(BOOL ios, BOOL cpuwrites, BOOL onecb, int scissorMode) {
    char name[96]; snprintf(name, sizeof name, "painter %s %s %s scissor%d", ios ? "IOS" : "prv", cpuwrites ? "cpuwrites" : "nocpu", onecb ? "1cb" : "cb/pass", scissorMode);
    if (cpuwrites && !ios) return;
    IOSurfaceRef s = ios ? mksurf(W, H) : NULL; id<MTLTexture> t = mktex(W, H, 1, MTLPixelFormatBGRA8Unorm, s);
    id<MTLRenderPipelineState> p = rps(@"fsolid", 1, MTLPixelFormatInvalid, NO, NO, YES);
    uint8_t *model = malloc(W * H * 4), *img = malloc(W * H * 4), white[4] = {255, 255, 255, 255}; model_rect(model, 0, 0, W, H, white);
    int bad = 0; id<MTLCommandBuffer> cb = onecb ? [q commandBuffer] : nil;
    for (int pass = 0; pass < 10; pass++) {
        if (!onecb) cb = [q commandBuffer];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = t; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        rp.colorAttachments[0].loadAction = pass == 0 ? MTLLoadActionClear : MTLLoadActionLoad; rp.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1);
        id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp]; [re setRenderPipelineState:p];
        // scissor region: mode 0 full; mode 1 small dropdown-like tile; mode 2 random
        int sx0 = 0, sy0 = 0, sx1 = W, sy1 = H;
        if (scissorMode == 1) { sx0 = 100 + (rnd() % 100); sy0 = 80 + (rnd() % 100); sx1 = sx0 + 300; sy1 = sy0 + 40; }
        if (scissorMode == 2) { sx0 = rnd() % 400; sy0 = rnd() % 400; sx1 = sx0 + 64 + rnd() % 170; sy1 = sy0 + 64 + rnd() % 170; }
        [re setScissorRect:(MTLScissorRect){sx0, sy0, (NSUInteger)(sx1 - sx0), (NSUInteger)(sy1 - sy0)}];
        for (int d = 0; d < 6; d++) {
            int x0 = rnd() % (W - 20), y0 = rnd() % (H - 20), x1 = x0 + 10 + rnd() % 300, y1 = y0 + 10 + rnd() % 200; if (x1 > W) x1 = W; if (y1 > H) y1 = H;
            int k = rnd() % 8; uint8_t c[4]; pcolor(k, c); draw(re, x0, y0, x1, y1, pal[k], 0.5f);
            int mx0 = x0 > sx0 ? x0 : sx0, my0 = y0 > sy0 ? y0 : sy0, mx1 = x1 < sx1 ? x1 : sx1, my1 = y1 < sy1 ? y1 : sy1; if (mx0 < mx1 && my0 < my1) model_rect(model, mx0, my0, mx1, my1, c);
        }
        [re endEncoding];
        if (!onecb) { [cb commit]; [cb waitUntilCompleted]; readback(t, s, img); bad += cmpimg(name, img, model, pass);
            if (cpuwrites) { IOSurfaceLock(s, 0, NULL); size_t pitch = IOSurfaceGetBytesPerRow(s); uint8_t *b = IOSurfaceGetBaseAddress(s);
                int x0 = rnd() % 500, y0 = rnd() % 500, x1 = x0 + 50 + rnd() % 80, y1 = y0 + 30 + rnd() % 60; int k = rnd() % 8; uint8_t c[4]; pcolor(k, c);
                for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) { uint8_t *px = b + y * pitch + x * 4; px[0] = c[2]; px[1] = c[1]; px[2] = c[0]; px[3] = 255; }
                IOSurfaceUnlock(s, 0, NULL); model_rect(model, x0, y0, x1, y1, c); } }
    }
    if (onecb) { [cb commit]; [cb waitUntilCompleted]; readback(t, s, img); bad += cmpimg(name, img, model, 9); }
    printf("%-44s %s\n", name, bad ? "FAIL" : "ok  "); total_bad += bad; free(model); free(img);
}
int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IONBF, 0);
    dev = xemtl_device(); q = [dev newCommandQueue]; NSError *e = nil;
    lib = [dev newLibraryWithSource:@(kSrc) options:nil error:&e]; if (!lib) { printf("library: %s\n", e.description.UTF8String); return 2; }
    const char *icd = getenv("XEMTL_ICD_LIB");
    printf("device %s; ICD env: %s\n", dev.name.UTF8String, icd ? icd : "(unset: stock unless allowlisted)");
    float white[4] = {1, 1, 1, 1}, nz[4] = {0.2f, 0.4f, 0.6f, 1};
    struct { MTLPixelFormat f; const char *n; } dss[] = { { MTLPixelFormatStencil8, "S8" }, { MTLPixelFormatDepth32Float_Stencil8, "D32S8" }, { MTLPixelFormatDepth24Unorm_Stencil8, "D24S8" } };
    for (int ios = 0; ios < 2; ios++) for (int b = 0; b < 2; b++) {
        const float *bg = b ? nz : white;
        for (int i = 0; i < 3; i++) { if (dss[i].f == MTLPixelFormatDepth24Unorm_Stencil8 && !dev.depth24Stencil8PixelFormatSupported) continue; runCase(K_STENCIL, ios, 1, dss[i].f, bg, dss[i].n); }
        runCase(K_DEPTHMASK, ios, 1, MTLPixelFormatDepth32Float_Stencil8, bg, "D32S8");
        if (dev.depth24Stencil8PixelFormatSupported) runCase(K_DEPTHMASK, ios, 1, MTLPixelFormatDepth24Unorm_Stencil8, bg, "D24S8");
        runCase(K_COV, ios, 1, MTLPixelFormatInvalid, bg, "-"); runCase(K_DISCARD, ios, 1, MTLPixelFormatInvalid, bg, "-");
        runCase(K_COV, ios, 4, MTLPixelFormatInvalid, bg, "-"); runCase(K_A2C, ios, 4, MTLPixelFormatInvalid, bg, "-");
        runCase(K_STENCIL, ios, 4, MTLPixelFormatDepth32Float_Stencil8, bg, "D32S8");
    }
    for (int ios = 0; ios < 2; ios++) for (int sm = 0; sm < 3; sm++) { painter(ios, NO, NO, sm); painter(ios, NO, YES, sm); if (ios) painter(ios, YES, NO, sm); }
    printf("TOTAL bad pixels/passes: %d\n", total_bad);
    return total_bad ? 1 : 0; } }
