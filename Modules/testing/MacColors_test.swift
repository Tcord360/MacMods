// Changes the Mac's real colors and looks at them from another app that's already open and from one
// that opens afterwards, then checks that everything is back as it was.

import AppKit
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)

/// The other app: "watch" stays open and writes its colors to a file whenever they change, "colors" prints them.
let colorsNow = {
    [NSColor.controlAccentColor, .selectedTextBackgroundColor].map { RGB($0)!.hex }.joined(separator: " ")
}
if CommandLine.arguments[1] == "colors" {
    _ = NSApplication.shared
    if CommandLine.arguments.contains("dark") { NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance { print(colorsNow()) } } else { print(colorsNow()) }
    exit(0)
}
if CommandLine.arguments[1] == "folder" {
    let icon = NSWorkspace.shared.icon(forFile: CommandLine.arguments[2])
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    icon.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64))
    NSGraphicsContext.current?.flushGraphics()
    let middle = RGB(bitmap.colorAt(x: 32, y: 40)!)!
    print(middle.blue > middle.green + 0.3 && middle.red > middle.green ? "purple" : middle.hex)
    exit(0)
}
if CommandLine.arguments[1] == "window" {
    // Another app with a window, in front.
    NSApplication.shared.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 420, height: 200), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "A window"
    window.makeKeyAndOrderFront(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.activate(ignoringOtherApps: true) }
    DispatchQueue.main.asyncAfter(deadline: .now() + Double(CommandLine.arguments[2])!) { exit(0) }
    NSApplication.shared.run()
}
if CommandLine.arguments[1] == "watch" {
    NSApplication.shared.setActivationPolicy(.accessory)
    let file = CommandLine.arguments[2]
    let timer = Timer(timeInterval: 0.1, repeats: true) { _ in try? colorsNow().write(toFile: file, atomically: true, encoding: .utf8) }
    RunLoop.main.add(timer, forMode: .common)
    NSApplication.shared.run()
}

