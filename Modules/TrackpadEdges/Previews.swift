// What a slide is going through, for its popup: the tab or desktop you land on, and how far down a
// page is. Reading from other apps can take a moment, so that happens in the background.

import AppKit

enum Previews {
    fileprivate static let queue = DispatchQueue(label: "macmods.trackpad.previews", qos: .userInteractive)

    /// The title of the window in front, which is that of its tab in nearly every app.
    @MainActor
    static func windowTitle(_ done: @escaping @MainActor (String?) -> Void) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return done(nil) }
        queue.async {
            let window: AXUIElement? = AX.value(AX.app(pid), kAXFocusedWindowAttribute)
            let title: String? = window.flatMap { AX.value($0, kAXTitleAttribute) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(title?.isEmpty == true ? nil : title) } }
        }
    }

    /// Reads the scroll bar of what's under the pointer.
    final class ScrollPosition: @unchecked Sendable {
        private let sideways: Bool
        /// Only used on `queue`.
        private var bar: AXUIElement?

        init(at point: CGPoint, sideways: Bool) {
            self.sideways = sideways
            Previews.queue.async { self.find(at: point) }
        }

        /// From 0 to 1, or nil when the app doesn't say.
        func read(_ done: @escaping @MainActor (Double?) -> Void) {
            // The app needs a moment to scroll first.
            Previews.queue.asyncAfter(deadline: .now() + 0.03) {
                let value: Double? = self.bar.flatMap { AX.value($0, kAXValueAttribute) }
                DispatchQueue.main.async { MainActor.assumeIsolated { done(value.map { min(1, max(0, $0)) }) } }
            }
        }

        private func find(at point: CGPoint) {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.25)
            var found: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success else { return }
            for _ in 0..<30 {
                guard let element = found else { return }
                AXUIElementSetMessagingTimeout(element, 0.25)
                if let bar: AXUIElement = AX.value(element, sideways ? kAXHorizontalScrollBarAttribute : kAXVerticalScrollBarAttribute) {
                    AXUIElementSetMessagingTimeout(bar, 0.25)
                    self.bar = bar
                    return
                }
                found = AX.value(element, kAXParentAttribute)
            }
        }
    }

    /// How many desktops (and full screen apps) the current display has, and which one is in front.
    static func desktops() -> (count: Int, current: Int)? {
        typealias Connection = @convention(c) () -> Int32
        typealias Active = @convention(c) (Int32) -> UInt64
        typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
        let all = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let connection = dlsym(all, "_CGSDefaultConnection").map({ unsafeBitCast($0, to: Connection.self) }),
              let active = dlsym(all, "CGSGetActiveSpace").map({ unsafeBitCast($0, to: Active.self) }),
              let copy = dlsym(all, "CGSCopyManagedDisplaySpaces").map({ unsafeBitCast($0, to: Displays.self) }),
              let displays = copy(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let now = active(connection())
        for display in displays {
            let ids = (display["Spaces"] as? [[String: Any]] ?? []).map { ($0["id64"] as? NSNumber)?.uint64Value }
            if let current = ids.firstIndex(of: now) { return (ids.count, current) }
        }
        return nil
    }
}
