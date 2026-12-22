// The Spaces (desktops) of every display, and putting one of our own windows on one of them.
//
// macOS has no public way to ask for these. The calls are looked up while running, so if a macOS
// update drops them, every Space of a display gets the same wallpaper instead.

import AppKit

struct DesktopSpace: Equatable {
    let id: UInt64
    /// Stays the same after a restart.
    let key: String
    /// The display's UUID, or nil when all displays switch Spaces together.
    let display: String?
    /// 1 for "Desktop 1".
    let number: Int
    let isCurrent: Bool
}

@MainActor
enum Spaces {
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(library, name).map { unsafeBitCast($0, to: type) }
    }

    private static let connection = symbol("SLSMainConnectionID", (@convention(c) () -> Int32).self)
    private static let copySpaces = symbol("SLSCopyManagedDisplaySpaces", (@convention(c) (Int32) -> Unmanaged<CFArray>?).self)
    private static let copyWindowSpaces = symbol("SLSCopySpacesForWindows", (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)
    private static let addWindows = symbol("SLSAddWindowsToSpaces", (@convention(c) (Int32, CFArray, CFArray) -> Void).self)
    private static let removeWindows = symbol("SLSRemoveWindowsFromSpaces", (@convention(c) (Int32, CFArray, CFArray) -> Void).self)

    /// All desktops, without full-screen apps, numbered like Mission Control does.
    static func all() -> [DesktopSpace] {
        guard let connection, let list = copySpaces?(connection())?.takeRetainedValue() as? [[String: Any]] else { return [] }
        var number = 0
        return list.flatMap { display -> [DesktopSpace] in
            let name = display["Display Identifier"] as? String
            let current = id(of: display["Current Space"] as? [String: Any])
            return (display["Spaces"] as? [[String: Any]] ?? []).compactMap { space in
                guard (space["type"] as? Int) == 0, let id = id(of: space) else { return nil }
                number += 1
                // The Mac's very first Space has no UUID.
                let uuid = space["uuid"] as? String ?? ""
                return DesktopSpace(id: id, key: uuid.isEmpty ? "first" : uuid, display: name == "Main" ? nil : name,
                                    number: number, isCurrent: id == current)
            }
        }
    }

    private static func id(of space: [String: Any]?) -> UInt64? {
        (space?["id64"] as? NSNumber ?? space?["ManagedSpaceID"] as? NSNumber)?.uint64Value
    }

    /// The Spaces a window is on.
    static func spaces(of window: NSWindow) -> [UInt64] {
        guard let connection else { return [] }
        let found = copyWindowSpaces?(connection(), 7, [window.windowNumber as NSNumber] as CFArray)?.takeRetainedValue()
        return (found as? [NSNumber] ?? []).map(\.uint64Value)
    }

    /// Moves one of our windows, already ordered in, to a Space. False if it didn't get there.
    static func move(_ window: NSWindow, to space: UInt64) -> Bool {
        let before = spaces(of: window)
        if before == [space] { return true }
        guard let connection, let addWindows, let removeWindows else { return false }
        let windows = [window.windowNumber as NSNumber] as CFArray
        addWindows(connection(), windows, [NSNumber(value: space)] as CFArray)
        let others = before.filter { $0 != space }.map { NSNumber(value: $0) }
        if !others.isEmpty { removeWindows(connection(), windows, others as CFArray) }
        return spaces(of: window) == [space]
    }
}

extension NSScreen {
    /// Stays the same when the display is plugged in again.
    var uuid: String {
        let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "display-\(id)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    var pixelEdge: Int { Int(max(frame.width, frame.height) * backingScaleFactor) }
}
