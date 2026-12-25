// Trackpad Edges: connects the trackpad, the areas and their actions. Touches come in on the
// framework's thread and clicks on the event tap's; both go through the recognizer under one lock,
// and what comes out of it happens on the main thread.

import AppKit
import os

/// Where the fingers are, for the picture in Settings. Only kept up to date while that's open.
@MainActor
final class LiveTouches: ObservableObject {
    @Published var contacts: [Contact] = []
    /// When each finger was last on it.
    private var seen: [Int32: TimeInterval] = [:]
    /// The trackpad loses a finger for a frame or two now and then, mostly with several on it. A
    /// finger stays in the picture this long, so it doesn't flicker.
    private static let linger = 0.1

    func update(_ now: [Contact], _ time: TimeInterval) {
        for contact in now { seen[contact.id] = time }
        // One that's back under a new number replaces the old one.
        let lost = contacts.filter { old in
            !now.contains { $0.id == old.id || hypot($0.at.x - old.at.x, $0.at.y - old.at.y) < 8 } && time - (seen[old.id] ?? 0) < Self.linger
        }
        let all = (now + lost).sorted { $0.id < $1.id }
        if all != contacts { contacts = all }
        seen = seen.filter { id, _ in all.contains { $0.id == id } }
        // The last fingers send nothing more after they're off.
        if now.isEmpty, !lost.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.linger) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.seen.values.contains(where: { $0 > time }) else { return }
                    self.contacts = []
                    self.seen = [:]
                }
            }
        }
    }
}

/// The line that a finger is drawing now, for the window for drawing a shape of your own.
@MainActor
final class LiveDrawing: ObservableObject {
    /// In millimeters from the top left of the trackpad.
    @Published fileprivate(set) var points: [CGPoint] = []
    fileprivate(set) var pad = CGSize(width: 1, height: 1)
}

