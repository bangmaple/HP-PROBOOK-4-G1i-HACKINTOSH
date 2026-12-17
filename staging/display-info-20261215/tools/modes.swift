import CoreGraphics
import Foundation
let d = CGMainDisplayID()
let sz = CGDisplayScreenSize(d)
print("display \(d) builtin \(CGDisplayIsBuiltin(d)) vendor \(String(CGDisplayVendorNumber(d),radix:16)) model \(String(CGDisplayModelNumber(d),radix:16)) screenSize \(sz.width)x\(sz.height) mm  bounds \(CGDisplayBounds(d))")
if let m = CGDisplayCopyDisplayMode(d) {
  print(String(format:"CURRENT id %#x %dx%d px %dx%d %.2fHz ioflags %#x usable %d", m.ioDisplayModeID, m.width, m.height, m.pixelWidth, m.pixelHeight, m.refreshRate, m.ioFlags, m.isUsableForDesktopGUI() ? 1:0))
}
for dup in [false, true] {
  let opts = [kCGDisplayShowDuplicateLowResolutionModes as String: dup] as CFDictionary
  let ms = (CGDisplayCopyAllDisplayModes(d, opts) as? [CGDisplayMode]) ?? []
  print("--- modes dupLowRes=\(dup) count \(ms.count)")
  for m in ms { print(String(format:"  id %#x %dx%d px %dx%d %.2fHz ioflags %#x", m.ioDisplayModeID, m.width, m.height, m.pixelWidth, m.pixelHeight, m.refreshRate, m.ioFlags)) }
}
