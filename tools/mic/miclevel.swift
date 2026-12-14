// Records 3 s from the default input device and prints RMS/peak per 0.5 s (no file written).
import AVFoundation
let eng = AVAudioEngine()
let inp = eng.inputNode
let fmt = inp.inputFormat(forBus: 0)
print("input:", AVCaptureDevice.default(for: .audio)?.localizedName ?? "?", fmt)
var acc: [Float] = []; var peak: Float = 0
inp.installTap(onBus: 0, bufferSize: 4800, format: fmt) { buf, _ in
    guard let ch = buf.floatChannelData else { return }
    for i in 0..<Int(buf.frameLength) { let v = ch[0][i]; acc.append(v*v); peak = max(peak, abs(v)) }
    if acc.count >= Int(fmt.sampleRate/2) {
        let rms = sqrt(acc.reduce(0,+)/Float(acc.count)); print(String(format: "rms %.5f (%.1f dBFS) peak %.4f", rms, 20*log10(max(rms,1e-9)), peak))
        acc.removeAll(); peak = 0
    }
}
try eng.start(); RunLoop.main.run(until: Date().addingTimeInterval(3.2)); eng.stop()
