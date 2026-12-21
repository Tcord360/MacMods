// A keyboard or mouse event tap that waits for the Accessibility permission, comes back by itself
// when macOS switches it off, and can run on a thread of its own.

import ApplicationServices
import Foundation

final class EventTap {
    /// Return the event (changed or not) to pass it on, or nil to swallow it.
    typealias Handler = (CGEventType, CGEvent) -> CGEvent?

    private let types: [CGEventType]
    private let ownThread: Bool
    private let handler: Handler
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var waitTimer: Timer?

    /// `ownThread`: the handler runs on a separate thread, so a busy main thread can't make the
    /// pointer or scrolling stutter. Otherwise it runs on the main thread.
    init(_ types: [CGEventType], ownThread: Bool = false, handler: @escaping Handler) {
        self.types = types
        self.ownThread = ownThread
        self.handler = handler
    }

    var isRunning: Bool { port != nil }

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Starts now, or as soon as Accessibility is allowed.
    func start() {
        guard port == nil else { return }
        if EventTap.isAllowed, install() {
            waitTimer?.invalidate()
            waitTimer = nil
        } else if waitTimer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.start() }
            RunLoop.main.add(timer, forMode: .common)
            waitTimer = timer
        }
    }

    func stop() {
        waitTimer?.invalidate()
        waitTimer = nil
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let source, let runLoop { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
        CFMachPortInvalidate(port)
        if ownThread, let runLoop { CFRunLoopStop(runLoop) }
        self.port = nil
        source = nil
        runLoop = nil
    }

    private func install() -> Bool {
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<EventTap>.fromOpaque(info).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = tap.port { CGEvent.tapEnable(tap: port, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return tap.handler(type, event).map { Unmanaged.passUnretained($0) }
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        self.port = port
        self.source = source
        if ownThread {
            let ready = DispatchSemaphore(value: 0)
            let thread = Thread { [self] in
                runLoop = CFRunLoopGetCurrent()
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
                ready.signal()
                CFRunLoopRun()
            }
            thread.qualityOfService = .userInteractive
            thread.start()
            ready.wait()
        } else {
            runLoop = CFRunLoopGetMain()
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }
}
