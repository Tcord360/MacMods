import AppKit
import AVFoundation
setvbuf(stdout, nil, _IOLBF, 0)
NSApplication.shared.setActivationPolicy(.accessory)
func video(_ url: URL) async throws {
    let w = 2560, h = 1440
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
    for f in 0..<300 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, a.pixelBufferPool!, &b); CVPixelBufferLockBaseAddress(b!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        for i in 0..<60 {
            c.setFillColor(CGColor(red: Double(i % 7) / 7, green: Double(i % 5) / 5, blue: Double(i % 3) / 3, alpha: 1))
            c.fill(CGRect(x: (i * 173 + f * (i % 9 + 2)) % w, y: (i * 97 + f * (i % 4)) % h, width: 300, height: 200))
        }
        CVPixelBufferUnlockBaseAddress(b!, []); a.append(b!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 60))
    }
    input.markAsFinished(); await writer.finishWriting()
}
@MainActor func cpu() -> [String: Double] {
    var r: [String: Double] = [:]
    for line in Test.run("/bin/ps", ["-axo", "pid=,cputime=,comm="]).split(separator: "\n") {
        let p = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true); guard p.count == 3 else { continue }
        let t = p[1].split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
        let n = p[0] == "\(getpid())" ? "wallpaper" : p[2].contains("WindowServer") ? "WindowServer" : p[2].contains("VTDecoder") || p[2].contains("videodecoder") ? "decoder" : ""
        if !n.isEmpty { r[n, default: 0] += t }
    }
    return r
}
MainActor.assumeIsolated {
    let place = FileManager.default.temporaryDirectory.appendingPathComponent("measure"); try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    let library = WallpaperLibrary(folder: place.appendingPathComponent("l"), suite: "measure-test")
    let engine = WallpaperEngine(library: library); engine.batteryLevel = { nil }; library.onChange = { engine.sync() }; engine.start()
    @MainActor func run(_ w: @escaping @MainActor () async -> Void) { var d = false; Task { @MainActor in await w(); d = true }; _ = Test.wait(upTo: 200) { d } }
    let v = place.appendingPathComponent("v.mp4")
    run { try! await video(v); await library.add([v]) }
    _ = Test.script("tell application \"Finder\" to close every window")
    @MainActor func m(_ what: String) { Test.wait(5); let a = cpu(); Test.wait(20); let b = cpu()
        print("MEASURE \(what): " + b.keys.sorted().map { "\($0) \(String(format: "%.1f", (b[$0]! - (a[$0] ?? 0)) * 5))%" }.joined(separator: ", ") + " playing=\(library.items.first.map { engine.isPlaying($0.id) } ?? false)") }
    m("nothing")
    library.choices.setDesktop(library.items[0].id)
    m("30 fps (before)")
    for rate in [60, 24, 15, 10] { library.setRate(rate, of: library.items[0].id, on: .desktop); _ = Test.wait(upTo: 120) { library.preparing == nil }; m("\(rate) fps") }
    engine.batteryLevel = { 10 }; engine.updatePlayback(); m("paused by battery"); exit(0)
}
