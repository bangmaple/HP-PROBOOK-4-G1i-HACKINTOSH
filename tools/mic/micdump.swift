import AVFoundation
let eng = AVAudioEngine(); let inp = eng.inputNode; let fmt = inp.inputFormat(forBus: 0)
var l: [Float] = [], r: [Float] = []
inp.installTap(onBus: 0, bufferSize: 4800, format: fmt) { b, _ in
    guard let c = b.floatChannelData else { return }
    for i in 0..<Int(b.frameLength) { l.append(c[0][i]); if b.format.channelCount > 1 { r.append(c[1][i]) } } }
try eng.start(); RunLoop.main.run(until: Date().addingTimeInterval(1.5)); eng.stop()
let d = l.withUnsafeBufferPointer { Data(buffer: $0) }; try d.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + ".L.f32"))
let e = r.withUnsafeBufferPointer { Data(buffer: $0) }; try e.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + ".R.f32"))
print(l.count, r.count)
