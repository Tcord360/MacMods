// The menu bar dropdown follows the order and visibility set in Settings › General.

import AppKit
import SwiftUI

MainActor.assumeIsolated {
    @MainActor func texts(in view: NSView) -> [String] {
        ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts)
    }

    // The layout on its own.
    let abcd = ["a", "b", "c", "d"]
    typealias Item = DropdownLayout.Item
    typealias Group = DropdownLayout.Group
    func modules(_ ids: String...) -> [Item] { ids.map(Item.module) }
    Test.check("nothing saved gives the standard order", DropdownLayout(standard: abcd).items == abcd.map(Item.module))
    Test.check("a new module goes below the one it normally follows",
               DropdownLayout(standard: abcd, items: modules("d", "b", "a")).items == modules("d", "b", "c", "a"))
    Test.check("removed and repeated modules are dropped",
               DropdownLayout(standard: abcd, items: modules("x", "d", "d", "c", "b", "a")).items == modules("d", "c", "b", "a"))
    let grouped = [Item.group(Group(id: "g", name: "G", modules: ["b", "x"]))] + modules("a", "d")
    Test.check("a new module goes below the group of the one it normally follows",
               DropdownLayout(standard: abcd, items: grouped).items
                   == [.group(Group(id: "g", name: "G", modules: ["b"]))] + modules("c", "a", "d"))

    var layout = DropdownLayout(standard: abcd)
    layout.move(.module("a"), to: 9)
    layout.move(.module("d"), to: -1)
    Test.check("moves stop at the ends", layout.items == modules("d", "b", "c", "a"), "\(layout.items)")
    let one = layout.addGroup(named: "One")
    layout.move("b", toGroup: one)
    layout.move("c", toGroup: one)
    let two = layout.addGroup(named: " ")
    Test.check("modules go into a group", layout.group(one)?.modules == ["b", "c"] && layout.items.count == 4, "\(layout.items)")
    layout.move(.groupStart(two), to: 3)
    Test.check("a group doesn't go inside a group",
               layout.groups.count == 2 && layout.group(one)?.modules == ["b", "c"], "\(layout.items)")
    layout.step(.module("d"), by: 1)
    layout.step(.module("d"), by: 1)
    Test.check("a module steps into a group", layout.group(containing: "d")?.id == two, "\(layout.items)")
    layout.move("d", toGroup: nil)
    Test.check("a module leaves its group", layout.group(containing: "d") == nil)
    let shownGroups = layout.visibleItems.compactMap { item -> String? in
        if case .group(let group) = item { return group.id } else { return nil }
    }
    Test.check("empty groups aren't in the dropdown", shownGroups == [one], "\(shownGroups)")
    Test.check("a blank name gets a stand-in", layout.group(two)?.title == "Group")
    layout.removeGroup(one)
    Test.check("deleting a group keeps its modules",
               layout.groups.count == 1 && Set(layout.rows).isSuperset(of: abcd.map(DropdownLayout.Row.module)), "\(layout.items)")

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
    /// Both at once: a control waits for the button to come up before anything else runs.
    @MainActor func click(x: CGFloat, row: CGFloat) {
        mouse(.mouseMoved, point(x: x, row: row))
        post(.leftMouseDown, point(x: x, row: row))
        post(.leftMouseUp, point(x: x, row: row))
        pump(0.5)
    }
    @MainActor func typeText(_ text: String) {
        for character in text {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: character == "\r" ? 36 : 0, keyDown: down)
                let units = Array(String(character).utf16)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
                pump(0.03)
            }
        }
    }
    @MainActor func order() -> [String] {
        controller.dropdown.rows.compactMap { row -> String? in
            if case .module(let id) = row { return id } else { return nil }
        }
    }
    @MainActor func drag(row from: CGFloat, to: CGFloat, x: CGFloat = 120, picture: String? = nil) {
        mouse(.mouseMoved, point(x: x, row: from))
        mouse(.leftMouseDown, point(x: x, row: from))
        for step in 1...20 { mouse(.leftMouseDragged, point(x: x, row: from + (to - from) * CGFloat(step) / 20)) }
        if let picture { pump(0.3); Test.screenshot(picture) }
        mouse(.leftMouseUp, point(x: x, row: to))
        pump(0.4)
    }

    var expected = ids
    drag(row: 0, to: 3.2, picture: "dropdown-dragging")
    expected.insert(expected.remove(at: 0), at: 3)
    Test.check("dragging down moves a module down", order() == expected, "\(order())")
    drag(row: 8, to: 0)
    expected.insert(expected.remove(at: 8), at: 0)
    Test.check("dragging up moves a module up", order() == expected, "\(order())")

    let hiddenID = expected[0]
    click(x: 446, row: 0)
    Test.check("the switch hides a module", controller.dropdown.hidden == [hiddenID], "\(controller.dropdown.hidden)")

    // A group: add it, name it, put the last two modules in it, and take it to the top.
    let count = CGFloat(ids.count)
    click(x: 50, row: count)
    typeText("Mac utils")
    Test.check("a new group can be named right away", controller.dropdown.groups.map(\.name) == ["Mac utils"],
               "\(controller.dropdown.groups)")
    typeText("\r")
    let last = Array(expected.suffix(2))
    drag(row: count - 1, to: count)
    drag(row: count - 2, to: count, picture: "dropdown-into-group")
    Test.check("modules can be dragged into a group", controller.dropdown.groups.first?.modules == [last[1], last[0]],
               "\(controller.dropdown.items)")
    drag(row: count - 2, to: 0, x: 330, picture: "dropdown-dragging-group")
    Test.check("a group can be dragged with its modules",
               order() == [last[1], last[0]] + expected.dropLast(2) && controller.dropdown.groups.first?.modules.count == 2,
               "\(controller.dropdown.items)")
    window.orderOut(nil)

    Test.check("the dropdown shows the group instead of its modules, and no hidden module",
               menuRows() == ["Mac utils"] + expected.dropFirst().dropLast(2).map(name), "\(menuRows())")
    let menu = NSMenu()
    controller.fillMenu(menu)
    let submenu = menu.items.first { $0.title == "Mac utils" }?.submenu
    Test.check("the group's submenu has its modules, each with its own submenu",
               submenu?.items.map(\.title) == [last[1], last[0]].map(name) && submenu?.items.allSatisfy { $0.submenu != nil } == true)
    if let tool = controller.tool(hiddenID) {
        Test.check("a hidden module keeps running", controller.isRunning(tool) == (hiddenID == "keepawake"), hiddenID)
    }
    let reloaded = DropdownLayout(standard: ids, defaults: .standard)
    Test.check("the layout is saved", reloaded == controller.dropdown)

    // Opening the app again shows Settings, but a click on a tool's notification doesn't.
    @MainActor func settingsOpen() -> Bool { app.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) } }
    @MainActor func reopen() { _ = controller.applicationShouldHandleReopen(app, hasVisibleWindows: false) }
    Test.check("Settings is closed", !settingsOpen())
    NotificationCenter.default.post(name: AppController.notificationClicked, object: nil)
    reopen()
    pump(1.2)
    Test.check("a clicked notification doesn't open Settings", !settingsOpen())
    pump(1)
    reopen()
    NotificationCenter.default.post(name: AppController.notificationClicked, object: nil)
    pump(1.2)
    Test.check("nor when macOS reports the click second", !settingsOpen())
    pump(1)
    reopen()
    pump(1.2)
    Test.check("opening the app again shows Settings", settingsOpen())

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

    // Choosing the update in the menu asks right away, however slow GitHub is.
    _ = Test.wait(upTo: 60) { !controller.updater.isBusy }
    controller.updater.get = { _ in
        try await Task.sleep(for: .seconds(20))
        throw AppUpdateError("too slow")
    }
    controller.updater.offer([UpdateItem(kind: .host(HostRelease(version: "1.0.9999", build: 9999)), title: "MacMod's",
                                         fromVersion: "1.0.1", toVersion: "1.0.9999", fromBuild: nil)])
    let updateMenu = NSMenu()
    controller.fillMenu(updateMenu)
    final class Seen: @unchecked Sendable { var question: String? }
    let seen = Seen()
    let look = Timer(timeInterval: 0.5, repeats: false) { _ in
        MainActor.assumeIsolated {
            guard let window = app.modalWindow else { return }
            seen.question = window.contentView.map { texts(in: $0).joined(separator: " / ") }
            app.abortModal()
        }
    }
    RunLoop.main.add(look, forMode: .common)
    if let index = updateMenu.items.firstIndex(where: { $0.title == "Update MacMod's and Restart…" }) {
        updateMenu.performActionForItem(at: index)
    }
    pump(1)
    Test.check("the update question appears right away", seen.question?.contains("Install this update?") == true,
               seen.question ?? "none")

    // The open dropdown, with the pointer on the group.
    // The menu holds up everything else while it's open, so the timer ends the test.
    let picture = Test.out.appendingPathComponent("dropdown-open.png").path
    if let button = controller.statusButton, let frame = button.window?.frame {
        for delay in [1.0, 1.2] {
            let target = CGPoint(x: frame.minX + 40 + CGFloat(delay), y: 74)
            let hover = Timer(timeInterval: delay, repeats: false) { _ in
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                        mouseCursorPosition: target, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            RunLoop.main.add(hover, forMode: .common)
        }
    }
    let timer = Timer(timeInterval: 3, repeats: false) { _ in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", picture]
        try? process.run()
        process.waitUntilExit()
        MainActor.assumeIsolated { Test.finish() }
    }
    RunLoop.main.add(timer, forMode: .common)
    controller.statusButton?.performClick(nil)
    pump(5)
    Test.finish()
}