@MainActor
final class TrackpadEdges: ObservableObject {
    @Published var settings: EdgeSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            let new = settings
            live.withLock { $0.settings = new }
            if settings.showsFinger != oldValue.showsFinger { updateShowsTouches() }
            keepClips()
        }
    }
    @Published private(set) var pads: [Trackpads.Pad] = []

    let touches = LiveTouches()
    /// The last drawing, while the window for drawing a shape of your own is open.
    @Published private(set) var drawn: [CGPoint] = []
    let sketch = LiveDrawing()
    var recordsShape = false {
        didSet {
            guard recordsShape != oldValue else { return }
            drawn = []
            sketch.points = []
            let records = recordsShape
            live.withLock { live in
                live.recordsShape = records
                for pad in live.drawings.keys { live.drawings[pad]?.cancel() }
            }
            holdPointer()
        }
    }
    /// Whether the Settings page is open. `touches` is kept up to date then, if your finger should be shown.
    var isEditing = false { didSet { updateShowsTouches() } }

    private func updateShowsTouches() {
        let shows = isEditing && settings.showsFinger
        live.withLock { $0.showsTouches = shows }
        if !shows { touches.contacts = [] }
    }

    private struct Live {
        var settings: EdgeSettings
        var recognizers: [UInt64: EdgeRecognizer] = [:]
        var drawings: [UInt64: Drawing] = [:]
        var showsTouches = false
        var recordsShape = false
        /// Without a shape that does something, the key has nothing to do with drawing.
        var draws: Bool { recordsShape || settings.shapes.shapes.contains { $0.action.kind != .none } }
        /// The pointer's place when the touch began, where it's kept while sliding.
        var pointer = CGPoint.zero
        var wasTouched = false
        var isHolding = false
        var lastFrame: TimeInterval = 0
        var swallowsRelease = false
    }

    private let live: OSAllocatedUnfairLock<Live>
    private let trackpads = Trackpads()
    private lazy var actions = ActionRunner(logins)
    private var tap: EventTap?
    private var watchdog: Timer?
    private var isOn = false

    /// The size to draw: that of the built-in trackpad if there is one.
    var padSize: CGSize { (pads.first(where: \.builtIn) ?? pads.first)?.size ?? CGSize(width: 119, height: 80) }

    let logins: LoginStore

    init(logins: LoginStore? = nil) {
        self.logins = logins ?? .shared
        let loaded = EdgeSettings.load()
        settings = loaded
        live = OSAllocatedUnfairLock(initialState: Live(settings: loaded))
        trackpads.onChange = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pads = self.trackpads.pads
                self.actions.haptics = Haptics(self.pads)
            }
        }
    }

    func start() {
        guard !isOn else { return }
        isOn = true
        keepClips()
        trackpads.start { [weak self] pad, contacts in
            self?.touched(contacts, on: pad.id, size: pad.size, time: ProcessInfo.processInfo.systemUptime)
        }
        let tap = EventTap([.leftMouseDown, .leftMouseUp, .leftMouseDragged, .mouseMoved], ownThread: true) { [weak self] type, event in
            guard let self else { return event }
            return self.clicked(type) ? nil : event
        }
        tap.start()
        self.tap = tap
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        trackpads.stop()
        tap?.stop()
        tap = nil
        pads = []
        letGo()
        keepClips()
        NowPlaying.shared.stop()
    }

    var statusText: String {
        if !EventTap.isAllowed { return "Needs Accessibility" }
        return pads.isEmpty ? "No trackpad found" : "Active"
    }

    /// The clipboard is only looked at while an area needs it.
    private func keepClips() { actions.clips.isOn = isOn && settings.uses(.clipboard) }

    func tryHaptics() { actions.haptics?.click(settings.haptics.strength) }
    func perform(_ action: TapAction) { actions.perform(action, settings) }

    // MARK: Touches and clicks

    /// Runs on any thread.
    nonisolated func touched(_ contacts: [Contact], on pad: UInt64, size: CGSize, time: TimeInterval) {
        let isDragging = CGEventSource.buttonState(.combinedSessionState, button: .left)
        // A key that was really pressed; the keys this tool presses don't count.
        let isTyping = !contacts.isEmpty && CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) < 0.3
        let pointer = CGEvent(source: nil)?.location ?? .zero
        let flags = CGEventSource.flagsState(.combinedSessionState)
        noteLanding(contacts, size)
        let (outputs, shows, deadline, step, start, line) = live.withLock { live -> ([EdgeRecognizer.Output], Bool, TimeInterval?, Drawing.Step, CGPoint, [CGPoint]?) in
            live.lastFrame = time
            if !live.wasTouched, !live.isHolding { live.pointer = pointer }
            live.wasTouched = !contacts.isEmpty
            var recognizer = live.recognizers[pad] ?? EdgeRecognizer()
            var drawing = live.drawings[pad] ?? Drawing()
            // Another key, like Esc, stops the drawing and gives the pointer back.
            if isTyping { drawing.cancel() }
            let step = drawing.update(contacts, isHeld: !isDragging && !isTyping && live.draws && live.settings.shapes.key.isHeld(in: flags), time: time)
            live.drawings[pad] = drawing
            // A finger that's drawing can cross the edges.
            if step == .going { _ = recognizer.cancel() }
            let outputs = recognizer.update(contacts, pad: size, settings: live.settings, time: time, busy: isTyping || isDragging)
            live.recognizers[pad] = recognizer
            let line = live.recordsShape ? (step == .going ? drawing.points : []) : nil
            return (outputs, live.showsTouches, recognizer.deadline, step, live.pointer, line)
        }
        if shows { DispatchQueue.main.async { MainActor.assumeIsolated { self.touches.update(contacts, time) } } }
        if let line { DispatchQueue.main.async { MainActor.assumeIsolated { self.sketched(line, size) } } }
        deliver(outputs)
        if case .finished(let points) = step {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.drew(points, from: start) } }
        }
        if let deadline { tick(at: deadline, pad) }
    }

    /// Writes down how a finger that lands near an edge touches it, to find out how well one that
    /// hangs over the edge can be told apart.
    nonisolated private func noteLanding(_ contacts: [Contact], _ size: CGSize) {
        let isNew = landed.withLock { landed in
            defer { landed = contacts.first?.id }
            return contacts.count == 1 && landed != contacts[0].id
        }
        guard isNew, let finger = contacts.first else { return }
        let nearest = min(finger.at.x, finger.at.y, size.width - finger.at.x, size.height - finger.at.y)
        guard nearest < 12 else { return }
        Self.log.notice("Landed at \(finger.at.x, format: .fixed(precision: 1), privacy: .public), \(finger.at.y, format: .fixed(precision: 1), privacy: .public) mm, oval \(finger.long, format: .fixed(precision: 1), privacy: .public) x \(finger.short, format: .fixed(precision: 1), privacy: .public) at \(finger.angle, format: .fixed(precision: 2), privacy: .public)")
    }

    nonisolated private static let log = Logger(subsystem: EdgeSettings.suite, category: "landings")
    private let landed = OSAllocatedUnfairLock<Int32?>(initialState: nil)

    private func sketched(_ points: [CGPoint], _ pad: CGSize) {
        guard recordsShape, points != sketch.points else { return }
        sketch.pad = pad
        sketch.points = points
    }

    private func drew(_ points: [CGPoint], from start: CGPoint) {
        guard isOn else { return }
        if recordsShape {
            drawn = points
            return
        }
        let shapes = settings.shapes.shapes.filter { $0.action.kind != .none }
        guard !shapes.isEmpty, let shape = ShapeMatcher.match(points, shapes) else { return }
        CGWarpMouseCursorPosition(start)
        actions.perform(shape.action, settings, for: shape.name)
    }

    /// Looks again when the pause after a tap is over.
    nonisolated private func tick(at deadline: TimeInterval, _ pad: UInt64) {
        let wait = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.005) {
            let outputs = self.live.withLock { $0.recognizers[pad]?.tick(ProcessInfo.processInfo.systemUptime) ?? [] }
            self.deliver(outputs)
        }
    }

    /// Runs on the event tap's thread. True when the event was for an area and shouldn't reach an app.
    nonisolated private func clicked(_ type: CGEventType) -> Bool {
        let time = ProcessInfo.processInfo.systemUptime
        let (swallow, outputs, waiting) = live.withLock { live -> (Bool, [EdgeRecognizer.Output], [UInt64: TimeInterval]) in
            switch type {
            case .leftMouseDown:
                var swallow = false
                var outputs: [EdgeRecognizer.Output] = []
                // Clicking or dragging with the key held isn't drawing.
                for pad in live.drawings.keys { live.drawings[pad]?.cancel() }
                for pad in live.recognizers.keys {
                    guard let result = live.recognizers[pad]?.mouseDown(time: time) else { continue }
                    swallow = swallow || result.swallow
                    outputs += result.outputs
                }
                live.swallowsRelease = swallow
                return (swallow, outputs, [:])
            case .leftMouseUp:
                var outputs: [EdgeRecognizer.Output] = []
                var waiting: [UInt64: TimeInterval] = [:]
                for pad in live.recognizers.keys {
                    outputs += live.recognizers[pad]?.mouseUp(time: time) ?? []
                    if let deadline = live.recognizers[pad]?.deadline { waiting[pad] = deadline }
                }
                defer { live.swallowsRelease = false }
                return (live.swallowsRelease, outputs, waiting)
            case .leftMouseDragged: return (live.swallowsRelease, [], [:])
            default:
                // The next touch puts the pointer back. Doing that here could keep macOS waiting for this.
                return (live.isHolding, [], [:])
            }
        }
        deliver(outputs)
        for (pad, deadline) in waiting { tick(at: deadline, pad) }
        return swallow
    }

    nonisolated private func deliver(_ outputs: [EdgeRecognizer.Output]) {
        holdPointer()
        guard !outputs.isEmpty else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                for output in outputs { self.handle(output) }
            }
        }
    }

    private func handle(_ output: EdgeRecognizer.Output) {
        switch output {
        case .slideBegan(let action):
            guard isOn else { return }
            let places = live.withLock { live in live.recognizers.values.compactMap(\.slidePlace) }
            actions.beginSlide(action, settings, at: places.first { settings[$0].slide == action })
        case .slid(let distance): actions.slide(distance)
        case .strayed(let out): actions.stray(out)
        case .slideEnded: actions.endSlide(finished: true, settings)
        case .slideStopped: actions.endSlide(finished: false, settings)
        case .fired(let action): if isOn { actions.perform(action, settings) }
        }
    }

    /// If the end of a touch never comes, for example because the Mac went to sleep, the pointer
    /// shouldn't stay stuck.
    private func watchTouch() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let (isHolding, last) = self.live.withLock { ($0.isHolding, $0.lastFrame) }
                if !isHolding {
                    timer.invalidate()
                } else if ProcessInfo.processInfo.systemUptime - last > 2 {
                    self.letGo()
                }
            }
        }
    }

    private func letGo() {
        let isOn = isOn
        live.withLock { live in
            for pad in live.recognizers.keys { _ = live.recognizers[pad]?.cancel() }
            for pad in live.drawings.keys { live.drawings[pad]?.cancel() }
            if !isOn { live.recognizers = [:] }
        }
        holdPointer()
        actions.endSlide(finished: false, settings)
    }

    /// Keeps the pointer where it was when the finger landed, for as long as a slide or a drawing goes on.
    nonisolated private func holdPointer() {
        // Under the lock, so that two threads can't undo each other's work.
        let began = live.withLock { live -> Bool in
            let time = ProcessInfo.processInfo.systemUptime
            let drawing = live.drawings.values.first(where: \.holdsPointer)
            let holds = drawing != nil || live.recognizers.values.contains { $0.holdsPointer(time) }
            if holds {
                if !live.isHolding { PointerHold.begin(at: live.pointer) }
                let isSliding = live.recognizers.values.contains(where: \.isSliding)
                PointerHold.keep(at: live.pointer, firmly: isSliding || drawing?.hasMoved == true)
            } else if live.isHolding {
                PointerHold.end()
            }
            defer { live.isHolding = holds }
            return holds && !live.isHolding
        }
        // A finger that rests instead of sliding gives the pointer back, also when nothing more comes in.
        guard began else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.watchTouch() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + EdgeRecognizer.slideStartTime + 0.05) { self.holdPointer() }
    }
}
