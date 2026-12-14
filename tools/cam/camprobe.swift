// camprobe: list camera formats, grab ~30 frames via AVFoundation (no GPU display path), report mean luma.
import AVFoundation
import CoreVideo
final class D: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var n = 0; let done = DispatchSemaphore(value: 0)
    func captureOutput(_ o: AVCaptureOutput, didOutput sb: CMSampleBuffer, from c: AVCaptureConnection) {
        n += 1
        guard n % 10 == 0, let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        let planar = CVPixelBufferIsPlanar(pb)
        let base = planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0)! : CVPixelBufferGetBaseAddress(pb)!
        let w = planar ? CVPixelBufferGetWidthOfPlane(pb, 0) : CVPixelBufferGetWidth(pb)
        let h = planar ? CVPixelBufferGetHeightOfPlane(pb, 0) : CVPixelBufferGetHeight(pb)
        let bpr = planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0, cnt = 0, mx = 0
        for y in stride(from: 0, to: h, by: 8) { for x in stride(from: 0, to: planar ? w : w * 2, by: planar ? 8 : 16) {
            let v = Int(p[y * bpr + x + (planar ? 0 : 1)]); sum += v; cnt += 1; mx = max(mx, v) } }
        let fourcc = String(bytes: [24, 16, 8, 0].map { UInt8((fmt >> $0) & 0xff) }, encoding: .ascii) ?? "?"
        print("frame \(n): \(w)x\(h) \(fourcc) meanY=\(sum / max(cnt, 1)) maxY=\(mx) iosurface=\(CVPixelBufferGetIOSurface(pb) != nil)")
        if n >= 60 { done.signal() }
    }
}
let devs = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified).devices
for d in devs {
    print("device: \(d.localizedName) [\(d.uniqueID)] model=\(d.modelID)")
    for f in d.formats { let dd = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        let st = CMFormatDescriptionGetMediaSubType(f.formatDescription)
        let cc = String(bytes: [24, 16, 8, 0].map { UInt8((st >> $0) & 0xff) }, encoding: .ascii) ?? "?"
        print("  \(dd.width)x\(dd.height) \(cc) fps=\(f.videoSupportedFrameRateRanges.map { $0.maxFrameRate })") }
}
guard let dev = devs.first else { print("no camera"); exit(1) }
print("auth=\(AVCaptureDevice.authorizationStatus(for: .video).rawValue)")
let s = AVCaptureSession(); let inp = try! AVCaptureDeviceInput(device: dev); s.addInput(inp)
let out = AVCaptureVideoDataOutput(); let d = D(); out.setSampleBufferDelegate(d, queue: DispatchQueue(label: "c")); s.addOutput(out)
s.startRunning()
if d.done.wait(timeout: .now() + 12) == .timedOut { print("timeout: got \(d.n) frames") }
s.stopRunning()
