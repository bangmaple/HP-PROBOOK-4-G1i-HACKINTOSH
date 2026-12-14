import Metal
import Foundation
let d = MTLCreateSystemDefaultDevice()!
let src = """
#include <metal_stdlib>
using namespace metal;
kernel void k(device float *o [[buffer(0)]], uint i [[thread_position_in_grid]]) {
  float a = float(i) * 1e-6, b = 1.0001;
  for (int j = 0; j < 4096; j++) { a = fma(a, b, 0.0001); b = fma(b, 0.99999, 0.00001); }
  o[i] = a + b;
}
"""
let lib = try! d.makeLibrary(source: src, options: nil)
let p = try! d.makeComputePipelineState(function: lib.makeFunction(name: "k")!)
let n = 1 << 20
let buf = d.makeBuffer(length: n * 4, options: .storageModePrivate)!
let q = d.makeCommandQueue()!
let secs = Double(CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "6")!
let t0 = Date(); var iters = 0
while Date().timeIntervalSince(t0) < secs {
  let cb = q.makeCommandBuffer()!; let e = cb.makeComputeCommandEncoder()!
  e.setComputePipelineState(p); e.setBuffer(buf, offset: 0, index: 0)
  e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
  e.endEncoding(); cb.commit(); cb.waitUntilCompleted(); iters += 1
}
let dt = Date().timeIntervalSince(t0)
let gflops = Double(iters) * Double(n) * 4096 * 4 / dt / 1e9
print(d.name, String(format: "iters %d in %.1fs  ~%.0f GFLOPS", iters, dt, gflops))
