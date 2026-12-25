// The contract between MacMod's and its tool plug-ins.
//
// Each tool (Dock Minimize, Screenshots, Desktop Widgets, DroidDrop) is built as its own
// plug-in bundle (<Name>.macmod) with its own version, so one tool can be updated without
// updating MacMod's itself. This file is compiled into MacMod's and into every plug-in.
// Change it only together with `MacModAPI.version`: plug-ins built for another version
// aren't loaded.

import AppKit

enum MacModAPI {
    /// Bump when MacModPlugin or MacModHost change in an incompatible way.
    static let version = 1
    /// Info.plist key in a plug-in bundle that holds the API version it was built for.
    static let infoKey = "MacModAPIVersion"
    /// Info.plist key in a plug-in bundle that holds the tool's id.
    static let toolIDKey = "MacModToolID"
}

/// One tool inside MacMod's. A plug-in's principal class implements this.
@MainActor
@objc(MacModPlugin)
protocol MacModPlugin: NSObjectProtocol {
    /// Stable id: "dock", "screenshot", "widgets", "photosync", "wifi".
    var toolID: String { get }
    var title: String { get }
    /// SF Symbol for menus and Settings.
    var symbol: String { get }
    /// One line on what the tool does.
    var blurb: String { get }
    /// Whether the tool can be switched off without restarting MacMod's.
    var canStopLive: Bool { get }

    /// Called once, right after loading, before anything else.
    func attach(host: MacModHost)
    func start()
    func stop()

    /// A short status for the menu and Settings ("Active", "Needs permission", …).
    var statusText: String { get }
    /// True when the tool needs the user (missing permission, failed imports, …).
    var needsAttention: Bool { get }

    /// Adds the tool's own items to its submenu in the MacMod's menu.
    func buildMenu(_ menu: NSMenu)
    /// The tool's page in the Settings window.
    func makeSettingsController() -> NSViewController
    /// Called when the Settings window closes.
    @objc optional func settingsWindowWillClose()
}

/// What MacMod's offers its plug-ins.
@MainActor
@objc(MacModHost)
protocol MacModHost: NSObjectProtocol {
    /// Opens Settings on a tool's page, or on General when nil.
    func openSettings(toolID: String?)
    func restart()
    /// The menu bar icon, for hanging panels under it (nil when the icon is hidden).
    var statusButton: NSStatusBarButton? { get }
}

/// A plug-in's way back to MacMod's.
@MainActor
enum ModHost {
    static var host: MacModHost?
    static func openSettings(_ toolID: String?) { host?.openSettings(toolID: toolID) }
    static func restart() { host?.restart() }
    static var statusButton: NSStatusBarButton? { host?.statusButton }
}

/// Small helpers for building menu items.
enum ModMenu {
    static func item(_ title: String, target: AnyObject?, action: Selector?, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = target
        return i
    }

    static func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }
}

/// The color of what's selected, chosen in Settings › General for all of MacMod's.
///
/// MacMod's sets its own accent color to the closest one macOS has, so `Color.accentColor`, buttons,
/// switches and menus follow by themselves. A tool that draws a selection itself can use the exact
/// color from here. Read it when drawing: it can change at any time.
enum ModColor {
    /// In MacMod's own settings: "mac" (or nothing) for the Mac's accent color, the name of a
    /// ready-made one, or your own as #RRGGBB.
    static let key = "selectionColor"
    static let mac = "mac"

    static let ready: [(name: String, color: NSColor)] = [
        ("red", .systemRed), ("orange", .systemOrange), ("yellow", .systemYellow), ("green", .systemGreen),
        ("teal", .systemTeal), ("blue", .systemBlue), ("indigo", .systemIndigo), ("purple", .systemPurple),
        ("pink", .systemPink), ("gray", .systemGray), ("white", .white),
    ]

    static var selection: NSColor {
        color(UserDefaults.standard.string(forKey: key) ?? mac) ?? .controlAccentColor
    }

    /// Nil for the Mac's accent color, and for anything unknown.
    static func color(_ name: String) -> NSColor? {
        if let ready = ready.first(where: { $0.name == name }) { return ready.color }
        guard name.count == 7, name.hasPrefix("#"), let value = UInt32(name.dropFirst(), radix: 16) else { return nil }
        func part(_ shift: UInt32) -> CGFloat { CGFloat((value >> shift) & 255) / 255 }
        return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
    }

    /// White or black, whichever can be read on this color. White as long as it has a contrast of 3 to 1.
    static func readable(on color: NSColor) -> NSColor {
        luminance(color) <= 0.3 ? .white : .black
    }

    static func luminance(_ color: NSColor) -> Double {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ part: CGFloat) -> Double {
            let part = Double(part)
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
}
