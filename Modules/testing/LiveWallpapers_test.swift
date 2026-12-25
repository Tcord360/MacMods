import AppKit
import AVFoundation

setvbuf(stdout, nil, _IOLBF, 0)
NSApplication.shared.setActivationPolicy(.accessory)

/// A one-color video with sound off, 60 frames a second, like a heavy download.
func makeVideo(_ url: URL, _ color: CGColor, seconds: Int = 2) async throws {
    let size = CGSize(width: 1280, height: 720)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<(seconds * 60) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(.white)
        context.fill(CGRect(x: frame * 8, y: 0, width: 40, height: 40))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 60))
    }
    input.markAsFinished()
    await writer.finishWriting()
}

MainActor.assumeIsolated {
    let fm = FileManager.default
    let place = fm.temporaryDirectory.appendingPathComponent("wallpaper-test-\(UUID().uuidString)")
    try! fm.createDirectory(at: place, withIntermediateDirectories: true)
    let suite = "com.tcord360.macmods.wallpaper-test"
    UserDefaults.standard.removePersistentDomain(forName: suite)

    /// Runs async work while the app keeps going.
    @MainActor func run(_ seconds: TimeInterval = 90, _ work: @escaping @MainActor () async -> Void) {
        var done = false
        Task { @MainActor in await work(); done = true }
        if !Test.wait(upTo: seconds, until: { done }) { Test.check("finished in time", false) }
    }

    /// The color in the middle of the screen, as a person sees it.
    @MainActor func seen() -> String {
        let file = place.appendingPathComponent("seen.png")
        Test.run("/usr/sbin/screencapture", ["-x", file.path])
        guard let data = try? Data(contentsOf: file), let rep = NSBitmapImageRep(data: data),
              let color = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return "nothing" }
        let (r, g, b) = (color.redComponent, color.greenComponent, color.blueComponent)
        if r > 0.6, g < 0.45, b < 0.45 { return "red" }
        if g > 0.6, r < 0.45, b < 0.45 { return "green" }
        if b > 0.6, r < 0.45, g < 0.45 { return "blue" }
        return String(format: "%.2f %.2f %.2f", r, g, b)
    }

    let red = place.appendingPathComponent("Red.mp4"), green = place.appendingPathComponent("Green.mp4")
    run {
        try! await makeVideo(red, CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        try! await makeVideo(green, CGColor(red: 0, green: 1, blue: 0, alpha: 1))
    }
    let blue = place.appendingPathComponent("Blue.png")
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1000, bitsPerSample: 8, samplesPerPixel: 4,
                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 1600, height: 1000).fill()
    NSGraphicsContext.current = nil
    try! image.representation(using: .png, properties: [:])!.write(to: blue)

    // A catalog like Apple's, away from the real one.
    let system = place.appendingPathComponent("com.apple.wallpaper")
    let apple = system.appendingPathComponent("aerials/manifest/entries.json")
    try! fm.createDirectory(at: apple.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(#"{"version":1,"assets":[{"id":"apple-1"}],"categories":[{"id":"apple-c"}]}"#.utf8).write(to: apple)
    // And one like the catalog that comes with macOS, for a Mac that hasn't downloaded any yet.
    let builtIn = place.appendingPathComponent("built-in.json")
    try! Data(#"{"version":1,"assets":[{"id":"built-in-1"}],"categories":[{"id":"built-in-c"}]}"#.utf8).write(to: builtIn)
    let domain = "com.tcord360.macmods.aerial-test"
    let lockVideo = LockScreenVideo(root: system, builtInCatalog: builtIn, domain: domain, restartsAgent: false)

    let library = WallpaperLibrary(folder: place.appendingPathComponent("library"), suite: suite)
    let tool = LiveWallpapersTool(library: library, lockVideo: lockVideo)
    tool.engine.batteryLevel = { nil }
    tool.start()
    print("Displays: \(NSScreen.screens.map(\.uuid)), Spaces: \(Spaces.all())")
    Test.check("nothing covers macOS's wallpaper at first", tool.engine.windows.isEmpty)

    // Adding.
    run { await library.add([red, green, blue]) }
    Test.check("two videos and a picture are in", library.items.count == 3, library.problem ?? "")
    guard library.items.count == 3 else { Test.finish() }
    let (r, g, b) = (library.items[0], library.items[1], library.items[2])
    let light = library.desktopFile(of: r)
    print("Desktop copy: \(light.lastPathComponent)")
    run {
        let asset = AVURLAsset(url: light)
        let track = try? await asset.loadTracks(withMediaType: .video).first
        let rate = (try? await track?.load(.nominalFrameRate)) ?? 0
        let length = (try? await asset.load(.duration).seconds) ?? 0
        let format = (try? await track?.load(.formatDescriptions))?.first.map { CMFormatDescriptionGetMediaSubType($0) }
        Test.check("the desktop copy is HEVC", format == kCMVideoCodecType_HEVC)
        Test.check("at 30 frames a second", abs(rate - 30) < 1, "\(rate)")
        Test.check("and as long as the original", abs(length - 2) < 0.1, "\(length)")
    }

    // On the desktop.
    _ = Test.script("tell application \"System Events\" to set visible of every process whose visible is true and name is not \"Finder\" to false")
    _ = Test.script("tell application \"Finder\" to close every window")
    Test.check("nothing is set by adding", library.choices.everywhere == nil && library.selected == library.items.last?.id)
    library.selected = r.id
    library.choices.spaces["some-other-desktop"] = b.id
    tool.lockScreen.set(r, as: .desktop)
    Test.check("one click puts it on every desktop", library.choices.everywhere == r.id && library.choices.spaces.isEmpty && library.choices.lockScreen == nil)
    Test.check("it plays", Test.wait(upTo: 8) { tool.engine.isPlaying(r.id) }, "\(tool.engine.paused.map(\.label) ?? "not paused")")
    Test.wait(1.5)
    Test.check("and you see it", seen() == "red", seen())
    Test.screenshot("livewallpapers-desktop")
    let window = tool.engine.windows.values.first!
    Test.check("under the desktop icons", window.level.rawValue < Int(CGWindowLevelForKey(.desktopIconWindow)))
    Test.check("clicks go through", window.ignoresMouseEvents)

    // Every wallpaper layer, lowest last, to see what macOS puts where.
    for info in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] {
        guard let layer = info[kCGWindowLayer as String] as? Int, layer < -1000 else { continue }
        print("  layer \(layer): \(info[kCGWindowOwnerName as String] ?? "?") / \(info[kCGWindowName as String] ?? "")")
    }

    library.choices.everywhere = b.id
    Test.wait(1)
    Test.check("a picture works too", seen() == "blue", seen())
    Test.check("and plays nothing", !tool.engine.hasVideo)
    library.choices.everywhere = r.id
    _ = Test.wait(upTo: 5) { tool.engine.isPlaying(r.id) }

    // Pausing.
    let cover = NSWindow(contentRect: NSScreen.screens[0].visibleFrame, styleMask: .borderless, backing: .buffered, defer: false)
    cover.backgroundColor = .gray
    cover.isReleasedWhenClosed = false
    cover.orderFrontRegardless()
    Test.check("pauses when covered", Test.wait(upTo: 5) { !tool.engine.isPlaying(r.id) && tool.engine.paused == .covered })
    cover.close()
    Test.check("goes on when uncovered", Test.wait(upTo: 5) { tool.engine.isPlaying(r.id) })
    tool.engine.batteryLevel = { 19 }
    tool.engine.updatePlayback()
    Test.check("pauses below 20% battery", !tool.engine.isPlaying(r.id) && tool.engine.paused == .battery)
    tool.engine.batteryLevel = { 20 }
    tool.engine.updatePlayback()
    Test.check("plays with more", tool.engine.isPlaying(r.id))
    library.pauseBelow = 100
    Test.check("or always pauses on battery", !tool.engine.isPlaying(r.id))
    library.pauseBelow = 0
    tool.engine.batteryLevel = { 1 }
    tool.engine.updatePlayback()
    Test.check("or never", tool.engine.isPlaying(r.id))
    tool.engine.batteryLevel = { nil }
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    Test.check("pauses when the screen turns off", Test.wait(upTo: 2) { !tool.engine.isPlaying(r.id) })
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    Test.check("and goes on after", Test.wait(upTo: 2) { tool.engine.isPlaying(r.id) })

    // Another frame rate.
    Test.check("knows the video's own frame rate", library.items[0].highestRate == 60, "\(library.items[0].rate ?? 0)")
    library.setRate(12, of: r.id, on: .desktop)
    Test.check("makes a copy for another frame rate", Test.wait(upTo: 30) { library.preparing == nil }, library.problem ?? "")
    run {
        let file = library.desktopFile(of: library.items[0])
        let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first
        let rate = (try? await track?.load(.nominalFrameRate)) ?? 0
        Test.check("with that rate", abs(rate - 12) < 0.5, "\(rate), \(file.lastPathComponent)")
    }
    Test.check("without keeping the one from before", !fm.fileExists(atPath: light.path))
    Test.check("and plays it", Test.wait(upTo: 5) { tool.engine.isPlaying(r.id) })
    Test.wait(1)
    Test.check("in sight", seen() == "red", seen())
    library.setRate(500, of: r.id, on: .lockScreen)
    Test.check("never more than the video has", library.items[0].rateOnLockScreen == 60 && library.items[0].rateOnDesktop == 12)

    // A second Space, made the way a person does.
    /// A button in Mission Control, which the Dock shows.
    @MainActor func missionControl(_ wanted: (String) -> Bool) -> AXUIElement? {
        @MainActor func find(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
            let role: String = AX.value(element, kAXRoleAttribute) ?? ""
            let id: String = AX.value(element, kAXIdentifierAttribute) ?? ""
            let title: String = AX.value(element, kAXTitleAttribute) ?? AX.value(element, kAXDescriptionAttribute) ?? ""
            if role == kAXButtonRole, wanted(id) || wanted(title) { return element }
            guard depth < 8 else { return nil }
            for child in AX.value(element, kAXChildrenAttribute) as [AXUIElement]? ?? [] {
                if let found = find(child, depth + 1) { return found }
            }
            return nil
        }
        return find(AX.app(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")[0].processIdentifier), 0)
    }
    @MainActor func go(to number: Int) {
        Test.run("/usr/bin/open", ["-a", "Mission Control"])
        Test.wait(2)
        if let button = missionControl({ $0.hasSuffix("Desktop \(number)") }) {
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        } else {
            print("no Desktop \(number) in Mission Control")
            Test.press(53)
        }
    }
    if Spaces.all().count < 2 {
        Test.run("/usr/bin/open", ["-a", "Mission Control"])
        Test.wait(2)
        if let button = missionControl({ $0 == "mc.spaces.add" }) {
            print("Mission Control: added a desktop, \(AXUIElementPerformAction(button, kAXPressAction as CFString) == .success)")
        }
        Test.wait(1.5)
        Test.press(53)
        Test.wait(2)
    }
    let spaces = Spaces.all()
    if spaces.count > 1, let here = spaces.first(where: \.isCurrent), let other = spaces.first(where: { !$0.isCurrent }) {
        library.choices.spaces[other.key] = g.id
        Test.wait(1)
        Test.check("each Space has a window", tool.engine.windows.count == spaces.count, "\(tool.engine.windows.keys)")
        for (place, window) in tool.engine.windows {
            Test.check("on its own Space only", Spaces.spaces(of: window) == [place.space ?? 0], "\(Spaces.spaces(of: window)) \(place)")
        }
        Test.check("this Space stays red", seen() == "red", seen())
        go(to: other.number)
        let went = Test.wait(upTo: 4) { Spaces.all().first(where: \.isCurrent)?.id != here.id }
        if went {
            Test.wait(1.5)
            Test.check("the other Space is green", seen() == "green", seen())
            Test.check("only what you see plays", tool.engine.isPlaying(g.id) && !tool.engine.isPlaying(r.id))
            Test.screenshot("livewallpapers-second-space")
            go(to: here.number)
            Test.wait(2)
        } else {
            Test.check("Mission Control goes to the other Space", false)
        }
        library.choices.spaces = [:]
        Test.wait(0.5)
        Test.check("without exceptions one window does it again", tool.engine.windows.count == NSScreen.screens.count)
    } else {
        print("skip: no second Space here")
    }

    // The wallpaper choice macOS reads, from a file as macOS 15 makes it.
    do {
        let before: [String: Any] = [
            "AllSpacesAndDisplays": ["Type": "idle"], "SystemDefault": ["Type": "individual"], "Future": "kept",
            "Displays": ["some-display": ["Type": "individual"]], "Spaces": ["some-space": ["Default": ["Type": "individual"]]],
        ]
        let data = try! PropertyListSerialization.data(fromPropertyList: before, format: .binary, options: 0)
        let after = (try? PropertyListSerialization.propertyList(from: LockScreenVideo.choosing(in: data), format: nil)) as? [String: Any]
        let linked = (after?["AllSpacesAndDisplays"] as? [String: Any])?["Linked"] as? [String: Any]
        let choice = ((linked?["Content"] as? [String: Any])?["Choices"] as? [[String: Any]])?.first
        let settings = (choice?["Configuration"] as? Data).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: String]
        Test.check("the lock screen video is chosen for every desktop", settings == ["assetID": LockScreenVideo.assetID]
                   && (after?["Displays"] as? [String: Any])?.isEmpty == true && (after?["Spaces"] as? [String: Any])?.isEmpty == true)
        Test.check("and the rest of the file stays", after?["Future"] as? String == "kept")
        Test.check("a file that isn't what it should be is left alone", (try? LockScreenVideo.choosing(in: Data("nonsense".utf8))) == nil)
        let store = system.appendingPathComponent("Store/Index.plist")
        try! fm.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! data.write(to: store)
        try! fm.createDirectory(at: system.appendingPathComponent("aerials/macmods"), withIntermediateDirectories: true)
        run(10) { @MainActor in await lockVideo.choose() }
        Test.check("choosing it writes that", lockVideo.isChosen)
        run(10) { @MainActor in await lockVideo.choose() }
        try! Data("{}".utf8).write(to: system.appendingPathComponent("aerials/macmods/entries.json"))
        lockVideo.remove()
        Test.check("taking it off puts the earlier wallpaper back", !lockVideo.isChosen && (try? Data(contentsOf: store)) == data)
    }

    // The lock screen's catalog.
    run(120) { @MainActor in
        library.choices.lockScreen = r.id   // as the button does on macOS 27
        while tool.lockScreen.progress != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
    }
    let video = system.appendingPathComponent("aerials/videos/\(LockScreenVideo.assetID).mov")
    let ours = system.appendingPathComponent("aerials/macmods/entries.json")
    #if arch(x86_64)
    // Intel encoders don't make these layers, and macOS 27, the first with this, doesn't run on Intel.
    let canConvert = false
    #else
    let canConvert = true
    #endif
    if !canConvert {
        print("skip: lock screen video, \(tool.lockScreen.problem ?? "converted")")
    } else if let problem = tool.lockScreen.problem {
        Test.check("the lock screen video converts", false, problem)
    } else {
        let bytes = (try? Data(contentsOf: video)) ?? Data()
        Test.check("the lock screen video has the layers macOS wants",
                   bytes.range(of: Data("tscl".utf8)) != nil && bytes.range(of: Data("hvc1".utf8)) != nil, "\(bytes.count) bytes")
        let catalog = (try? JSONSerialization.jsonObject(with: Data(contentsOf: ours))) as? [String: Any]
        let ids = (catalog?["assets"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        Test.check("the catalog has Apple's and ours", ids == ["apple-1", LockScreenVideo.assetID], "\(ids)")
        Test.check("macOS is pointed at it", lockVideo.setting("AerialManifestLocalPathOverride") as? String == ours.path)
        Test.check("Apple's catalog is as it was", (try? String(contentsOf: apple, encoding: .utf8))?.contains(LockScreenVideo.assetID) == false)
        Test.check("it's chosen, without System Settings", lockVideo.isChosen)
        /// Where macOS thinks it downloaded the video. Another address than the catalog's makes it try again.
        func source() -> String? {
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = getxattr(video.path, LockScreenVideo.sourceAttribute, &bytes, bytes.count, 0, 0)
            return count < 0 ? nil : String(decoding: bytes.prefix(count), as: UTF8.self)
        }
        let ourAsset = (catalog?["assets"] as? [[String: Any]] ?? []).first { $0["id"] as? String == LockScreenVideo.assetID }
        let address = ourAsset?["url-4K-SDR-240FPS"] as? String
        Test.check("macOS has no reason to download it", address != nil && source() == address, source() ?? "no address")
        let rowPicture = system.appendingPathComponent("aerials/thumbnails/\(LockScreenVideo.subcategoryID).png")
        Test.check("the row has a picture", fm.fileExists(atPath: rowPicture.path))
        try? fm.removeItem(at: rowPicture)
        removexattr(video.path, LockScreenVideo.sourceAttribute, 0)
        lockVideo.refresh(name: r.name)
        Test.check("nor for a video from before", address != nil && source() == address && fm.fileExists(atPath: rowPicture.path), source() ?? "no address")
        /// The assets in our catalog after a start of MacMod's.
        @MainActor func afterRefresh() -> [String] {
            lockVideo.refresh(name: r.name)
            let catalog = (try? JSONSerialization.jsonObject(with: Data(contentsOf: ours))) as? [String: Any]
            return (catalog?["assets"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        let before = (try? fm.attributesOfItem(atPath: ours.path))?[.modificationDate] as? Date
        _ = afterRefresh()
        Test.check("an unchanged catalog is left alone", before == (try? fm.attributesOfItem(atPath: ours.path))?[.modificationDate] as? Date)
        let download = try! Data(contentsOf: apple)
        try! fm.removeItem(at: apple)
        let withoutDownload = afterRefresh()
        Test.check("without a download it's macOS's built-in catalog", withoutDownload == ["built-in-1", LockScreenVideo.assetID], "\(withoutDownload)")
        try! download.write(to: apple)
        let withDownload = afterRefresh()
        Test.check("and a new download takes over", withDownload == ["apple-1", LockScreenVideo.assetID], "\(withDownload)")
    }
    library.selected = g.id
    Test.draw(tool.makeSettingsController(), "livewallpapers-settings")
    let supported = LockScreenVideo.isSupported
    LockScreenVideo.isSupported = true
    Test.draw(tool.makeSettingsController(), "livewallpapers-settings-lockscreen")
    LockScreenVideo.isSupported = supported
    library.choices.lockScreen = nil
    Test.check("taking it off leaves nothing behind", !fm.fileExists(atPath: video.path) && !fm.fileExists(atPath: ours.path)
               && ((try? fm.contentsOfDirectory(atPath: system.appendingPathComponent("aerials/thumbnails").path)) ?? []).isEmpty
               && lockVideo.setting("AerialManifestLocalPathOverride") == nil && lockVideo.setting("AerialManifestForceLocal") == nil)

    // Removing and stopping.
    library.remove(r)
    Test.wait(0.5)
    Test.check("a removed wallpaper leaves the desktop", tool.engine.windows.isEmpty && library.choices.everywhere == nil)
    let again = WallpaperLibrary(folder: library.folder, suite: suite)
    Test.check("the rest is still there after a restart", again.items == [g, b] && again.pauseBelow == 0)
    library.choices.everywhere = g.id
    tool.stop()
    Test.check("turned off, nothing is left on screen", tool.engine.windows.isEmpty)

    UserDefaults.standard.removePersistentDomain(forName: suite)
    try? fm.removeItem(at: place)
    Test.finish()
}
