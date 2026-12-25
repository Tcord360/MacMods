// Keeps the pointer in place while a finger slides along an edge.

import AppKit

enum PointerHold {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    /// macOS only lets the app in front take the pointer off the trackpad, unless an app asks for this.
    private static let allowed: Void = {
        let all = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let connection = dlsym(all, "_CGSDefaultConnection").map({ unsafeBitCast($0, to: Connection.self) }),
              let set = dlsym(all, "CGSSetConnectionProperty").map({ unsafeBitCast($0, to: SetProperty.self) }) else { return }
        _ = set(connection(), connection(), "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()

    static func begin(at point: CGPoint) {
        _ = allowed
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(point)
    }

    /// Puts it back, for when it moved after all. macOS can let go of the pointer by itself, so this
    /// also holds it again.
    static func keep(at point: CGPoint) {
        CGAssociateMouseAndMouseCursorPosition(0)
        guard let now = CGEvent(source: nil)?.location, abs(now.x - point.x) > 0.5 || abs(now.y - point.y) > 0.5 else { return }
        CGWarpMouseCursorPosition(point)
    }

    static func end() { CGAssociateMouseAndMouseCursorPosition(1) }
}
