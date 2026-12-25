// Changes the Mac's real colors and looks at them from another app that's already open and from one
// that opens afterwards, then checks that everything is back as it was.

import AppKit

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
    for (hex, name) in [("#30B0C7", "Teal"), ("#FFFFFF", "Graphite"), ("#000000", "Graphite"), ("#5D4037", "Rust"), ("#0A84FF", "Blue"), ("#800020", "Crimson")] {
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

    if tool.colors.isAvailable(.folder) {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("MacColorsTest")
        for name in ["One", "Two", "Three"] {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(folder)
        Test.wait(3)
        tool.colors.choose(RGB("#7A3FF2"), for: .folder)
        Test.wait(3)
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
    watcher.terminate()
    Test.finish()
}