MainActor.assumeIsolated {
    NSApplication.shared.setActivationPolicy(.accessory)
    let me = CommandLine.arguments[0]
    let watched = NSTemporaryDirectory() + "maccolors-watch.txt"
    let watcher = Process()
    watcher.executableURL = URL(fileURLWithPath: me)
    watcher.arguments = ["watch", watched]
    try? watcher.run()
    defer { watcher.terminate() }

    @MainActor func open() -> String { (try? String(contentsOfFile: watched, encoding: .utf8)) ?? "" }
    @MainActor func opened() -> String { Test.run(me, ["colors"]) }
    let keys = ColorKind.allCases.flatMap(\.keys)
    @MainActor func settings() -> NSDictionary { GlobalSettings.read(keys) as NSDictionary }

    // Every built-in accent color is its own closest, and own colors go to one that looks like it.
    Test.check("each accent color is itself", Accent.all.allSatisfy { Accent.closest(to: $0.rgb) == $0 })
    for (hex, name) in [("#30B0C7", "Teal"), ("#FFFFFF", "Graphite"), ("#000000", "Graphite"), ("#5D4037", "Rust"), ("#00C7BE", "Teal"), ("#001F5B", "Navy"), ("#0A84FF", "Blue"), ("#800020", "Crimson")] {
        let accent = Accent.closest(to: RGB(hex)!)
        Test.check("\(hex) becomes \(name)", accent.name == name, accent.name)
    }

    let suite = "com.tcord360.macmods.colors.test"
    UserDefaults().removePersistentDomain(forName: suite)
    // A highlight color that was there before.
    GlobalSettings.write(["AppleHighlightColor": "1.000000 0.749020 0.823529 Pink"], keys: ColorKind.highlight.keys)
    let before = settings()
    let beforeColors = opened()
    print("Before: \(before), \(beforeColors)")

    let tool = MacColorsTool()
    tool.colors = MacColors(store: UserDefaults(suiteName: suite)!)
    tool.start()
    Test.check("nothing changes until you choose", settings() == before)
    _ = Test.wait(upTo: 5) { !open().isEmpty }

    tool.colors.choose(RGB("#F7821B"), for: .accent)
    Test.check("an open app gets the accent color", Test.wait(upTo: 5) { open().hasPrefix("#F7821B") }, open())
    Test.check("so does a new one", opened().hasPrefix("#F7821B"), opened())

    tool.colors.choose(RGB("#33E6CC"), for: .highlight)
    Test.check("an open app gets any highlight color", Test.wait(upTo: 5) { open().hasSuffix("#C2F8F0") }, open())
    print("In dark mode: \(Test.run(me, ["colors", "dark"]))")

    tool.colors.choose(RGB("#BD542D"), for: .accent)
    Test.check("an open app gets the closest color for rust", Test.wait(upTo: 5) { open().hasPrefix("#E0383E") || open().hasPrefix("#F7821B") }, open())
    Test.wait(3)
    Test.check("a new app gets rust itself", opened().hasPrefix("#BD542D"), opened())
    Test.check("the open one keeps its color", !open().hasPrefix("#007AFF"), open())
    Test.check("rust stays chosen", tool.colors.accent?.name == "Rust")

    // Choices that tell all apps to look at their colors again don't turn the open ones blue.
    tool.colors.choose(RGB("#FFE066"), for: .highlight)
    _ = Test.wait(upTo: 5) { open().hasSuffix("#FFF6D1") }
    tool.colors.chooseForMacMods("#0080FF")
    Test.wait(3)
    Test.check("another highlight color leaves the accent color alone", open() == "#E0383E #FFF6D1" && opened() == "#BD542D #FFF6D1", "\(open()), \(opened())")
    Test.check("MacMod's own color is saved for MacMod's", UserDefaults.standard.string(forKey: ModColor.key) == "#0080FF" && ModColor.selection == ModColor.color("#0080FF"))

    // Window buttons: dots over those of the app in front.
    @MainActor func otherWindow(_ seconds: Int) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: me)
        process.arguments = ["window", "\(seconds)"]
        try? process.run()
        Test.wait(2.5)
        return process
    }
    /// The colors on screen in the middle of the three buttons, and a picture of them.
    @MainActor func buttonsOnScreen(_ app: Process, _ name: String) -> [String] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let window: AXUIElement = AX.value(element, kAXFocusedWindowAttribute) else { return [] }
        var frames: [CGRect] = []
        for attribute in [kAXCloseButtonAttribute, kAXMinimizeButtonAttribute, "AXFullScreenButton"] {
            guard let button: AXUIElement = AX.value(window, attribute), let position: AXValue = AX.value(button, kAXPositionAttribute),
                  let size: AXValue = AX.value(button, kAXSizeAttribute) else { return [] }
            var origin = CGPoint.zero, extent = CGSize.zero
            AXValueGetValue(position, .cgPoint, &origin)
            AXValueGetValue(size, .cgSize, &extent)
            frames.append(CGRect(origin: origin, size: extent))
        }
        print("button frames \(frames)")
        let area = frames[0].union(frames[2]).insetBy(dx: -10, dy: -8)
        let file = Test.out.appendingPathComponent("\(name).png").path
        _ = Test.run("/usr/sbin/screencapture", ["-x", "-R\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", file])
        guard let picture = NSImage(contentsOfFile: file)?.representations.first as? NSBitmapImageRep else { return [] }
        let scale = CGFloat(picture.pixelsWide) / area.width.rounded(.down)
        return frames.map { frame in
            // A little off the middle, where no mark is drawn.
            RGB(picture.colorAt(x: Int((frame.midX - area.minX) * scale), y: Int((frame.midY - 3.5 - area.minY) * scale))!)!.hex
        }
    }
    @MainActor func near(_ seen: [String], _ wanted: [String]) -> Bool {
        seen.count == wanted.count && zip(seen, wanted).allSatisfy { a, b in
            let a = RGB(a)!, b = RGB(b)!
            return abs(a.red - b.red) < 0.16 && abs(a.green - b.green) < 0.16 && abs(a.blue - b.blue) < 0.16
        }
    }

    // What macOS itself does with them, with Graphite both ways.
    let accentBefore = GlobalSettings.read(ColorKind.accent.keys)
    for variant in [6, 1] {
        GlobalSettings.write(["AppleAccentColor": -1, "AppleAquaColorVariant": variant], keys: ColorKind.accent.keys)
        SystemColors.tellApps()
        let app = otherWindow(6)
        print("Graphite with variant \(variant): buttons \(buttonsOnScreen(app, "maccolors-graphite-\(variant)"))")
        app.terminate()
        Test.wait(1)
    }
    GlobalSettings.write(accentBefore, keys: ColorKind.accent.keys)

    let own = MacColors(store: UserDefaults(suiteName: suite)!)
    let app = otherWindow(60)
    let usual = buttonsOnScreen(app, "maccolors-buttons-before")
    own.windowButtons.start()
    let chosenButtons = ["#3060FF", "#D040E0", "#20D0D0"]
    for (button, hex) in zip(WindowButton.allCases, chosenButtons) { own.choose(RGB(hex), for: button) }
    Test.wait(1)
    var seenButtons = buttonsOnScreen(app, "maccolors-buttons")
    Test.check("the window buttons have your colors", near(seenButtons, chosenButtons), "\(seenButtons), before \(usual)")
    if let window: AXUIElement = AX.value(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute) {
        var point = CGPoint(x: 520, y: 180)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &point)!)
        Test.wait(1)
        seenButtons = buttonsOnScreen(app, "maccolors-buttons-moved")
        Test.check("they follow a window that moves", near(seenButtons, chosenButtons), "\(seenButtons)")
    }
    Test.screenshot("maccolors-screen")
    Test.draw(NSHostingController(rootView: MacColorsSettingsView(colors: own, height: 1500, advanced: true)), "maccolors-settings-advanced")
    for button in WindowButton.allCases { own.choose(nil, for: button) }
    Test.wait(0.5)
    Test.check("without own colors nothing is drawn", !own.windowButtons.isShowing && near(buttonsOnScreen(app, "maccolors-buttons-after"), usual))
    own.windowButtons.stop()
    app.terminate()

    if tool.colors.isAvailable(.folder) {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("MacColorsTest")
        for name in ["One", "Two", "Three"] {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(folder)
        Test.wait(3)
        tool.colors.choose(RGB("#7A3FF2"), for: .folder)
        var seen = ""
        let drawn = Test.wait(upTo: 20) { seen = Test.run(me, ["folder", folder.path]); return seen == "purple" }
        Test.check("a folder is drawn in it", drawn, seen)
        Test.wait(6)
        Test.check("macOS has the folder color", GlobalSettings.read(ColorKind.folder.keys)["AppleIconAppearanceTintColor"] as? String == "Other",
                   "\(GlobalSettings.read(ColorKind.folder.keys))")
        Test.screenshot("maccolors-folders")
        try? FileManager.default.removeItem(at: folder)
    } else {
        print("skip folders: needs macOS 26")
        tool.colors.choose(RGB("#7A3FF2"), for: .folder)
        Test.check("folders are left alone", tool.colors.color(.folder) == nil)
    }
    Test.draw(tool.makeSettingsController(), "maccolors-settings")

    // Started again, as after an update: the colors are still there and nothing is lost.
    let again = MacColors(store: UserDefaults(suiteName: suite)!)
    let chosen = settings()
    again.start()
    Test.check("a restart keeps the colors", settings() == chosen && again.accent?.name == "Rust")

    tool.stop()
    Test.wait(1)
    Test.check("turned off, everything is as before", settings() == before, "\(settings())")
    Test.check("also in an open app", Test.wait(upTo: 5) { open() == beforeColors }, open())

    tool.start()
    Test.wait(3)
    Test.check("turned on, your colors are back", settings() == chosen, "\(settings())")

    // System Settings has the last word.
    GlobalSettings.write(["AppleAccentColor": 3], keys: ColorKind.accent.keys)
    tool.colors.followSystemSettings()
    Test.check("a color from System Settings wins", tool.colors.color(.accent) == nil && tool.colors.color(.highlight) != nil)
    tool.stop()
    Test.check("and stays when turned off", GlobalSettings.read(keys)["AppleAccentColor"] as? Int == 3)

    GlobalSettings.write([:], keys: keys)
    SystemColors.tellApps()
    SystemColors.redrawFolders()
    UserDefaults().removePersistentDomain(forName: suite)
    UserDefaults.standard.removeObject(forKey: ModColor.key)
    watcher.terminate()
    Test.finish()
}
