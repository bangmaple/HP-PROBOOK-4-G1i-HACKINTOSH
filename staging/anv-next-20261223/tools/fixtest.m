// fixtest.m: short off-screen checks around the ported fixes; every value is compared with a CPU-computed answer.
// build: clang++ -x objective-c++ -std=c++17 -fobjc-arc -O1 -framework Metal -framework Foundation fixtest.m -o fixtest
#import <Metal/Metal.h>
#include <math.h>
static NSString *src = @R"MSL(
#include <metal_stdlib>
using namespace metal;
constant uint tab[64] = {3,1,4,1,5,9,2,6,5,3,5,8,9,7,9,3,2,3,8,4,6,2,6,4,3,3,8,3,2,7,9,5,
                         0,2,8,8,4,1,9,7,1,6,9,3,9,9,3,7,5,1,0,5,8,2,0,9,7,4,9,4,4,5,9,2};
struct Out { float mat; float mac; float hf; int conv; uint loop; uint table; uint bits; float sel; };
kernel void k(device const float4 *in [[buffer(0)]], device Out *o [[buffer(1)]], uint i [[thread_position_in_grid]]) {
  float4 v = in[i];
  float2x3 a = float2x3(float3(v.x, v.y, v.z), float3(v.w, v.x, v.y));
  float2x3 b = float2x3(float3(v.z, v.w, v.x), float3(v.y, v.z, v.w));
  float2x2 m = transpose(a) * b;                      // non-square transpose product
  o[i].mat = m[0][0] + 2*m[0][1] + 4*m[1][0] + 8*m[1][1];
  float s = saturate(v.x * 0.25f - v.y * 0.125f);     // multiply-add with modifiers and saturate
  o[i].mac = -s * v.z + v.w * v.x - v.y * v.z + s;
  half h = half(v.x) * 0.5h + 1.25h; h = h * 2.0h - half(v.y) * 0.25h; h = select(h, 3.0h, h > 3.0h);
  o[i].hf = float(h);
  o[i].conv = int(char(v.x * -3.0f)) + int(trunc(v.y * 7.75f));
  uint n = 0; for (uint j = 0; j < 40; j++) { if (((i + j) % 3) == 0) continue; if (n > 200 + (i & 63)) break; n += j; }
  o[i].loop = n;
  o[i].table = tab[i & 63] * 100 + tab[(i * 7) & 63];
  o[i].bits = extract_bits(i * 2654435761u, 5, 11) + insert_bits(i, 0x5au, 8, 7);
  o[i].sel = v.x > v.y ? 1.5f : (v.z > v.w ? -2.25f : v.x);
}
struct V { float4 p [[position]]; };
vertex V vs(uint v [[vertex_id]]) { V o; o.p = float4(float2((v << 1) & 2, v & 2) * 2 - 1, 0.5, 1); return o; }
fragment float4 fs(V in [[stage_in]], device atomic_uint *c [[buffer(0)]], constant float4 &col [[buffer(1)]]) {
  atomic_fetch_add_explicit(c, 1, memory_order_relaxed); return col; }
)MSL";
typedef struct { float mat, mac, hf; int conv; unsigned loop, table, bits; float sel; } Out;
static const unsigned tab[64] = {3,1,4,1,5,9,2,6,5,3,5,8,9,7,9,3,2,3,8,4,6,2,6,4,3,3,8,3,2,7,9,5,
                                 0,2,8,8,4,1,9,7,1,6,9,3,9,9,3,7,5,1,0,5,8,2,0,9,7,4,9,4,4,5,9,2};
