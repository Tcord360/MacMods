// Reads where the fingers are on the trackpad. macOS only tells apps about touches on their own
// windows, so this uses MultitouchSupport, the private framework that the trackpad settings and
// gesture apps use. It's looked up while running: if a macOS update takes it away, the tool says it
// can't find a trackpad instead of keeping MacMod's from opening.

import AppKit
import IOKit

final class Trackpads {
    struct Pad {
        let id: UInt64
        /// In millimeters.
        let size: CGSize
        let builtIn: Bool
    }

    /// Runs on a thread of the framework.
    typealias Handler = (_ pad: Pad, _ contacts: [Contact]) -> Void

    private typealias Device = UnsafeMutableRawPointer
    private typealias FrameCallback = @convention(c) (Device, UnsafeRawPointer?, Int32, Double, Int32) -> Void

    private struct API {
        let list: @convention(c) () -> Unmanaged<CFArray>?
        let register: @convention(c) (Device, FrameCallback) -> Void
        let unregister: @convention(c) (Device, FrameCallback) -> Void
        let start: @convention(c) (Device, Int32) -> Int32
        let stop: @convention(c) (Device) -> Int32
        let size: @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
        let id: @convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32
        let isBuiltIn: @convention(c) (Device) -> Bool

        static let shared: API? = {
            let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
            guard let library = dlopen(path, RTLD_LAZY) else { return nil }
            func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
            guard let list = find("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self),
                  let register = find("MTRegisterContactFrameCallback", (@convention(c) (Device, FrameCallback) -> Void).self),
                  let unregister = find("MTUnregisterContactFrameCallback", (@convention(c) (Device, FrameCallback) -> Void).self),
                  let start = find("MTDeviceStart", (@convention(c) (Device, Int32) -> Int32).self),
                  let stop = find("MTDeviceStop", (@convention(c) (Device) -> Int32).self),
                  let size = find("MTDeviceGetSensorSurfaceDimensions", (@convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self),
                  let id = find("MTDeviceGetDeviceID", (@convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32).self),
                  let isBuiltIn = find("MTDeviceIsBuiltIn", (@convention(c) (Device) -> Bool).self) else { return nil }
            return API(list: list, register: register, unregister: unregister, start: start, stop: stop, size: size, id: id, isBuiltIn: isBuiltIn)
        }()
    }

    /// What the framework's callback, which can't carry anything along, looks things up in.
    private static let lock = NSLock()
    private static var running: [Device: Pad] = [:]
    private static var handler: Handler?

    private static let callback: FrameCallback = { device, touches, count, _, _ in
        lock.lock()
        let pad = running[device], handler = handler
        lock.unlock()
        guard let pad, let handler else { return }
        handler(pad, contacts(touches, Int(count), pad.size))
    }

    /// Each touch is a record of 96 bytes: among others its number, its state, its place from 0 to 1
    /// with the vertical axis running up, and its oval.
    static func contacts(_ touches: UnsafeRawPointer?, _ count: Int, _ size: CGSize) -> [Contact] {
        guard let touches, count > 0 else { return [] }
        return (0..<count).compactMap { index in
            let touch = touches + index * 96
            let state = touch.load(fromByteOffset: 20, as: Int32.self)
            guard state == 3 || state == 4 else { return nil }   // landing and touching; the rest is hovering or lifting
            let x = Double(touch.load(fromByteOffset: 32, as: Float.self))
            let y = Double(touch.load(fromByteOffset: 36, as: Float.self))
            guard (-0.1...1.1).contains(x), (-0.1...1.1).contains(y) else { return nil }
            return Contact(id: touch.load(fromByteOffset: 16, as: Int32.self),
                           at: CGPoint(x: min(1, max(0, x)) * size.width, y: (1 - min(1, max(0, y))) * size.height),
                           long: Double(touch.load(fromByteOffset: 60, as: Float.self)),
                           short: Double(touch.load(fromByteOffset: 64, as: Float.self)),
                           angle: Double(touch.load(fromByteOffset: 56, as: Float.self)))
        }
    }

    private(set) var pads: [Pad] = []
    var onChange: (() -> Void)?

    private var devices: [Device] = []
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var wakeObserver: NSObjectProtocol?
    private var pendingScan: DispatchWorkItem?

    func start(_ handler: @escaping Handler) {
        Self.lock.withLock { Self.handler = handler }
        scan()
        watchForDevices()
        // Touches stop coming in after sleep until the devices are opened again.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.scanSoon() }
    }

    func stop() {
        pendingScan?.cancel()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
        close()
        Self.lock.withLock { Self.handler = nil }
    }

    private func close() {
        guard let api = API.shared else { return }
        Self.lock.withLock { Self.running = [:] }
        for device in devices {
            api.unregister(device, Self.callback)
            _ = api.stop(device)
            // Not released: the framework's thread may still be using it.
        }
        devices = []
        pads = []
    }

    private func scan() {
        close()
        guard let api = API.shared, let list = api.list()?.takeRetainedValue() else { return }
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = Device(mutating: raw)
            var width: Int32 = 0, height: Int32 = 0, id: UInt64 = 0
            _ = api.size(device, &width, &height)
            _ = api.id(device, &id)
            // In hundredths of a millimeter. A Magic Mouse is taller than it's wide, and a Touch Bar is very low.
            let size = CGSize(width: Double(width) / 100, height: Double(height) / 100)
            guard size.width > size.height, size.height > 40 else { continue }
            _ = Unmanaged<AnyObject>.fromOpaque(raw).retain()   // the list lets go of it
            let pad = Pad(id: id, size: size, builtIn: api.isBuiltIn(device))
            Self.lock.withLock { Self.running[device] = pad }
            api.register(device, Self.callback)
            _ = api.start(device, 0)
            devices.append(device)
            pads.append(pad)
        }
        onChange?()
    }

    private func scanSoon() {
        pendingScan?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        pendingScan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Looks again when a trackpad is connected or taken away.
    private func watchForDevices() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, kind, IOServiceMatching("AppleMultitouchDevice"), { info, iterator in
                Trackpads.empty(iterator)
                if let info { Unmanaged<Trackpads>.fromOpaque(info).takeUnretainedValue().scanSoon() }
            }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
            guard result == KERN_SUCCESS else { continue }
            Self.empty(iterator)   // only then it starts reporting
            iterators.append(iterator)
        }
    }

    private static func empty(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }
}

/// The trackpad's own little click, which also works while another app is in front.
final class Haptics {
    private typealias Create = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Open = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private static func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }

    private let queue = DispatchQueue(label: "macmods.trackpad.haptics", qos: .userInteractive)
    private let actuators: [CFTypeRef]
    private let actuate = Haptics.find("MTActuatorActuate", Actuate.self)

    init(_ pads: [Trackpads.Pad]) {
        let create = Self.find("MTActuatorCreateFromDeviceID", Create.self), open = Self.find("MTActuatorOpen", Open.self)
        // Trackpads without a motor can't be opened.
        actuators = pads.compactMap { pad in
            guard let actuator = create?(pad.id)?.takeRetainedValue(), open?(actuator) == 0 else { return nil }
            return actuator
        }
    }

    func click(_ strength: HapticSettings.Strength) {
        // The numbers of the trackpad's own click patterns.
        let pattern: Int32 = switch strength {
        case .light: 3
        case .medium: 4
        case .strong: 6
        }
        queue.async { [actuators, actuate] in actuators.forEach { _ = actuate?($0, pattern, 0, 0, 0) } }
    }
}
