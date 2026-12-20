// rtest: do round clips work through XeMTL? Each case draws a full-target quad (blue) that should only show inside a
// circle of radius 24 centred in a 64x64 white target: FragCoord gradient, discard circle, analytic coverage + blend,
// stencil clip, alpha-to-coverage 4x MSAA. Prints corner (2,2) and centre (32,32) pixels per case.
// build: clang -fobjc-arc -O1 -o rtest rtest.m -framework Metal -framework Foundation -framework IOKit
#import <Metal/Metal.h>
#import "xemtl_load.h"
static const char *kSrc = "#include <metal_stdlib>\nusing namespace metal;\n"
"struct VO { float4 p [[position]]; float2 uv; };\n"
"vertex VO vq(uint v [[vertex_id]]) { float2 t = float2((v & 1) ? 1.0 : 0.0, (v & 2) ? 1.0 : 0.0); VO o; o.p = float4(t * 2.0 - 1.0, 0, 1); o.uv = t; return o; }\n"
"fragment float4 fpos(VO i [[stage_in]]) { return float4(i.p.x / 64.0, i.p.y / 64.0, 0, 1); }\n"
"fragment float4 fdisc(VO i [[stage_in]]) { if (length(i.p.xy - float2(32.0)) > 24.0) discard_fragment(); return float4(0, 0, 1, 1); }\n"
"fragment float4 fcov(VO i [[stage_in]]) { float c = saturate(24.5 - length(i.p.xy - float2(32.0))); return float4(0, 0, 1, 1) * c; }\n"
"fragment float4 fcovuv(VO i [[stage_in]]) { float c = saturate((24.5 - length(i.uv * 64.0 - float2(32.0)))); return float4(0, 0, 1, 1) * c; }\n"
"fragment float4 fsolid(VO i [[stage_in]]) { return float4(0, 0, 1, 1); }\n"
"struct A2C { float4 c [[color(0)]]; };\n"
"fragment A2C fa2c(VO i [[stage_in]]) { A2C o; o.c = float4(0, 0, 1, length(i.p.xy - float2(32.0)) > 24.0 ? 0.0 : 1.0); return o; }\n"
"fragment float4 fmask(VO i [[stage_in]], uint m [[sample_mask]]) { if (length(i.p.xy - float2(32.0)) > 24.0) discard_fragment(); return float4(0, 0, 1, 1); }\n";
static id<MTLDevice> dev; static id<MTLLibrary> lib; static id<MTLCommandQueue> q;
static id<MTLRenderPipelineState> rps(NSString *f, BOOL blend, BOOL stencil, int samples, BOOL a2c, BOOL colorWrite) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"vq"]; d.fragmentFunction = [lib newFunctionWithName:f];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; d.rasterSampleCount = samples; d.alphaToCoverageEnabled = a2c;
    if (!colorWrite) d.colorAttachments[0].writeMask = MTLColorWriteMaskNone;
    if (blend) { d.colorAttachments[0].blendingEnabled = YES; d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
        d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha; d.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
        d.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
    if (stencil) d.stencilAttachmentPixelFormat = MTLPixelFormatStencil8;
    NSError *e; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&e];
    if (!p) printf("pipeline %s failed: %s\n", f.UTF8String, e.description.UTF8String); return p;
}
static void report(const char *name, id<MTLTexture> t) {
    id<MTLBuffer> b = [dev newBufferWithLength:64 * 64 * 4 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(64, 64, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:256 * 64];
    [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
    const uint8_t *p = b.contents; const uint8_t *c = p + (2 * 64 + 2) * 4, *m = p + (32 * 64 + 32) * 4, *e = p + (32 * 64 + 7) * 4;
    printf("%-22s corner(2,2)=%3u,%3u,%3u,%3u  edge(7,32)=%3u,%3u,%3u,%3u  centre=%3u,%3u,%3u,%3u\n", name, c[0], c[1], c[2], c[3], e[0], e[1], e[2], e[3], m[0], m[1], m[2], m[3]);
}
static id<MTLTexture> tex(int samples, MTLPixelFormat f) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:64 height:64 mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; d.storageMode = MTLStorageModePrivate;
    if (samples > 1) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = samples; }
    return [dev newTextureWithDescriptor:d];
}
static void run(const char *name, id<MTLRenderPipelineState> p, int samples) {
    id<MTLTexture> t = tex(1, MTLPixelFormatRGBA8Unorm), ms = samples > 1 ? tex(samples, MTLPixelFormatRGBA8Unorm) : nil;
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = ms ? ms : t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1);
    rp.colorAttachments[0].storeAction = ms ? MTLStoreActionMultisampleResolve : MTLStoreActionStore; if (ms) rp.colorAttachments[0].resolveTexture = t;
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    [re setRenderPipelineState:p]; [re drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [re endEncoding]; [cb commit]; [cb waitUntilCompleted];
    report(name, t);
}
static void run_stencil(void) {
    id<MTLTexture> t = tex(1, MTLPixelFormatRGBA8Unorm), st = tex(1, MTLPixelFormatStencil8);
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1);
    rp.stencilAttachment.texture = st; rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.clearStencil = 0; rp.stencilAttachment.storeAction = MTLStoreActionDontCare;
    MTLDepthStencilDescriptor *w = [MTLDepthStencilDescriptor new]; MTLStencilDescriptor *sw = [MTLStencilDescriptor new];
    sw.stencilCompareFunction = MTLCompareFunctionAlways; sw.depthStencilPassOperation = MTLStencilOperationReplace; w.frontFaceStencil = sw; w.backFaceStencil = sw;
    MTLDepthStencilDescriptor *r = [MTLDepthStencilDescriptor new]; MTLStencilDescriptor *sr = [MTLStencilDescriptor new];
    sr.stencilCompareFunction = MTLCompareFunctionEqual; r.frontFaceStencil = sr; r.backFaceStencil = sr;
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    [re setStencilReferenceValue:1]; [re setDepthStencilState:[dev newDepthStencilStateWithDescriptor:w]]; [re setRenderPipelineState:rps(@"fdisc", NO, YES, 1, NO, NO)];
    [re drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [re setDepthStencilState:[dev newDepthStencilStateWithDescriptor:r]]; [re setRenderPipelineState:rps(@"fsolid", NO, YES, 1, NO, YES)];
    [re drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [re endEncoding]; [cb commit]; [cb waitUntilCompleted];
    report("stencil clip", t);
}
int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IONBF, 0);
    dev = xemtl_device(); q = [dev newCommandQueue]; NSError *e = nil;
    lib = [dev newLibraryWithSource:@(kSrc) options:nil error:&e]; if (!lib) { printf("library: %s\n", e.description.UTF8String); return 2; }
    printf("device %s; expected: corner white 255,255,255,255, centre blue 0,0,255,255, fragcoord centre ~128,128\n", dev.name.UTF8String);
    run("fragcoord gradient", rps(@"fpos", NO, NO, 1, NO, YES), 1);
    run("discard circle", rps(@"fdisc", NO, NO, 1, NO, YES), 1);
    run("coverage(FragCoord)+blend", rps(@"fcov", YES, NO, 1, NO, YES), 1);
    run("coverage(uv)+blend", rps(@"fcovuv", YES, NO, 1, NO, YES), 1);
    run_stencil();
    run("alpha-to-coverage 4x", rps(@"fa2c", NO, NO, 4, YES, YES), 4);
    run("discard circle 4x", rps(@"fdisc", NO, NO, 4, NO, YES), 4);
    run("coverage+blend 4x", rps(@"fcov", YES, NO, 4, NO, YES), 4);
    return 0; } }
