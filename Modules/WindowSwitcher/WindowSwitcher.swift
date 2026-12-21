// Window Switcher: hold ⌥ and press Tab to go through every open window, not just every app.
// Let go of ⌥ to switch. A quick ⌥Tab goes straight to the window you used before this one.

import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor
final class WindowSwitcher: ObservableObject {
    static let store = UserDefaults(suiteName: "com.tcord360.macmods.windowswitcher") ?? .standard
    private static func setting(_ key: String) -> Bool { store.object(forKey: key) as? Bool ?? true }

    @Published var showPreviews = WindowSwitcher.setting("showPreviews") {
        didSet { Self.store.set(showPreviews, forKey: "showPreviews") }
    }
    @Published var showMinimized = WindowSwitcher.setting("showMinimized") {
        didSet { Self.store.set(showMinimized, forKey: "showMinimized") }
    }
    @Published var showWindowless = WindowSwitcher.setting("showWindowless") {
        didSet { Self.store.set(showWindowless, forKey: "showWindowless") }
    }

    /// What's on offer while the switcher is open; empty while it's closed.
    @Published private(set) var items: [SwitchItem] = []
    @Published private(set) var selection = 0
    /// Pictures of the windows, kept so the next time opens with them.
    @Published private(set) var previews: [CGWindowID: NSImage] = [:]

    var isOpen: Bool { session != nil }
    /// Set for each time the switcher opens, so late answers for an earlier time are dropped.
    private var session: UUID?
    private lazy var panel = SwitcherPanel(switcher: self)
    private var showTimer: Timer?
    private var releaseTimer: Timer?

    private lazy var tap = EventTap([.keyDown, .flagsChanged]) { [weak self] type, event in
        MainActor.assumeIsolated { self == nil ? event : self!.handle(type, event) }
    }

    func start() { tap.start() }

    func stop() {
        close()
        tap.stop()
        previews = [:]
    }

    var statusText: String { EventTap.isAllowed ? "Active" : "Needs Accessibility" }

    // MARK: Keys

    private func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        let flags = event.flags.intersection(Keys.modifiers)
        if type == .flagsChanged {
            if isOpen, !flags.contains(.maskAlternate) { switchToSelection() }
            return event
        }

        let key = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        guard isOpen else {
            guard key == 48, flags == .maskAlternate || flags == [.maskAlternate, .maskShift] else { return event }
            return open(backwards: flags.contains(.maskShift)) ? nil : event
        }
        switch key {
        case 48: move(by: flags.contains(.maskShift) ? -1 : 1, wrap: !isRepeat)   // Tab
        case 124: move(by: 1, wrap: !isRepeat)
        case 123: move(by: -1, wrap: !isRepeat)
        case 125: move(by: panel.columns, wrap: false)
        case 126: move(by: -panel.columns, wrap: false)
        case 36, 76, 49: switchToSelection()   // Return, Enter, Space
        case 53: close()   // Escape
        default: break
        }
        return nil   // nothing typed while it's open ends up in the app behind it
    }

    // MARK: Opening and closing

    private func open(backwards: Bool) -> Bool {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let windows = WindowList.onScreen()
        let id = UUID()
        session = id
        items = windows
        // The first window is the one you're in, unless the app in front has no window.
        let first = windows.first?.app.processIdentifier == front ? 1 : 0
        selection = backwards ? max(windows.count - 1, 0) : min(first, max(windows.count - 1, 0))

        let apps = WindowList.regularApps(), minimized = showMinimized, windowless = showWindowless
        DispatchQueue.global(qos: .userInteractive).async {
            let complete = WindowList.complete(windows, apps: apps, minimized: minimized, windowless: windowless)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in self?.update(complete, for: id, first: first, backwards: backwards) }
            }
        }
        if showPreviews, CGPreflightScreenCaptureAccess() { Task { await loadPreviews(for: id) } }

        // A quick ⌥Tab switches without showing anything.
        let timer = Timer(timeInterval: 0.13, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.session == id, !self.items.isEmpty else { return }
                self.panel.show()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        showTimer = timer

        // In case letting go of ⌥ was missed (a password field hides the keyboard from other apps).
        let release = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if !CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) { self?.switchToSelection() }
            }
        }
        RunLoop.main.add(release, forMode: .common)
        releaseTimer = release
        return true
    }

    /// The full list has come in. Keeps the selected window selected.
    private func update(_ complete: [SwitchItem], for id: UUID, first: Int, backwards: Bool) {
        guard session == id else { return }
        let selected = items.indices.contains(selection) ? items[selection].id : nil
        let untouched = selection == (backwards ? items.count - 1 : min(first, items.count - 1))
        items = complete
        if untouched {
            selection = backwards ? complete.count - 1 : min(first, complete.count - 1)
        } else if let index = complete.firstIndex(where: { $0.id == selected }) {
            selection = index
        }
        selection = min(max(selection, 0), max(complete.count - 1, 0))
        if panel.isVisible || showTimer?.isValid == false { panel.show() }
    }

    private func close() {
        session = nil
        showTimer?.invalidate()
        releaseTimer?.invalidate()
        showTimer = nil
        releaseTimer = nil
        panel.hide()
        items = []
        selection = 0
    }

    // MARK: Choosing

    private func move(by step: Int, wrap: Bool) {
        guard !items.isEmpty else { return }
        let next = selection + step
        if items.indices.contains(next) {
            selection = next
        } else if wrap {
            selection = (next + items.count) % items.count
        }
    }

    func select(_ id: String) {
        if let index = items.firstIndex(where: { $0.id == id }) { selection = index }
    }

    func switchToSelection() {
        guard isOpen else { return }
        let item = items.indices.contains(selection) ? items[selection] : nil
        close()
        if let item { WindowList.focus(item) }
    }

    // MARK: Previews

    private func loadPreviews(for id: UUID) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
        guard session == id else { return }
        let wanted = Set(items.compactMap(\.windowID))
        await withTaskGroup(of: (CGWindowID, NSImage)?.self) { group in
            for window in content.windows where wanted.contains(window.windowID) {
                group.addTask {
                    let config = SCStreamConfiguration()
                    let scale = min(1, 480 / max(window.frame.width, window.frame.height, 1))
                    config.width = max(Int(window.frame.width * scale), 1)
                    config.height = max(Int(window.frame.height * scale), 1)
                    config.showsCursor = false
                    config.ignoreShadowsSingleWindow = true
                    let filter = SCContentFilter(desktopIndependentWindow: window)
                    guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    else { return nil }
                    return (window.windowID, NSImage(cgImage: image, size: .zero))
                }
            }
            for await result in group {
                if let (number, image) = result { previews[number] = image }
            }
        }
        // Forget windows that are gone.
        if session == id {
            let known = Set(items.compactMap(\.windowID))
            previews = previews.filter { known.contains($0.key) }
        }
    }
}
