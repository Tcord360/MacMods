import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
NSApplication.shared.setActivationPolicy(.accessory)

/// What reaches the apps, seen from behind the tool's own tap.
final class Seen {
    static var wheel: [(lines: Int64, fixed: Double, points: Int64)] = []
    static var sideButtons = 0
    static var keys: [(code: Int64, flags: CGEventFlags)] = []
}

MainActor.assumeIsolated {
    let mask: CGEventMask = [CGEventType.scrollWheel, .otherMouseDown, .otherMouseUp, .keyDown]
        .reduce(0) { $0 | (1 << CGEventMask($1.rawValue)) }
    let watcher = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                    eventsOfInterest: mask, callback: { _, type, event, _ in
        switch type {
        case .scrollWheel:
            Seen.wheel.append((event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
                               event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
                               event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)))
        case .otherMouseDown, .otherMouseUp: Seen.sideButtons += 1
        case .keyDown: Seen.keys.append((event.getIntegerValueField(.keyboardEventKeycode), event.flags))
        default: break
        }
        return Unmanaged.passUnretained(event)
    }, userInfo: nil)!
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, watcher, 0), .commonModes)

    @MainActor func scroll(_ lines: Int32, unit: CGScrollEventUnit = .line) -> (lines: Int64, fixed: Double, points: Int64)? {
        Seen.wheel = []
        CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)?
            .post(tap: .cghidEventTap)
        _ = Test.wait(upTo: 2) { !Seen.wheel.isEmpty }
        return Seen.wheel.first
    }
    @MainActor func click(_ button: Int64) {
        Seen.sideButtons = 0
        Seen.keys = []
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: NSEvent.mouseLocation, mouseButton: .center)
            event?.setIntegerValueField(.mouseEventButtonNumber, value: button)
            event?.post(tap: .cghidEventTap)
        }
        Test.wait(0.6)
    }

    let tool = MouseTool()
    tool.mouse.settings = MouseSettings()
    let plain = scroll(2)
    let plainPixels = scroll(20, unit: .pixel)
    print("Without the tool: \(String(describing: plain)), trackpad-like \(String(describing: plainPixels))")

    tool.start()
    Test.wait(0.5)
    print("Accessibility allowed: \(EventTap.isAllowed)")
    Test.draw(tool.makeSettingsController(), "mousetools-settings")

    var seen = scroll(2)
    Test.check("the wheel is left alone at first", seen?.lines == plain?.lines && seen?.points == plain?.points, "\(String(describing: seen))")

    tool.mouse.settings.reverseWheel = true
    seen = scroll(2)
    Test.check("the wheel is reversed", seen != nil && seen!.lines == -plain!.lines && seen!.fixed == -plain!.fixed && seen!.points == -plain!.points, "\(String(describing: seen))")
    seen = scroll(20, unit: .pixel)
    Test.check("the trackpad isn't", seen?.points == plainPixels?.points && seen?.points != 0, "\(String(describing: seen))")

    tool.mouse.settings.reverseWheel = false
    tool.mouse.settings.evenSteps = true
    tool.mouse.settings.linesPerNotch = 3
    seen = scroll(9)
    Test.check("a fast notch scrolls 3 lines", seen?.lines == 3, "\(String(describing: seen))")
    seen = scroll(-1)
    Test.check("a slow notch back scrolls 3 lines", seen?.lines == -3, "\(String(describing: seen))")

    click(3)
    Test.check("the back button presses ⌘[", Seen.sideButtons == 0 && Seen.keys.count == 1 && Seen.keys[0].code == 33 && Seen.keys[0].flags.contains(.maskCommand), "\(Seen.keys)")
    click(4)
    Test.check("the forward button presses ⌘]", Seen.sideButtons == 0 && Seen.keys.count == 1 && Seen.keys[0].code == 30, "\(Seen.keys)")
    tool.mouse.settings.button4 = .nothing
    click(3)
    Test.check("a button left to the app gets through", Seen.sideButtons == 2 && Seen.keys.isEmpty)
    tool.mouse.settings = MouseSettings()

    tool.stop()
    Test.wait(0.3)
    click(3)
    Test.check("turned off, the button gets through", Seen.sideButtons == 2 && Seen.keys.isEmpty, "\(Seen.sideButtons) events, keys \(Seen.keys)")
    Test.finish()
}
