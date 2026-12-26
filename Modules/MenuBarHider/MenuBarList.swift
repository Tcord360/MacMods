// The list behind System Settings › Menu Bar › "Allow in the Menu Bar" (macOS 26 and later).
//
// macOS 27 broke the old way of hiding menu bar icons (a very wide icon that pushes the others off
// the screen), and no public API hides another app's icon. macOS's own switch does: Control Center
// keeps one `isAllowed` flag per app in `trackedApplications`, and the menu bar follows it within a
// second. Apple doesn't document the list, so a macOS update can change it. Then nothing gets
// hidden and nothing else happens.
//
// The method comes from Barback (https://github.com/kaia-swiss/barback, MIT, see LICENSE-Barback.txt).

import Foundation

/// Where the list is read and written. The tests use one in memory.
protocol MenuBarStore {
    /// Alternating keys and values: [app, its settings, app, its settings, …]. Nil without access.
    func read() -> [Any]?
    func write(_ list: [Any]) -> Bool
}

enum TrackedList {
    private static func bundleID(_ key: Any) -> String? {
        ((key as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String
    }

    /// Whether each app in the list may show its icon.
    static func apps(in list: [Any]) -> [String: Bool] {
        var apps: [String: Bool] = [:]
        for i in stride(from: 0, to: list.count - 1, by: 2) {
            guard let id = bundleID(list[i]), let value = list[i + 1] as? [String: Any],
                  let allowed = value["isAllowed"] as? Bool else { continue }
            apps[id] = allowed
        }
        return apps
    }

    /// The list with `isAllowed` set for these apps, and the apps that changed. Everything else
    /// stays as it was.
    static func setting(_ allowed: Bool, for ids: Set<String>, in list: [Any]) -> (list: [Any], changed: Set<String>) {
        var list = list
        var changed = Set<String>()
        for i in stride(from: 0, to: list.count - 1, by: 2) {
            guard let id = bundleID(list[i]), ids.contains(id), var value = list[i + 1] as? [String: Any],
                  let before = value["isAllowed"] as? Bool, before != allowed else { continue }
            value["isAllowed"] = allowed
            list[i + 1] = value
            changed.insert(id)
        }
        return (list, changed)
    }
}

/// The real list, in Control Center's preferences. It goes through cfprefsd, so the menu bar
/// notices a change. The functions that take another app's container are private CoreFoundation.
struct ControlCenterStore: MenuBarStore {
    static let container = NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter"
    static let file = URL(fileURLWithPath: container + "/Library/Preferences/group.com.apple.controlcenter.plist")

    private static let domain = "group.com.apple.controlcenter" as CFString
    private static let key = "trackedApplications" as CFString

    private typealias CopyFunction = @convention(c) (CFString, CFString, CFString, CFString, CFString) -> Unmanaged<CFPropertyList>?
    private typealias SetFunction = @convention(c) (CFString, CFPropertyList?, CFString, CFString, CFString, CFString) -> Void
    private typealias SyncFunction = @convention(c) (CFString, CFString, CFString, CFString) -> DarwinBoolean

    private static func function<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(dlopen(nil, RTLD_NOW), name).map { unsafeBitCast($0, to: T.self) }
    }

    func read() -> [Any]? {
        guard let copy = Self.function("_CFPreferencesCopyValueWithContainer", CopyFunction.self),
              let data = copy(Self.key, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost,
                              Self.container as CFString)?.takeRetainedValue() as? Data else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any]
    }

    func write(_ list: [Any]) -> Bool {
        guard let set = Self.function("_CFPreferencesSetValueWithContainer", SetFunction.self),
              let sync = Self.function("_CFPreferencesSynchronizeWithContainer", SyncFunction.self),
              let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
        else { return false }
        set(Self.key, data as CFData, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost,
            Self.container as CFString)
        return sync(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost, Self.container as CFString).boolValue
    }
}
