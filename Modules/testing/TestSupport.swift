// Helpers for the tests: checks, key presses as if from a keyboard, and pictures.

import AppKit
import SwiftUI

@MainActor
enum Test {
    static let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    private static var failures = 0

    static func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        print("\(ok ? "ok  " : "FAIL") \(what)\(detail.isEmpty ? "" : " (\(detail))")")
        if !ok { failures += 1 }
    }

    static func finish() -> Never {
        print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// Lets the app run for a while.
    static func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.02))) }
    }

    static func wait(upTo seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            wait(0.05)
        }
        return done()
    }

    static func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], down: Bool) {
        let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        wait(0.03)
    }

    static func press(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        key(code, flags, down: true)
        key(code, flags, down: false)
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try? process.run()
        // Keep the run loop going: the tool may need this app's event tap to answer.
        while process.isRunning { wait(0.02) }
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func script(_ source: String) -> String { run("/usr/bin/osascript", ["-e", source]) }

    static func screenshot(_ name: String) {
        run("/usr/sbin/screencapture", ["-x", out.appendingPathComponent("\(name).png").path])
    }

    /// Draws a Settings page to a picture.
    static func draw(_ controller: NSViewController, _ name: String) {
        let window = NSWindow(contentViewController: controller)
        window.orderFrontRegardless()
        wait(0.7)
        let view = controller.view
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
        }
        window.orderOut(nil)
    }
}
