// yuvtex: does the Metal driver sample YUV IOSurface textures correctly? (camera frames are 2vuy / 420v IOSurfaces)
import Metal
import IOSurface
import CoreVideo
let dev = MTLCreateSystemDefaultDevice()!
print("device: \(dev.name)")
let W = 64, H = 16
func surf(_ fmt: OSType) -> IOSurface {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, W, H, fmt, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    return CVPixelBufferGetIOSurface(pb!)!.takeUnretainedValue()
}
let src = """
#include <metal_stdlib>
using namespace metal;
kernel void rd(texture2d<float, access::read> t [[texture(0)]], device float4 *o [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
  o[g.y * 64 + g.x] = t.read(g); }
kernel void smp(texture2d<float> t [[texture(0)]], device float4 *o [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
  constexpr sampler s(coord::pixel, filter::nearest);
  o[g.y * 64 + g.x] = t.sample(s, float2(g) + 0.5); }
"""
let lib = try! dev.makeLibrary(source: src, options: nil)
let q = dev.makeCommandQueue()!
func run(_ tex: MTLTexture, _ fn: String, _ label: String) {
    let p = try! dev.makeComputePipelineState(function: lib.makeFunction(name: fn)!)
    let n = tex.width * tex.height
    let ob = dev.makeBuffer(length: 16 * 64 * H, options: .storageModeShared)!
    memset(ob.contents(), 0x7f, ob.length)
    let cb = q.makeCommandBuffer()!; let e = cb.makeComputeCommandEncoder()!
    e.setComputePipelineState(p); e.setTexture(tex, index: 0); e.setBuffer(ob, offset: 0, index: 0)
    e.dispatchThreads(MTLSize(width: tex.width, height: tex.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 4, depth: 1))
    e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    let f = ob.contents().bindMemory(to: SIMD4<Float>.self, capacity: 64 * H)
    let a = f[0], b = f[5 * 64 + 7]
    print(String(format: "%@ %@ %dx%d: px0=(%.3f %.3f %.3f %.3f) px(7,5)=(%.3f %.3f %.3f %.3f) err=%@", label, fn, tex.width, tex.height,
                 a.x, a.y, a.z, a.w, b.x, b.y, b.z, b.w, cb.error.map { "\($0)" } ?? "none"))
    _ = n
}
// 2vuy: bytes Cb Y0 Cr Y1. Fill Y=200, Cb=90, Cr=240 -> expect a bright reddish color
let s1 = surf(kCVPixelFormatType_422YpCbCr8)
s1.lock(options: [], seed: nil)
let p1 = s1.baseAddress.assumingMemoryBound(to: UInt8.self)
for y in 0..<H { for x in stride(from: 0, to: W * 2, by: 4) { let r = y * s1.bytesPerRow + x; p1[r] = 90; p1[r+1] = 200; p1[r+2] = 240; p1[r+3] = 200 } }
s1.unlock(options: [], seed: nil)
for (pf, nm) in [(MTLPixelFormat.gbgr422, "gbgr422"), (.bgrg422, "bgrg422")] {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pf, width: W, height: H, mipmapped: false)
    d.usage = .shaderRead; d.storageMode = .shared
    if let t = dev.makeTexture(descriptor: d, iosurface: s1, plane: 0) { run(t, "smp", "2vuy-as-\(nm)"); run(t, "rd", "2vuy-as-\(nm)") } else { print("2vuy-as-\(nm): makeTexture nil") }
}
// 2vuy as rg8 / rgba8 (CoreImage fallback paths)
for (pf, nm, w) in [(MTLPixelFormat.rg8Unorm, "rg8", W), (.rgba8Unorm, "rgba8", W / 2), (.bgra8Unorm, "bgra8", W / 2)] {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pf, width: w, height: H, mipmapped: false)
    d.usage = .shaderRead; d.storageMode = .shared
    if let t = dev.makeTexture(descriptor: d, iosurface: s1, plane: 0) { run(t, "smp", "2vuy-as-\(nm)") } else { print("2vuy-as-\(nm): nil") }
}
// 420v: plane0 Y=200, plane1 CbCr=(90,240)
let s2 = surf(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
s2.lock(options: [], seed: nil)
let y0 = s2.baseAddressOfPlane(at: 0).assumingMemoryBound(to: UInt8.self)
for y in 0..<H { for x in 0..<W { y0[y * s2.bytesPerRowOfPlane(at: 0) + x] = 200 } }
let c0 = s2.baseAddressOfPlane(at: 1).assumingMemoryBound(to: UInt8.self)
for y in 0..<H/2 { for x in stride(from: 0, to: W, by: 2) { let r = y * s2.bytesPerRowOfPlane(at: 1) + x; c0[r] = 90; c0[r+1] = 240 } }
s2.unlock(options: [], seed: nil)
for (pl, pf, w, h, nm) in [(0, MTLPixelFormat.r8Unorm, W, H, "Y-r8"), (1, .rg8Unorm, W/2, H/2, "CbCr-rg8")] {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pf, width: w, height: h, mipmapped: false)
    d.usage = .shaderRead; d.storageMode = .shared
    if let t = dev.makeTexture(descriptor: d, iosurface: s2, plane: pl) { run(t, "smp", "420v-\(nm)") } else { print("420v-\(nm): nil") }
}
