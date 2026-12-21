import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
NSApplication.shared.setActivationPolicy(.accessory)

MainActor.assumeIsolated {
    let fm = FileManager.default
    let root = fm.homeDirectoryForCurrentUser.appendingPathComponent("FinderCutTest")
    try? fm.removeItem(at: root)
    let from = root.appendingPathComponent("From"), to = root.appendingPathComponent("To")
    for dir in [from, to] { try! fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    for name in ["a.txt", "b.txt", "c.txt"] { try! Data(name.utf8).write(to: from.appendingPathComponent(name)) }

    @MainActor func isIn(_ dir: URL, _ name: String) -> Bool { fm.fileExists(atPath: dir.appendingPathComponent(name).path) }
    @MainActor func show(_ dir: URL) {
        print(Test.script("tell application \"Finder\"\nactivate\nclose every window\nopen (POSIX file \"\(dir.path)\" as alias)\nend tell"))
        Test.wait(1.5)
    }
    @MainActor func select(_ names: [String]) {
        let list = names.map { "(POSIX file \"\(from.path)/\($0)\" as alias)" }.joined(separator: ", ")
        print(Test.script("tell application \"Finder\" to select {\(list)}"))
        Test.wait(0.7)
    }

    let tool = FinderCutTool()
    tool.start()
    Test.wait(0.5)
    print("Accessibility allowed: \(EventTap.isAllowed)")
    Test.draw(tool.makeSettingsController(), "findercut-settings")

    // ⌘X, then ⌘V in another folder moves both files.
    show(from)
    select(["a.txt", "b.txt"])
    if let finder = NSWorkspace.shared.frontmostApplication {
        let focused: AXUIElement? = AX.value(AX.app(finder.processIdentifier), kAXFocusedUIElementAttribute)
        let role: String? = focused.flatMap { AX.value($0, kAXRoleAttribute) }
        print("In front: \(finder.localizedName ?? "?"), focus in \(role ?? "nothing"), key X types \(Keys.character(of: CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true)!) ?? "nothing")")
    }
    let before = NSPasteboard.general.changeCount
    Test.press(7, .maskCommand)
    Test.check("⌘X cuts two files", Test.wait(upTo: 3) { tool.statusText == "2 items cut" }, tool.statusText)
    print("Clipboard changed \(NSPasteboard.general.changeCount - before) times: \(NSPasteboard.general.types?.map(\.rawValue) ?? [])")
    Test.wait(0.3)
    Test.screenshot("findercut-note")
    Test.check("nothing has moved yet", isIn(from, "a.txt") && isIn(from, "b.txt"))
    show(to)
    Test.press(9, .maskCommand)
    Test.check("⌘V moves them", Test.wait(upTo: 5) { isIn(to, "a.txt") && isIn(to, "b.txt") && !isIn(from, "a.txt") && !isIn(from, "b.txt") })

    // Plain copy and paste still copies.
    show(from)
    select(["c.txt"])
    Test.press(8, .maskCommand)
    Test.wait(0.7)
    show(to)
    Test.press(9, .maskCommand)
    Test.check("⌘C and ⌘V still copy", Test.wait(upTo: 5) { isIn(to, "c.txt") } && isIn(from, "c.txt"))
    try? fm.removeItem(at: to.appendingPathComponent("c.txt"))

    // Copying something else after ⌘X forgets the cut.
    show(from)
    select(["c.txt"])
    Test.press(7, .maskCommand)
    _ = Test.wait(upTo: 3) { tool.statusText == "1 item cut" }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString("something else", forType: .string)
    show(to)
    Test.press(9, .maskCommand)
    Test.wait(1.5)
    Test.check("copying something else cancels the cut", isIn(from, "c.txt") && !isIn(to, "c.txt"))

    tool.stop()
    try? fm.removeItem(at: root)
    Test.finish()
}
