import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
NSApplication.shared.setActivationPolicy(.accessory)

MainActor.assumeIsolated {
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("SwitcherTest")
    try? FileManager.default.removeItem(at: folder)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in ["One", "Two", "Three"] { try! Data("Window \(name)".utf8).write(to: folder.appendingPathComponent("\(name).txt")) }

    /// The app in front and the title of its focused window.
    @MainActor func front() -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "none" }
        let window: AXUIElement? = AX.value(AX.app(app.processIdentifier), kAXFocusedWindowAttribute)
        let title: String = window.flatMap { AX.value($0, kAXTitleAttribute) } ?? ""
        return "\(app.localizedName ?? "?"): \(title)"
    }
    @MainActor func comesFront(_ text: String) -> Bool { Test.wait(upTo: 4) { front().contains(text) } }

    let tool = WindowSwitcherTool()
    tool.start()
    Test.wait(0.5)
    print("Accessibility allowed: \(EventTap.isAllowed), Screen Recording: \(CGPreflightScreenCaptureAccess())")
    Test.draw(tool.makeSettingsController(), "windowswitcher-settings")

    _ = Test.script("tell application \"Finder\"\nactivate\nclose every window\nopen (POSIX file \"\(folder.path)\" as alias)\nend tell")
    for name in ["One", "Two", "Three"] {
        Test.run("/usr/bin/open", ["-a", "TextEdit", folder.appendingPathComponent("\(name).txt").path])
        _ = comesFront("\(name).txt")
        Test.wait(0.5)
    }
    print("Start: \(front())")

    @MainActor func holdOption() { Test.key(58, .maskAlternate, down: true) }
    @MainActor func releaseOption() { Test.key(58, [], down: false) }
    @MainActor func tab(_ extra: CGEventFlags = []) { Test.press(48, CGEventFlags.maskAlternate.union(extra)) }

    // A quick ⌥Tab: the window before this one, in the same app.
    holdOption(); tab(); releaseOption()
    Test.check("quick ⌥Tab goes to the previous window", comesFront("Two.txt"), front())
    Test.wait(0.5)
    holdOption(); tab(); releaseOption()
    Test.check("and again goes back", comesFront("Three.txt"), front())
    Test.wait(0.5)

    // Held: the panel shows in the color chosen in MacMod's, and Tab steps through.
    UserDefaults.standard.set("#C2185B", forKey: ModColor.key)
    holdOption(); tab()
    Test.wait(1.5)
    print("Offered: \(tool.switcher.items.map { "\($0.appName)/\($0.title)" })")
    Test.check("all windows are offered", ["One", "Two", "Three", "SwitcherTest"].allSatisfy { name in
        tool.switcher.items.contains { $0.title.hasPrefix(name) } })
    Test.check("previews came in", tool.switcher.previews.count >= 4, "\(tool.switcher.previews.count)")
    Test.screenshot("windowswitcher-panel")
    let finder = tool.switcher.items.firstIndex { $0.title.hasPrefix("SwitcherTest") } ?? 0
    while tool.switcher.selection != finder, tool.switcher.selection < tool.switcher.items.count - 1 { tab() }
    releaseOption()
    Test.check("letting go switches to another app's window", comesFront("Finder: SwitcherTest"), front())
    Test.check("the panel is gone", !tool.switcher.isOpen)
    Test.wait(0.5)

    // Escape leaves everything as it was.
    holdOption(); tab()
    Test.wait(0.4)
    Test.press(53, .maskAlternate)
    releaseOption()
    Test.wait(0.7)
    Test.check("Escape stays here", front().contains("SwitcherTest"), front())

    // A minimized window is offered and comes back.
    let textEdit = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit")[0]
    let windows: [AXUIElement] = AX.value(AX.app(textEdit.processIdentifier), kAXWindowsAttribute) ?? []
    if let one = windows.first(where: { (AX.value($0, kAXTitleAttribute) as String?)?.hasPrefix("One") == true }) {
        AXUIElementSetAttributeValue(one, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        Test.wait(1.5)
        holdOption(); tab()
        Test.wait(0.8)
        let index = tool.switcher.items.firstIndex { $0.kind == .minimized && $0.title.hasPrefix("One") }
        Test.check("a minimized window is offered", index != nil)
        Test.screenshot("windowswitcher-minimized")
        if let index { while tool.switcher.selection < index { tab() } }
        releaseOption()
        Test.check("and comes back", comesFront("One.txt"), front())
    } else {
        Test.check("found the window to minimize", false)
    }

    tool.stop()
    holdOption(); tab(); releaseOption()
    Test.wait(0.5)
    Test.check("turned off, ⌥Tab does nothing", !tool.switcher.isOpen && front().contains("One.txt"), front())
    _ = Test.script("tell application \"TextEdit\" to quit saving no")
    try? FileManager.default.removeItem(at: folder)
    Test.finish()
}
