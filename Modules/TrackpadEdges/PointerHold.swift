// Keeps the pointer in place while a finger slides along an edge or draws a shape.

import AppKit
import os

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

    // Only used under the lock of TrackpadEdges.
    private static var began: TimeInterval = 0
    private static var warped: TimeInterval = 0
    private static var moves = 0
    private static var furthest = 0.0
    /// macOS puts the pointer on a whole point, which is up to 1.4 points from where it was.
    private static let rounding = 1.5
    private static let log = Logger(subsystem: "com.tcord360.macmods.trackpad", category: "pointer")

    static func begin(at point: CGPoint) {
        _ = allowed
        CGAssociateMouseAndMouseCursorPosition(0)
        began = ProcessInfo.processInfo.systemUptime
        warped = 0
        moves = 0
        furthest = 0
    }

    /// Holds it again, for when macOS let go of it. After it's put somewhere, macOS ignores the
    /// trackpad's movements for a quarter of a second, so doing that often enough keeps it still
    /// by itself. It may ignore clicks then too, so that's only for a finger that's sliding or drawing (`firmly`).
    static func keep(at point: CGPoint, firmly: Bool) {
        let time = ProcessInfo.processInfo.systemUptime
        let now = CGEvent(source: nil)?.location ?? point
        let away = Double(hypot(now.x - point.x, now.y - point.y))
        if away > rounding {
            moves += 1
            furthest = max(furthest, away)
        }
        guard away > rounding || firmly && time - warped > 0.08 else { return }
        warped = time
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(point)
    }

    static func end() {
        CGAssociateMouseAndMouseCursorPosition(1)
        let length = ProcessInfo.processInfo.systemUptime - began
        log.notice("Held for \(length, format: .fixed(precision: 2), privacy: .public) s, got away \(moves, privacy: .public) times, at most \(furthest, format: .fixed(precision: 1), privacy: .public) points")
    }
}
