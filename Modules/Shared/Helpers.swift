// Small things the plug-ins in this repository share: reading Accessibility attributes, finding
// keys on the current keyboard layout, the Accessibility notice in Settings, and the glass look.

import AppKit
import Carbon.HIToolbox
import SwiftUI

enum AX {
    static func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success else { return nil }
        return ref as? T
    }

    static func app(_ pid: pid_t, timeout: Float = 0.25) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    /// Whether the keyboard focus of an app is in something you type in.
    static func isTyping(in pid: pid_t) -> Bool {
        guard let focused: AXUIElement = value(app(pid), kAXFocusedUIElementAttribute),
              let role: String = value(focused, kAXRoleAttribute) else { return false }
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
    }
}

enum Keys {
    static let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]

    /// The key that types `character` on the current keyboard layout, or nil if none does by
    /// itself. Main thread only.
    static func code(for character: String) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for code in UInt16(0)..<UInt16(128) {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead,
                                            chars.count, &length, &chars)
                if status == noErr, length > 0,
                   String(utf16CodeUnits: chars, count: length) == character { return code }
            }
            return nil
        }
    }

    /// The character of a key press, without Shift, Option and the like. Main thread only.
    static func character(of event: CGEvent) -> String? {
        NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased()
    }

    /// Presses and releases a key. The flags are exactly `flags`, whatever is held down.
    static func press(_ code: CGKeyCode, _ flags: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cgSessionEventTap)
        }
    }
}

/// A Settings row that asks for Accessibility while it isn't allowed, and is gone once it is.
struct AccessibilityNotice: View {
    let reason: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if !EventTap.isAllowed {
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Allow Accessibility")
                            Text(reason).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("Allow…") {
                        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                        NSWorkspace.shared.open(URL(string: url)!)
                    }
                }
            } else {
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
    }
}

/// The explanation under a section in Settings.
struct SectionNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Liquid Glass on macOS 26, a blurred material before that.
struct GlassCard: ViewModifier {
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.12)))
        }
    }
}

/// A see-through panel above everything that never takes focus from the app you're in.
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The screen the pointer is on.
    static var currentScreen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }
}
