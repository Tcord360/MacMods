import AppKit

/// One tool inside MacMod's (Dock Minimize, Screenshots, Desktop Widgets, PhotoSync).
@MainActor
protocol ModTool: AnyObject {
    static var id: String { get }
    var title: String { get }
    /// SF Symbol for menus and Settings.
    var symbol: String { get }
    /// One line on what the tool does.
    var blurb: String { get }
    /// Whether the tool can be switched off without restarting MacMod's.
    var canStopLive: Bool { get }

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
    func settingsWindowWillClose()
}

extension ModTool {
    var id: String { Self.id }
    func settingsWindowWillClose() {}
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

extension Notification.Name {
    /// Posted when a tool is turned on or off.
    static let macModsToolsChanged = Notification.Name("MacModsToolsChanged")
}
