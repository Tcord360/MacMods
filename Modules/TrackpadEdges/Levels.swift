// The three levels a slider can set: the sound volume, the brightness of a display and the
// keyboard's light. Only the volume has a public API; the other two use the private frameworks
// behind Control Center, looked up while running.

import AppKit
import AudioToolbox
import CoreAudio
import os

/// Something from 0 to 1. Nil when this Mac doesn't have it or doesn't let it be set.
protocol Level {
    func get() -> Double?
    func set(_ value: Double)
}

struct VolumeLevel: Level {
    private let device: AudioObjectID
    private static let volume = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                           mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static let mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                         mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    init() {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        self.device = device
    }

    func get() -> Double? {
        var address = Self.volume
        var settable = DarwinBoolean(false)
        guard device != kAudioObjectUnknown, AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return isMuted ? 0 : Double(value)
    }

    func set(_ value: Double) {
        var address = Self.volume
        var level = Float32(value)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level)
        if value > 0, isMuted {
            var address = Self.mute
            var off = UInt32(0)
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &off)
        }
    }

    private var isMuted: Bool {
        var address = Self.mute
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }
}

/// The display the pointer is on, or else the built-in one.
struct DisplayLevel: Level {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getter = dlsym(library, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
    private static let setter = dlsym(library, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }

    private let display: CGDirectDisplayID?

    init() {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let ids = [OverlayPanel.currentScreen].compactMap { $0 } + NSScreen.screens
        display = ids.compactMap { $0.deviceDescription[key] as? CGDirectDisplayID }.first { Self.read($0) != nil }
    }

    private static func read(_ display: CGDirectDisplayID) -> Double? {
        var value = Float(0)
        guard setter != nil, let getter, getter(display, &value) == 0 else { return nil }
        return Double(value)
    }

    func get() -> Double? { display.flatMap(Self.read) }

    /// In the background, because it can take longer than the finger needs for the next step. Then
    /// only the last one counts.
    func set(_ value: Double) {
        guard let display, let setter = Self.setter else { return }
        let isWaiting = Self.next.withLock { next in
            defer { next = (display, Float(value)) }
            return next != nil
        }
        guard !isWaiting else { return }
        Self.queue.async {
            guard let (display, value) = Self.next.withLock({ next in
                defer { next = nil }
                return next
            }) else { return }
            _ = setter(display, value)
        }
    }

    private static let queue = DispatchQueue(label: "macmods.trackpad.brightness", qos: .userInteractive)
    private static let next = OSAllocatedUnfairLock<(CGDirectDisplayID, Float)?>(initialState: nil)
}

struct KeyboardLightLevel: Level {
    private typealias Get = @convention(c) (NSObject, Selector, UInt64) -> Float
    private typealias Set = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool

    private static let getName = NSSelectorFromString("brightnessForKeyboard:")
    private static let setName = NSSelectorFromString("setBrightness:forKeyboard:")
    private static let client: NSObject? = {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        let client = type.init()
        return client.responds(to: getName) && client.responds(to: setName) ? client : nil
    }()

    private let keyboard: UInt64?

    init() {
        let name = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let client = Self.client, client.responds(to: name) else {
            keyboard = nil
            return
        }
        let ids = client.perform(name)?.takeRetainedValue() as? [NSNumber]
        keyboard = ids?.first?.uint64Value
    }

    func get() -> Double? {
        guard let client = Self.client, let keyboard else { return nil }
        return Double(unsafeBitCast(client.method(for: Self.getName), to: Get.self)(client, Self.getName, keyboard))
    }

    func set(_ value: Double) {
        guard let client = Self.client, let keyboard else { return }
        _ = unsafeBitCast(client.method(for: Self.setName), to: Set.self)(client, Self.setName, Float(value), keyboard)
    }
}

/// The special keys at the top of the keyboard.
enum MediaKey: Int {
    case soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
    case playPause = 16, next = 17, previous = 18, lightUp = 21, lightDown = 22

    /// `quarter`: a quarter of a normal step, as with ⇧⌥ on the keyboard.
    func press(quarter: Bool = false) {
        let held: NSEvent.ModifierFlags = quarter ? [.shift, .option] : []
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: held.union(NSEvent.ModifierFlags(rawValue: UInt(state << 8))),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: (rawValue << 16) | (state << 8), data2: -1)?
                .cgEvent
            // It has a place on the screen too, which would be the corner.
            if let now = CGEvent(source: nil)?.location { event?.location = now }
            event?.post(tap: .cghidEventTap)
        }
    }
}
