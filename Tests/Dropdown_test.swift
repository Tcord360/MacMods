// The menu bar dropdown follows the order and visibility set in Settings › General.

import AppKit
import SwiftUI

MainActor.assumeIsolated {
    // The layout on its own.
    let abcd = ["a", "b", "c", "d"]
    Test.check("nothing saved gives the standard order", DropdownLayout(standard: abcd).order == abcd)
    Test.check("a new module goes below the one it normally follows",
               DropdownLayout(standard: abcd, order: ["d", "b", "a"]).order == ["d", "b", "c", "a"])
    Test.check("removed and repeated modules are dropped",
               DropdownLayout(standard: abcd, order: ["x", "d", "d", "c", "b", "a"]).order == ["d", "c", "b", "a"])
    var layout = DropdownLayout(standard: abcd)
    layout.move("a", to: 9)
    layout.move("d", to: -1)
    Test.check("moves stop at the ends", layout.order == ["d", "b", "c", "a"], "\(layout.order)")

    /// Lets the app run for a while and handle its events (Test.wait doesn't pass on mouse events).
    @MainActor func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let event = NSApp.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.02)), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        } while Date() < end
    }

    // The app with its real plug-ins; only Keep Awake is on.
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let defaults = UserDefaults.standard
    let ids = ModuleSource.all.map(\.toolID)
    for id in ids { defaults.set(id == "keepawake", forKey: "tool.\(id).enabled") }
    defaults.set(true, forKey: "didWelcome")
    let controller = AppController.shared
    app.finishLaunching()
    controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    pump(1)
    Test.check("the plug-ins loaded", controller.tools.count >= 5, "\(controller.tools.count)")

    @MainActor func name(_ id: String) -> String {
        controller.tool(id)?.title ?? "\(ModuleSource.source(id)!.name) (not installed)"
    }
    /// The module rows of the dropdown, which sit between its first two separators.
    @MainActor func menuRows() -> [String] {
        let menu = NSMenu()
        controller.fillMenu(menu)
        return menu.items.split(whereSeparator: \.isSeparatorItem).dropFirst().first.map { $0.map(\.title) } ?? []
    }
    Test.check("the dropdown starts in the standard order", menuRows() == ids.map(name), "\(menuRows())")

    // Drag and click in the editor with the mouse.
    let editor = NSHostingController(rootView: DropdownEditor(app: controller).frame(width: 460))
    let window = NSWindow(contentViewController: editor)
    window.setFrameOrigin(NSPoint(x: 200, y: 150))
    app.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    pump(1)

    @MainActor func point(x: CGFloat, row: CGFloat) -> CGPoint {
        let content = window.contentRect(forFrameRect: window.frame)
        let top = NSScreen.screens[0].frame.height - content.maxY
        return CGPoint(x: content.minX + x, y: top + (row + 0.5) * DropdownEditor.rowHeight)
    }
    @MainActor func post(_ type: CGEventType, _ p: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    @MainActor func mouse(_ type: CGEventType, _ p: CGPoint) {
        post(type, p)
        pump(0.04)
    }
    @MainActor func drag(row from: CGFloat, to: CGFloat, picture: String? = nil) {
        mouse(.mouseMoved, point(x: 120, row: from))
        mouse(.leftMouseDown, point(x: 120, row: from))
        for step in 1...20 { mouse(.leftMouseDragged, point(x: 120, row: from + (to - from) * CGFloat(step) / 20)) }
        if let picture { pump(0.3); Test.screenshot(picture) }
        mouse(.leftMouseUp, point(x: 120, row: to))
        pump(0.4)
    }

    var expected = ids
    drag(row: 0, to: 3.2, picture: "dropdown-dragging")
    expected.insert(expected.remove(at: 0), at: 3)
    Test.check("dragging down moves a module down", controller.dropdown.order == expected, "\(controller.dropdown.order)")
    drag(row: 8, to: 0)
    expected.insert(expected.remove(at: 8), at: 0)
    Test.check("dragging up moves a module up", controller.dropdown.order == expected, "\(controller.dropdown.order)")

    let hiddenID = expected[0]
    mouse(.mouseMoved, point(x: 446, row: 0))
    // Both at once: a switch waits for the button to come up before anything else runs.
    post(.leftMouseDown, point(x: 446, row: 0))
    post(.leftMouseUp, point(x: 446, row: 0))
    pump(0.5)
    Test.check("the switch hides a module", controller.dropdown.hidden == [hiddenID], "\(controller.dropdown.hidden)")
    window.orderOut(nil)

    Test.check("the dropdown follows the new order, without the hidden module",
               menuRows() == expected.dropFirst().map(name), "\(menuRows())")
    if let tool = controller.tool(hiddenID) {
        Test.check("a hidden module keeps running", controller.isRunning(tool) == (hiddenID == "keepawake"), hiddenID)
    }
    let reloaded = DropdownLayout(standard: ids, defaults: .standard)
    Test.check("the layout is saved", reloaded == controller.dropdown)

    // Pictures: the Settings page, scrolled to the dropdown section, and the open dropdown.
    controller.openSettings(tool: nil)
    pump(1)
    @MainActor func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }
    if let root = app.keyWindow?.contentView,
       let page = scrollViews(in: root).max(by: { $0.frame.height < $1.frame.height }), let doc = page.documentView {
        doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? doc.frame.height : 0))
    }
    pump(0.7)
    Test.screenshot("settings-general")

    let arranged = controller.dropdown
    controller.dropdown.reset()
    Test.check("Reset brings back the standard dropdown", controller.dropdown.isStandard && menuRows() == ids.map(name))
    for id in ids { controller.dropdown.setShown(id, false) }
    let empty = NSMenu()
    controller.fillMenu(empty)
    let doubled = zip(empty.items, empty.items.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem }
    Test.check("hiding every module leaves a tidy dropdown", !doubled && empty.items.contains { $0.title == "Settings…" })
    controller.dropdown = arranged

    // The menu holds up everything else while it's open, so the timer ends the test.
    let picture = Test.out.appendingPathComponent("dropdown-open.png").path
    let timer = Timer(timeInterval: 1.5, repeats: false) { _ in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", picture]
        try? process.run()
        process.waitUntilExit()
        MainActor.assumeIsolated { Test.finish() }
    }
    RunLoop.main.add(timer, forMode: .common)
    controller.statusButton?.performClick(nil)
    pump(3)
    Test.finish()
}
