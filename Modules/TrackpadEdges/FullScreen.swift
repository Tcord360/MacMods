// Whether the app in front is in full screen.

import AppKit

enum FullScreen {
    static func isFront() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        // With a short timeout, so an app that hangs doesn't hold up the slide.
        guard let window: AXUIElement = AX.value(AX.app(app.processIdentifier), kAXFocusedWindowAttribute) else { return false }
        AXUIElementSetMessagingTimeout(window, 0.25)
        let isFull: Bool? = AX.value(window, "AXFullScreen")
        return isFull == true
    }
}
