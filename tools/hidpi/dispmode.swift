// dispmode: list display modes, or switch the main display to a mode by "looks-like WxH" + pixel width.
//   dispmode list
//   dispmode set 1920 1200 3840     (looks like 1920x1200, 3840 px backing = HiDPI)
import CoreGraphics
import Foundation
let d = CGMainDisplayID()
let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(d, opts) as? [CGDisplayMode]) ?? []
let cur = CGDisplayCopyDisplayMode(d)
let a = CommandLine.arguments
if a.count >= 2 && a[1] == "set" && a.count >= 5, let w = Int(a[2]), let h = Int(a[3]), let pw = Int(a[4]) {
    guard let m = modes.filter({ $0.width == w && $0.height == h && $0.pixelWidth == pw })
            .max(by: { $0.refreshRate < $1.refreshRate }) else { print("no such mode"); exit(1) }
    var cfg: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&cfg)
    CGConfigureDisplayWithDisplayMode(cfg, d, m, nil)
    let r = CGCompleteDisplayConfiguration(cfg, .permanently)
    print("set \(m.width)x\(m.height) pixels \(m.pixelWidth)x\(m.pixelHeight) @\(m.refreshRate) -> \(r.rawValue)")
} else {
    for m in modes {
        let mark = (cur.map { $0.ioDisplayModeID == m.ioDisplayModeID } ?? false) ? " *current*" : ""
        print("looks \(m.width)x\(m.height)  pixels \(m.pixelWidth)x\(m.pixelHeight)  \(m.refreshRate) Hz  id \(m.ioDisplayModeID)\(mark)")
    }
}
