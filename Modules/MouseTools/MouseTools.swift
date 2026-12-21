// Mouse Tools: a scroll direction for the mouse wheel that's separate from the trackpad's, even
// scroll steps, and side buttons that go back and forward.
//
// macOS has one "natural scrolling" switch for both the mouse and the trackpad. A wheel that
// clicks from notch to notch sends other scroll events than a trackpad or Magic Mouse, so those
// can be told apart and changed on their way to the app.

import AppKit
import os

enum SideButtonAction: String, CaseIterable, Identifiable {
    case back, forward, missionControl, nothing

    var id: String { rawValue }

    var label: String {
        switch self {
        case .back: return "Back"
        case .forward: return "Forward"
        case .missionControl: return "Mission Control"
        case .nothing: return "Leave to the app"
        }
    }

    @MainActor func perform() {
        switch self {
        // The keys where [ and ] are on a US keyboard, for layouts that have no key of their own for them.
        case .back: Keys.press(Keys.code(for: "[") ?? 33, .maskCommand)
        case .forward: Keys.press(Keys.code(for: "]") ?? 30, .maskCommand)
        case .missionControl:
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                               configuration: NSWorkspace.OpenConfiguration())
        case .nothing: break
        }
    }
}

struct MouseSettings: Equatable {
    var reverseWheel = false
    var evenSteps = false
    var linesPerNotch = 3
    var button4 = SideButtonAction.back
    var button5 = SideButtonAction.forward

    private static let store = UserDefaults(suiteName: "com.tcord360.macmods.mouse") ?? .standard

    static func load() -> MouseSettings {
        var s = MouseSettings()
        s.reverseWheel = store.object(forKey: "reverseWheel") as? Bool ?? s.reverseWheel
        s.evenSteps = store.object(forKey: "evenSteps") as? Bool ?? s.evenSteps
        s.linesPerNotch = store.object(forKey: "linesPerNotch") as? Int ?? s.linesPerNotch
        s.button4 = store.string(forKey: "button4").flatMap(SideButtonAction.init) ?? s.button4
        s.button5 = store.string(forKey: "button5").flatMap(SideButtonAction.init) ?? s.button5
        return s
    }

    func save() {
        let store = Self.store
        store.set(reverseWheel, forKey: "reverseWheel")
        store.set(evenSteps, forKey: "evenSteps")
        store.set(linesPerNotch, forKey: "linesPerNotch")
        store.set(button4.rawValue, forKey: "button4")
        store.set(button5.rawValue, forKey: "button5")
    }

    /// What the extra buttons do. macOS counts from 0: left, right, middle, then the side buttons.
    func action(forButton number: Int64) -> SideButtonAction {
        switch number {
        case 3: return button4
        case 4: return button5
        default: return .nothing
        }
    }
}

@MainActor
final class MouseTools: ObservableObject {
    @Published var settings: MouseSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            let new = settings
            live.withLock { $0 = new }
        }
    }

    /// The same settings, for the event tap's thread.
    private let live: OSAllocatedUnfairLock<MouseSettings>
    private let tap: EventTap

    init() {
        let loaded = MouseSettings.load()
        let live = OSAllocatedUnfairLock(initialState: loaded)
        settings = loaded
        self.live = live
        tap = EventTap([.scrollWheel, .otherMouseDown, .otherMouseUp], ownThread: true) { type, event in
            Self.handle(type, event, live.withLock { $0 })
        }
    }

    func start() { tap.start() }
    func stop() { tap.stop() }

    var statusText: String { EventTap.isAllowed ? "Active" : "Needs Accessibility" }

    /// Runs on the event tap's thread.
    nonisolated private static func handle(_ type: CGEventType, _ event: CGEvent, _ settings: MouseSettings) -> CGEvent? {
        if type == .scrollWheel {
            if event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 { adjustWheel(event, settings) }
            return event
        }
        let action = settings.action(forButton: event.getIntegerValueField(.mouseEventButtonNumber))
        guard action != .nothing else { return event }
        if type == .otherMouseDown { DispatchQueue.main.async { action.perform() } }
        return nil
    }

    nonisolated private static func adjustWheel(_ event: CGEvent, _ settings: MouseSettings) {
        guard settings.reverseWheel || settings.evenSteps else { return }
        let axes: [(CGEventField, CGEventField, CGEventField)] = [
            (.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1),
            (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2),
        ]
        for (lineField, fixedField, pointField) in axes {
            var lines = Double(event.getIntegerValueField(lineField))
            var fixed = event.getDoubleValueField(fixedField)
            var points = Double(event.getIntegerValueField(pointField))
            guard lines != 0 || fixed != 0 || points != 0 else { continue }
            if settings.evenSteps {
                let direction: Double = (lines != 0 ? lines : fixed != 0 ? fixed : points) > 0 ? 1 : -1
                lines = direction * Double(settings.linesPerNotch)
                fixed = lines
                points = lines * 10
            }
            if settings.reverseWheel { (lines, fixed, points) = (-lines, -fixed, -points) }
            // Setting the lines changes the other two, so they come after it.
            event.setIntegerValueField(lineField, value: Int64(lines))
            event.setDoubleValueField(fixedField, value: fixed)
            event.setIntegerValueField(pointField, value: Int64(points))
        }
    }
}
