// Finds the windows to switch between, and brings one to the front.

import AppKit

/// One thing you can switch to.
struct SwitchItem: Identifiable {
    enum Kind { case window, minimized, app }

    let id: String
    let kind: Kind
    let app: NSRunningApplication
    var title: String
    let windowID: CGWindowID?
    /// The window for Accessibility; nil until looked up, and for `.app`.
    var element: AXUIElement?

    var appName: String { app.localizedName ?? "?" }
}

enum WindowList {
    // MARK: Finding windows

    /// The windows on this desktop, front to back, which is the order they were last used in.
    /// Quick: asks only the window server.
    static func onScreen() -> [SwitchItem] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        var apps: [pid_t: NSRunningApplication] = [:]
        for app in regularApps() { apps[app.processIdentifier] = app }
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, let app = apps[pid],
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  bounds["Width"] ?? 0 >= 80, bounds["Height"] ?? 0 >= 60 else { return nil }
            return SwitchItem(id: "w\(number)", kind: .window, app: app,
                              title: info[kCGWindowName as String] as? String ?? "", windowID: number)
        }
    }

    static func regularApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
    }

    /// Asks the apps themselves: fills in titles, drops things that aren't really windows, and adds
    /// minimized windows and apps that have no window here. Can take a moment, so call it off the
    /// main thread.
    static func complete(_ items: [SwitchItem], apps: [NSRunningApplication], minimized: Bool, windowless: Bool) -> [SwitchItem] {
        let own = getpid()
        var found = [[AXUIElement]?](repeating: nil, count: apps.count)
        found.withUnsafeMutableBufferPointer { buffer in
            let slots = UncheckedSlots(buffer)
            DispatchQueue.concurrentPerform(iterations: apps.count) { i in
                let pid = apps[i].processIdentifier
                // This app's own windows are known without Accessibility.
                slots.buffer[i] = pid == own ? nil : AX.value(AX.app(pid), kAXWindowsAttribute)
            }
        }

        var elements: [CGWindowID: AXUIElement] = [:]
        var answered: Set<pid_t> = []
        var extra: [SwitchItem] = []
        for (app, windows) in zip(apps, found) {
            guard let windows, !windows.isEmpty else { continue }
            for window in windows {
                guard let number = windowID(of: window) else { continue }
                answered.insert(app.processIdentifier)
                elements[number] = window
                if minimized, (AX.value(window, kAXMinimizedAttribute) as Bool?) == true {
                    extra.append(SwitchItem(id: "w\(number)", kind: .minimized, app: app,
                                            title: AX.value(window, kAXTitleAttribute) ?? "",
                                            windowID: number, element: window))
                }
            }
        }

        var result = items.compactMap { item -> SwitchItem? in
            guard let number = item.windowID else { return item }
            var item = item
            if let element = elements[number] {
                item.element = element
                if item.title.isEmpty { item.title = AX.value(element, kAXTitleAttribute) ?? "" }
            } else if answered.contains(item.app.processIdentifier) {
                return nil   // the app has windows, but this isn't one of them
            }
            return item
        }
        let shown = Set(result.map(\.id))
        result += extra.filter { !shown.contains($0.id) }

        if windowless {
            let present = Set(result.map { $0.app.processIdentifier })
            for app in apps where !present.contains(app.processIdentifier) && app.processIdentifier != own {
                result.append(SwitchItem(id: "a\(app.processIdentifier)", kind: .app, app: app, title: "", windowID: nil))
            }
        }
        return result
    }

    private struct UncheckedSlots: @unchecked Sendable {
        let buffer: UnsafeMutableBufferPointer<[AXUIElement]?>
        init(_ buffer: UnsafeMutableBufferPointer<[AXUIElement]?>) { self.buffer = buffer }
    }

    // macOS has no public way to get from an Accessibility window to its window number. This
    // function has been there since 10.x and every window tool uses it; looked up by name, so the
    // tool still loads if it ever goes away.
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let getWindow: GetWindow? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindow.self)
    }()

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var number: CGWindowID = 0
        guard let getWindow, getWindow(element, &number) == .success, number != 0 else { return nil }
        return number
    }

    // MARK: Switching

    /// Brings a window (or an app without one) to the front.
    @MainActor static func focus(_ item: SwitchItem) {
        if item.app.processIdentifier == getpid() {
            NSApp.activate(ignoringOtherApps: true)
            if let number = item.windowID { NSApp.window(withWindowNumber: Int(number))?.makeKeyAndOrderFront(nil) }
            return
        }
        let app = item.app
        // An app that hangs mustn't hang MacMod's.
        DispatchQueue.global(qos: .userInteractive).async {
            let appElement = AX.app(app.processIdentifier, timeout: 1)
            if app.isHidden { app.unhide() }
            var window = item.element
            if window == nil, let number = item.windowID {
                let all: [AXUIElement] = AX.value(appElement, kAXWindowsAttribute) ?? []
                window = all.first { windowID(of: $0) == number }
            }
            if let window {
                if (AX.value(window, kAXMinimizedAttribute) as Bool?) == true {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            // macOS may ignore a background app that asks to activate another one, but not this.
            AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            app.activate()
        }
    }
}
