// The color of what's selected, set in Settings › General, in the settings and the menu bar dropdown.

import AppKit
import SwiftUI

MainActor.assumeIsolated {
    let colors = SelectionColors.shared

    // Every color gets the closest one macOS has, and text that can be read on it.
    let closest: [(String, MacAccent?)] = [
        ("mac", nil), ("red", .red), ("orange", .orange), ("yellow", .yellow), ("green", .green), ("teal", .green),
        ("blue", .blue), ("indigo", .purple), ("purple", .purple), ("pink", .pink), ("gray", .graphite), ("white", .graphite),
        ("#0A84FF", .blue), ("#7A4B2A", .orange), ("#800020", .red), ("#C2185B", .pink), ("#000000", .graphite),
        ("nonsense", nil), ("#12", nil),
    ]
    for (name, accent) in closest {
        colors.choice = name
        Test.check("\(name) gives macOS \(accent?.label ?? "the Mac's own")", colors.accent == accent, colors.accent?.label ?? "none")
    }
    for ready in ModColor.ready {
        let light = ModColor.luminance(ready.color), text = ModColor.luminance(ModColor.readable(on: ready.color))
        let contrast = (max(light, text) + 0.05) / (min(light, text) + 0.05)
        Test.check("text can be read on \(ready.name)", contrast >= 3, String(format: "%.1f to 1", contrast))
    }
    colors.choice = "red"
    colors.setOwn(Color(nsColor: .systemRed))
    Test.check("a ready-made color stays one while the color panel is open", colors.choice == "red", colors.choice)
    colors.setOwn(Color(.sRGB, red: 0, green: 0.5, blue: 1))
    Test.check("your own color is saved", UserDefaults.standard.string(forKey: ModColor.key) == "#0080FF", colors.choice)
    colors.choice = ModColor.mac

    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let defaults = UserDefaults.standard
    for source in ModuleSource.all { defaults.set(source.toolID == "keepawake", forKey: "tool.\(source.toolID).enabled") }
    defaults.set(true, forKey: "didWelcome")
    let controller = AppController.shared
    app.finishLaunching()
    controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))

    @MainActor func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let event = app.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.02)), inMode: .default, dequeue: true) {
                app.sendEvent(event)
            }
        } while Date() < end
    }
    @MainActor func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }
    pump(1)
    let original = NSColor.controlAccentColor.usingColorSpace(.sRGB)
    controller.openSettings(tool: nil)
    pump(1.5)
    if let root = app.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) })?.contentView,
       let page = scrollViews(in: root).max(by: { $0.frame.height < $1.frame.height }) {
        page.documentView?.scroll(NSPoint(x: 0, y: 330))
    }

    /// Opens the dropdown with the pointer on a module, takes a picture and closes it.
    @MainActor func picture(_ name: String) {
        // The same menu as under the icon, which this can close again.
        let menu = NSMenu()
        controller.fillMenu(menu)
        let top = CGPoint(x: 720, y: 60)
        for delay in [0.8, 1.0] {
            let hover = Timer(timeInterval: delay, repeats: false) { _ in
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: top.x + 40 + delay * 2, y: top.y + 70),
                        mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            RunLoop.main.add(hover, forMode: .common)
        }
        let path = Test.out.appendingPathComponent("color-\(name).png").path
        let shot = Timer(timeInterval: 2, repeats: false) { _ in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", path]
            try? process.run()
            process.waitUntilExit()
            MainActor.assumeIsolated { menu.cancelTracking() }
        }
        RunLoop.main.add(shot, forMode: .common)
        menu.popUp(positioning: nil, at: NSPoint(x: top.x, y: NSScreen.screens[0].frame.height - top.y), in: nil)
        pump(0.5)
    }

    for name in ["pink", "yellow", "teal", "#5D4037", "white"] {
        colors.choice = name
        pump(1)
        let accent = NSColor.controlAccentColor
        Test.check("MacMod's has the accent color for \(name)", MacAccent(closestTo: accent) == colors.accent, "\(accent.usingColorSpace(.sRGB)!)")
        picture(name.replacingOccurrences(of: "#", with: ""))
    }
    colors.choice = ModColor.mac
    pump(1)
    Test.check("back to the Mac's accent color", NSColor.controlAccentColor.usingColorSpace(.sRGB) == original)
    Test.finish()
}