static int bad;
static void chk(const char *n, unsigned i, double g, double w, double tol) { if (!(fabs(g - w) <= tol) && bad++ < 20) printf("BAD %s[%u] got %g want %g\n", n, i, g, w); }
int main(void) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil;
  id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { NSLog(@"%@", e); return 2; }
  id<MTLCommandQueue> q = [d newCommandQueue]; enum { N = 4096, W = 256, H = 128 };
  id<MTLBuffer> in = [d newBufferWithLength:N*16 options:0], out = [d newBufferWithLength:N*sizeof(Out) options:0];
  float *f = (float *)in.contents; unsigned r = 12345; for (int i = 0; i < N*4; i++) { r = r * 1103515245u + 12345u; f[i] = ((r >> 16) & 255) / 64.0f; }  // exact in half
  id<MTLComputePipelineState> cp = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e]; if (!cp) { NSLog(@"%@", e); return 2; }
  id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
  [ce setComputePipelineState:cp]; [ce setBuffer:in offset:0 atIndex:0]; [ce setBuffer:out offset:0 atIndex:1];
  [ce dispatchThreads:MTLSizeMake(N,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)]; [ce endEncoding]; [cb commit]; [cb waitUntilCompleted];
  if (cb.status != MTLCommandBufferStatusCompleted) { NSLog(@"%@", cb.error); return 1; }
  Out *o = (Out *)out.contents;
  for (unsigned i = 0; i < N; i++) {
    float x = f[4*i], y = f[4*i+1], z = f[4*i+2], w = f[4*i+3];
    double m00 = x*z + y*w + z*x, m01 = w*z + x*w + y*x, m10 = x*y + y*z + z*w, m11 = w*y + x*z + y*w;
    chk("mat", i, o[i].mat, m00 + 2*m01 + 4*m10 + 8*m11, 2e-3);
    double s = fmin(fmax(x*0.25 - y*0.125, 0), 1); chk("mac", i, o[i].mac, -s*z + w*x - y*z + s, 1e-4);
    double h = (x*0.5 + 1.25)*2 - y*0.25; if (h > 3) h = 3; chk("half", i, o[i].hf, h, 0.01);
    chk("conv", i, o[i].conv, (int)truncf(x*-3.0f) + (int)truncf(y*7.75f), 0);
    unsigned n = 0; for (unsigned j = 0; j < 40; j++) { if ((i+j)%3 == 0) continue; if (n > 200 + (i & 63)) break; n += j; } chk("loop", i, o[i].loop, n, 0);
    chk("table", i, o[i].table, tab[i&63]*100 + tab[(i*7)&63], 0);
    unsigned u = i*2654435761u; chk("bits", i, o[i].bits, ((u >> 5) & 2047) + ((i & ~(127u << 8)) | (0x5au << 8)), 0);
    chk("sel", i, o[i].sel, x > y ? 1.5 : (z > w ? -2.25 : x), 0);
  }
  printf("compute: %d bad\n", bad);
  // the same pipeline with the visibility query off, on, off; then the same pipeline on alternating render targets
  MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [l newFunctionWithName:@"vs"]; pd.fragmentFunction = [l newFunctionWithName:@"fs"];
  pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; id<MTLRenderPipelineState> rp = [d newRenderPipelineStateWithDescriptor:pd error:&e]; if (!rp) { NSLog(@"%@", e); return 2; }
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
  id<MTLTexture> t[2] = {[d newTextureWithDescriptor:td], [d newTextureWithDescriptor:td]};
  id<MTLBuffer> cnt = [d newBufferWithLength:4 options:0], vis = [d newBufferWithLength:64 options:0], rb = [d newBufferWithLength:W*H*4*2 options:0];
  int before = bad;
  for (int mask = 0; mask < 2; mask++) for (int rep = 0; rep < 8; rep++) {
    *(unsigned *)cnt.contents = 0; memset(vis.contents, 0, 64); cb = [q commandBuffer];
    float col[2][4] = {{1,0,rep/7.0f,1},{0,1,1-rep/7.0f,1}};
    for (int p = 0; p < 4; p++) {
      MTLRenderPassDescriptor *rd = [MTLRenderPassDescriptor new]; rd.colorAttachments[0].texture = t[p&1]; rd.colorAttachments[0].loadAction = p < 2 ? MTLLoadActionClear : MTLLoadActionLoad; rd.colorAttachments[0].storeAction = MTLStoreActionStore;
      rd.visibilityResultBuffer = vis; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rd];
      [re setRenderPipelineState:rp]; [re setFragmentBuffer:cnt offset:0 atIndex:0]; [re setFragmentBytes:col[p&1] length:16 atIndex:1];
      [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
      [re setVisibilityResultMode:mask ? MTLVisibilityResultModeBoolean : MTLVisibilityResultModeCounting offset:p*8]; [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
      [re setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0]; [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
    }
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    for (int p = 0; p < 2; p++) [be copyFromTexture:t[p] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(W,H,1) toBuffer:rb destinationOffset:p*W*H*4 destinationBytesPerRow:W*4 destinationBytesPerImage:W*H*4];
    [be endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted) { NSLog(@"%@", cb.error); return 1; }
    chk("atomic", rep, *(unsigned *)cnt.contents, 12.0*W*H, 0);
    unsigned long long *vr = (unsigned long long *)vis.contents; for (int p = 0; p < 4; p++) chk(mask ? "visbool" : "viscount", rep*4+p, mask ? vr[p] != 0 : vr[p], mask ? 1 : W*H, 0);
    unsigned char *px = (unsigned char *)rb.contents; for (int p = 0; p < 2; p++) for (int i = 0; i < W*H; i++) for (int c = 0; c < 3; c++) chk("pixel", i, px[(p*W*H+i)*4+2-c], roundf(col[p][c]*255), 1);
  }
  printf("render: %d bad\n", bad - before); printf(bad ? "FIXTEST FAILED\n" : "FIXTEST OK\n"); return bad != 0; } }
