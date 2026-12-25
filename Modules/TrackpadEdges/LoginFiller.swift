// Types a login into the app in front. It never goes through the clipboard, and the password only
// goes into a password field, so letting go of a slide by accident can't put it in a chat.

import AppKit
import Carbon.HIToolbox

struct LoginOptions: Codable, Equatable {
    /// For how many minutes it doesn't ask for Touch ID again.
    var minutes = 5
    var pressesReturn = false
    /// Also in apps that don't say what you're typing in.
    var fillsUnknown = false
}

@MainActor
enum LoginFiller {
    private enum Field: Equatable {
        case password
        /// A field of one line, and what's in it.
        case text(String)
        /// Something else, like a document.
        case other
        /// The app doesn't say.
        case unknown
    }

    private static var isBusy = false

    /// Answers with what to tell, or nil when it's all filled in.
    static func fill(_ login: Login, from store: LoginStore, _ options: LoginOptions) async -> String? {
        guard !isBusy, let app = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        isBusy = true
        defer { isBusy = false }

        var field = focused(in: app)
        if field == .unknown {
            // Apps made with web technology only say it after this.
            AXUIElementSetAttributeValue(AX.app(app), "AXManualAccessibility" as CFString, kCFBooleanTrue)
            await wait(0.4)
            field = focused(in: app)
        }
        let isUnknown = field == .unknown
        switch field {
        case .password: break
        case .other: return "Click in a username or password field first"
        case .unknown where !options.fillsUnknown: return "This app doesn't say where you're typing. You can allow it in Settings"
        case .text, .unknown:
            guard !login.username.isEmpty else { return "Click in the password field first" }
            if field != .text(login.username) {
                if case .text(let old) = field, !old.isEmpty { Keys.press(Keys.code(for: "a") ?? 0, .maskCommand) }
                await enter(login.username)
            }
            Keys.press(CGKeyCode(kVK_Tab), [])
            for _ in 0..<8 {
                await wait(0.08)
                if focused(in: app) == .password { break }
            }
            if !isUnknown, focused(in: app) != .password { return "Your username is filled in. Slide again in the password field" }
        }

        let before = element(in: app)
        let password: String
        do {
            password = try await store.password(of: login, reuse: Double(options.minutes) * 60)
        } catch {
            return (error as? LoginError)?.errorDescription ?? "Not filled in"
        }
        // The question about Touch ID was in front for a moment.
        for _ in 0..<25 where !isReady(app, before, isUnknown) { await wait(0.08) }
        guard isReady(app, before, isUnknown) else { return "Not filled in, because you're somewhere else now" }
        await enter(password)
        if !(await hasArrived(password, in: app)) {
            // A busy Mac can lose a key. Once more, slower and over what's there now.
            guard isReady(app, before, isUnknown) else { return "Not filled in, because you're somewhere else now" }
            Keys.press(Keys.code(for: "a") ?? 0, .maskCommand)
            await wait(0.05)
            await enter(password, pause: 0.03)
            guard await hasArrived(password, in: app) else { return "Check the password, because not all of it may have arrived" }
        }
        if options.pressesReturn { Keys.press(CGKeyCode(kVK_Return), []) }
        return nil
    }

    /// Whether the password field has as many characters as it should. True when the app doesn't say.
    private static func hasArrived(_ password: String, in app: pid_t) async -> Bool {
        for _ in 0..<8 {
            await wait(0.06)
            let dots: String? = element(in: app).flatMap { AX.value($0, kAXValueAttribute) }
            guard let dots, !dots.isEmpty else { return true }
            if dots.count == password.count || dots.utf16.count == password.utf16.count { return true }
        }
        return false
    }

    private static func isReady(_ app: pid_t, _ before: AXUIElement?, _ isUnknown: Bool) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app else { return false }
        if isUnknown { return true }
        let now = element(in: app)
        return focused(in: app) == .password && (before == nil || now == nil || CFEqual(before, now))
    }

    private static func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

    private static func element(in app: pid_t) -> AXUIElement? { AX.value(AX.app(app), kAXFocusedUIElementAttribute) }

    private static func focused(in app: pid_t) -> Field {
        let element = element(in: app)
        let role: String? = element.flatMap { AX.value($0, kAXRoleAttribute) }
        let subrole: String? = element.flatMap { AX.value($0, kAXSubroleAttribute) }
        if subrole == kAXSecureTextFieldSubrole { return .password }
        if role == kAXTextFieldRole || role == kAXComboBoxRole { return .text(element.flatMap { AX.value($0, kAXValueAttribute) } ?? "") }
        if role == kAXTextAreaRole { return .other }
        // macOS shields the keyboard while you type in a password field.
        return IsSecureEventInputEnabled() ? .password : .unknown
    }

    // MARK: Typing

    /// With the real keys where the keyboard layout has them, because some apps look at those.
    private static func enter(_ text: String, pause: Double = 0.008) async {
        let keys = layout()
        let source = CGEventSource(stateID: .privateState)
        for character in text {
            let key = keys[String(character)]
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: key?.code ?? 0, keyDown: down) else { continue }
                event.flags = key?.flags ?? []
                if key == nil {
                    let units = Array(String(character).utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                event.post(tap: .cgSessionEventTap)
            }
            // Characters without a key of their own get lost when others follow too soon.
            await wait(key == nil ? max(pause, 0.03) : pause)
        }
    }

    /// Every character that one key types on this keyboard, by itself or with Shift and Option. Not
    /// the accents that wait for the next key.
    private static func layout() -> [String: (code: CGKeyCode, flags: CGEventFlags)] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var keys: [String: (code: CGKeyCode, flags: CGEventFlags)] = [:]
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            let held: [(Int, CGEventFlags)] = [(0, []), (shiftKey, .maskShift), (optionKey, .maskAlternate), (shiftKey | optionKey, [.maskShift, .maskAlternate])]
            for (carbon, flags) in held {
                // The number pad, arrows and function keys come after these.
                for code in UInt16(0)...50 {
                    var dead: UInt32 = 0
                    var length = 0
                    var units = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(carbon >> 8) & 0xFF, UInt32(LMGetKbdType()), 0, &dead, units.count, &length, &units)
                    guard status == noErr, dead == 0, length > 0, units[0] >= 32 else { continue }
                    let text = String(utf16CodeUnits: units, count: length)
                    if keys[text] == nil { keys[text] = (code, flags) }
                }
            }
        }
        return keys
    }
}
