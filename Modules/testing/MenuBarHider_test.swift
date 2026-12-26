// Tests Menu Bar Hider on a list in memory, and on macOS 26 and later also for real: it starts an
// app with a magenta menu bar icon, hides it through macOS's list and looks at the screen.

import AppKit
import SwiftUI

let testID = "com.tcord360.macmods.menubartest"

// The same program, inside a little app, is the icon that gets hidden.
if CommandLine.arguments.contains("--icon") {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let square = NSImage(size: NSSize(width: 30, height: 14), flipped: false) { rect in
        NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1).setFill()
        rect.fill()
        return true
    }
    square.isTemplate = false
    item.button?.image = square
    DispatchQueue.main.asyncAfter(deadline: .now() + 240) { exit(0) }
    app.run()
}

/// Control Center's list, in memory.
final class MemoryStore: MenuBarStore {
    var list: [Any] = []
    var writes = 0
    func add(_ id: String, allowed: Bool = true) {
        list.append(["bundle": ["_0": id]])
        list.append(["isAllowed": allowed, "other": "kept"] as [String: Any])
    }
    func read() -> [Any]? { list }
    func write(_ new: [Any]) -> Bool {
        list = new
        writes += 1
        return true
    }
    func allowed(_ id: String) -> Bool? { TrackedList.apps(in: list)[id] }
}

/// Magenta pixels on the screen.
@MainActor
func magenta(_ name: String) -> Int {
    Test.screenshot(name)
    let file = Test.out.appendingPathComponent("\(name).png")
    guard let data = try? Data(contentsOf: file), let rep = NSBitmapImageRep(data: data) else { return -1 }
    var count = 0
    for y in 0..<min(rep.pixelsHigh, 100) {
        for x in 0..<rep.pixelsWide {
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if color.redComponent > 0.8, color.blueComponent > 0.8, color.greenComponent < 0.35 { count += 1 }
        }
    }
    return count
}

MainActor.assumeIsolated {
    NSApplication.shared.setActivationPolicy(.accessory)
    let suite = "com.tcord360.macmods.menubar.test"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)

    let store = MemoryStore()
    store.add("com.apple.Safari")
    store.add("com.apple.finder")
    store.add("com.apple.TextEdit", allowed: false)
    let hider = MenuBarHider(store: store, defaults: defaults)

    hider.start()
    Test.check("nothing is read before access was given", !hider.hasAccess && hider.apps.isEmpty)
    hider.connect()
    Test.check("the apps are listed", hider.apps.map(\.id).sorted() == ["com.apple.Safari", "com.apple.TextEdit", "com.apple.finder"],
               "\(hider.apps.map(\.id))")

    if MenuBarHider.isSupported {
        hider.setHidden("com.apple.Safari", true)
        Test.check("hiding switches the app off", store.allowed("com.apple.Safari") == false && store.allowed("com.apple.finder") == true)
        Test.check("other settings stay", (store.list[1] as? [String: Any])?["other"] as? String == "kept")

        hider.toggleReveal()
        Test.check("Show Hidden Icons brings it back", hider.isRevealing && store.allowed("com.apple.Safari") == true)
        hider.refresh()
        Test.check("and it stays chosen", hider.hidden == ["com.apple.Safari"])
        hider.toggleReveal()
        Test.check("choosing it again hides it", !hider.isRevealing && store.allowed("com.apple.Safari") == false)
        Test.check("an app switched off in System Settings is left alone", store.allowed("com.apple.TextEdit") == false)

        hider.stop()
        Test.check("turning the tool off brings the icons back", store.allowed("com.apple.Safari") == true)
        Test.check("but not ones it didn't hide", store.allowed("com.apple.TextEdit") == false)
        let again = MenuBarHider(store: store, defaults: defaults)
        again.start()
        Test.check("turning it on hides them again", store.allowed("com.apple.Safari") == false)

        _ = store.write(TrackedList.setting(true, for: ["com.apple.Safari"], in: store.list).list)
        again.refresh()
        Test.check("switching it on in System Settings wins", again.hidden.isEmpty)
        again.setHidden("com.apple.TextEdit", false)
        Test.check("an app switched off elsewhere can be shown here", store.allowed("com.apple.TextEdit") == true)
    } else {
        print("Hiding needs macOS 26; only the list was tested.")
    }

    Test.draw(MenuBarHiderTool().makeSettingsController(), "menubar-settings-no-access")
    let drawn = MenuBarHider(store: store, defaults: defaults)
    drawn.connect()
    Test.draw(NSHostingController(rootView: MenuBarHiderSettingsView(hider: drawn)), "menubar-settings")

    // For real, with macOS's own list.
    if MenuBarHider.isSupported {
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let bundle = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MenuBarTest.app")
        try? FileManager.default.removeItem(at: bundle)
        let macOS = bundle.appendingPathComponent("Contents/MacOS")
        try! FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(at: URL(fileURLWithPath: Bundle.main.executablePath!),
                                          to: macOS.appendingPathComponent("icon"))
        let info: [String: Any] = ["CFBundleIdentifier": testID, "CFBundleName": "MenuBarTest",
                                   "CFBundleExecutable": "icon", "CFBundlePackageType": "APPL", "LSUIElement": true]
        try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        Test.run("/usr/bin/codesign", ["--force", "--sign", "-", bundle.path])

        let before = magenta("real-0-before")
        Test.run("/usr/bin/open", ["-n", bundle.path, "--args", "--icon"])
        let appeared = Test.wait(upTo: 20) { magenta("real-1-shown") > before + 100 }
        Test.check("the test app's icon is in the menu bar", appeared)

        let real = ControlCenterStore()
        let listed = Test.wait(upTo: 20) { real.read().map { TrackedList.apps(in: $0)[testID] != nil } ?? false }
        Test.check("macOS lists it", listed, real.read().map { "\(TrackedList.apps(in: $0))" } ?? "the list can't be read")

        if appeared, listed {
            defaults.removePersistentDomain(forName: suite)
            let hider = MenuBarHider(store: real, defaults: defaults)
            hider.start()
            hider.connect()
            hider.setHidden(testID, true)
            Test.check("hiding it takes the icon off the menu bar",
                       Test.wait(upTo: 15) { magenta("real-2-hidden") <= before + 20 })
            hider.toggleReveal()
            Test.check("Show Hidden Icons puts it back", Test.wait(upTo: 15) { magenta("real-3-revealed") > before + 100 })
            hider.toggleReveal()
            Test.check("and hides it again", Test.wait(upTo: 15) { magenta("real-4-hidden-again") <= before + 20 })
            hider.stop()
            Test.check("turning the tool off brings it back", Test.wait(upTo: 15) { magenta("real-5-off") > before + 100 })
        }
        Test.run("/usr/bin/pkill", ["-f", "MenuBarTest.app"])
    }

    defaults.removePersistentDomain(forName: suite)
    Test.finish()
}
