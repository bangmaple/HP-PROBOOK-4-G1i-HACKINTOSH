import CoreGraphics
let d = CGMainDisplayID()
if let m = CGDisplayCopyDisplayMode(d) { print("main \(d) current looks \(m.width)x\(m.height) px \(m.pixelWidth)x\(m.pixelHeight) id \(m.ioDisplayModeID) flags 0x\(String(m.ioFlags, radix:16))") }
var n: UInt32 = 0; var ids = [CGDirectDisplayID](repeating: 0, count: 8); CGGetOnlineDisplayList(8, &ids, &n); print("online", ids[0..<Int(n)])
