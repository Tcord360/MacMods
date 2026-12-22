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
