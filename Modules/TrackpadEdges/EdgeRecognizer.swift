// Turns the fingers on the trackpad into slides and taps in the areas, and keeps ordinary pointing,
// clicking and scrolling out of it:
//  - Only a finger that lands in an area counts, not one that moves into it, and not while
//    something is being dragged.
//  - It has to be the only finger on the trackpad.
//  - A slider starts after a few millimeters along the edge. Moving inwards first is pointing.
//  - A touch right after a key press is a palm.
// One of these per trackpad. It has no clock and does nothing by itself, so it can be tested.

import Foundation

struct Contact: Equatable {
    var id: Int32
    /// In millimeters from the top left.
    var at: CGPoint
    /// The oval that touches the trackpad, as macOS gives it. Zero when it doesn't say.
    var long = 0.0
    var short = 0.0
    var angle = 0.0
}

struct EdgeRecognizer {
    enum Output: Equatable {
        case slideBegan(SlideAction)
        /// Millimeters since the last one. More than 0 is the direction in which the action goes up.
        case slid(Double)
        /// The finger went out of the area, or came back. Only for popups, where that means cancel.
        case strayed(Bool)
        case slideEnded
        /// The finger left the area, and that's set to stop the slide.
        case slideStopped
        case fired(TapAction)
    }

    static let slideStart = 3.0
    static let slideStartTime = 1.0
    /// How long to hold still for a menu to open.
    static let holdTime = 0.35
    /// How far out of the area the finger can be before it counts as out, in millimeters.
    static let strayMargin = 4.0
    /// The trackpad can lose a moving finger for a moment. When one is back this soon, it didn't land.
    static let blink = 0.08
    /// How far a finger that was lost can have gone meanwhile, in millimeters.
    static let blinkDistance = 20.0
    static let tapMovement = 2.5
    static let pressMovement = 6.0
    /// A tap that takes longer than this is a long one.
    static let shortTap = 0.35
    static let longTap = 1.5
    /// How long to wait for the next tap of a pattern.
    static let pause = 0.35
    /// How long after a tap macOS may still click for it.
    static let tapClickTime = 0.4

    private struct Touch {
        var id: Int32
        var start: CGPoint
        var began: TimeInterval
        var last: CGPoint
        var moved = 0.0
        var place: Place
        var area: EdgeArea
        /// When the trackpad was pressed down, while it is.
        var pressed: TimeInterval?
        /// It has been pressed, so lifting the finger isn't a tap as well.
        var wasPressed = false
    }

    private struct Slide {
        var id: Int32
        var last: CGPoint
        var edge: Edge
        var sign: Double
        var hasPopup: Bool
        var hasStrayed = false
    }

    private enum Phase {
        case idle
        /// A finger is in an area, and it isn't clear yet what it's doing.
        case watching(Touch)
        case sliding(Slide)
        /// The trackpad lost the finger of a slide, which goes on if it's back soon.
        case lost(Slide, since: TimeInterval)
        /// The slide stopped because the finger left the area, but it's still on the trackpad.
        case stopped
        /// Whatever this is, it's not for us until all fingers are off.
        case ignoring
    }

    /// The taps so far of what may become a longer pattern.
    private struct Sequence {
        var place: Place
        var taps: [TapAction]
        var pattern: String
        var deadline: TimeInterval
    }

    private var phase = Phase.idle
    /// The fingers of the last time.
    private var before: Set<Int32> = []
    private var sequence: Sequence?
    /// Where the last slide began.
    private(set) var slidePlace: Place?
    private var tapped = -TimeInterval.infinity
    /// When the fingers of a touch that wasn't a tap were last off.
    private var emptied = -TimeInterval.infinity

    /// When `tick` has to be called, if nothing else happens before then.
    var deadline: TimeInterval? { [sequence?.deadline, menuTime, lostTime].compactMap { $0 }.min() }
    var isSliding: Bool {
        switch phase {
        case .sliding, .lost: return true
        default: return false
        }
    }
    private var lostTime: TimeInterval? { if case .lost(_, let since) = phase { return since + Self.blink } else { return nil } }

    /// Whether the pointer should stay where it is: during a slide, and also while it isn't clear yet
    /// whether this is one, so the pointer doesn't make a small jump first. After a slide that stopped
    /// it waits for the finger to lift.
    func holdsPointer(_ time: TimeInterval) -> Bool {
        switch phase {
        case .sliding, .lost, .stopped: return true
        case .watching(let touch): return touch.area.slide.kind != .none && time - touch.began <= Self.slideStartTime
        case .idle, .ignoring: return false
        }
    }

    /// The fingers on the trackpad now. `busy`: a key was pressed a moment ago, or the mouse button is
    /// down because something is being dragged. A finger that lands then is left alone.
    mutating func update(_ contacts: [Contact], pad: CGSize, settings: EdgeSettings, time: TimeInterval, busy: Bool) -> [Output] {
        defer { before = Set(contacts.map(\.id)) }
        return endLost(time) + step(contacts, pad, settings, time, busy) + tick(time)
    }

    private mutating func step(_ contacts: [Contact], _ pad: CGSize, _ settings: EdgeSettings, _ time: TimeInterval, _ busy: Bool) -> [Output] {
        switch phase {
        case .idle:
            guard let first = contacts.first else { return [] }
            guard contacts.count == 1, !busy, time - emptied >= Self.blink, let place = settings.place(at: first.at, pad) else {
                phase = .ignoring
                return []
            }
            phase = .watching(Touch(id: first.id, start: first.at, began: time, last: first.at, place: place, area: settings[place]))
            if let sequence, sequence.place != place { return finishSequence() }
            return []

        case .watching(var touch):
            guard let finger = contacts.first else {
                phase = .idle
                if let pressed = touch.pressed { return released(touch, after: time - pressed, time) }
                return lifted(touch, time)
            }
            guard contacts.count == 1, finger.id == touch.id else {
                phase = .ignoring
                return []
            }
            let dx = finger.at.x - touch.start.x, dy = finger.at.y - touch.start.y
            touch.moved = max(touch.moved, hypot(dx, dy))
            touch.last = finger.at
            phase = .watching(touch)
            guard touch.area.slide.kind != .none, touch.pressed == nil, case .edge(let edge, _) = touch.place else {
                if touch.moved > Self.pressMovement { phase = .ignoring }
                return []
            }
            let along = edge.isHorizontal ? dx : dy, across = edge.isHorizontal ? dy : dx
            if abs(across) > Self.slideStart, abs(across) >= abs(along) {
                phase = .ignoring
            } else if abs(along) >= Self.slideStart, abs(along) > 1.5 * abs(across) {
                guard time - touch.began <= Self.slideStartTime else {
                    phase = .ignoring
                    return []
                }
                return begin(touch, edge)
            }
            return []

        case .sliding(var slide):
            guard let finger = contacts.first(where: { $0.id == slide.id }) else {
                if contacts.isEmpty {
                    phase = .lost(slide, since: time)
                    return []
                }
                return find(slide, contacts, time)
            }
            let distance = slide.edge.isHorizontal ? finger.at.x - slide.last.x : finger.at.y - slide.last.y
            slide.last = finger.at
            var outputs: [Output] = distance == 0 ? [] : [.slid(distance * slide.sign)]
            let hasStrayed = settings.position(finger.at, on: slide.edge, pad).distance > settings[slide.edge].depth + Self.strayMargin
            if slide.hasPopup {
                if hasStrayed != slide.hasStrayed { outputs.append(.strayed(hasStrayed)) }
                slide.hasStrayed = hasStrayed
            } else if hasStrayed, settings.stopsOutside {
                phase = .stopped
                return [.slideStopped]
            }
            phase = .sliding(slide)
            return outputs

        case .lost(let slide, _): return contacts.isEmpty ? [] : find(slide, contacts, time)

        case .ignoring, .stopped:
            if contacts.isEmpty {
                phase = .idle
                emptied = time
            }
            return []
        }
    }

    /// The finger of a slide can come back with another number. One that was there already is another finger.
    private mutating func find(_ slide: Slide, _ contacts: [Contact], _ time: TimeInterval) -> [Output] {
        func distance(_ contact: Contact) -> Double { hypot(contact.at.x - slide.last.x, contact.at.y - slide.last.y) }
        guard let nearest = contacts.filter({ !before.contains($0.id) }).min(by: { distance($0) < distance($1) }), distance(nearest) < Self.blinkDistance else {
            phase = .ignoring
            emptied = time
            return [.slideEnded]
        }
        var slide = slide
        slide.id = nearest.id
        slide.last = nearest.at
        phase = .sliding(slide)
        return []
    }

    /// The finger of a slide didn't come back, so it was lifted.
    private mutating func endLost(_ time: TimeInterval) -> [Output] {
        guard case .lost(_, let since) = phase, time >= since + Self.blink else { return [] }
        phase = .idle
        emptied = since
        return [.slideEnded]
    }

    private mutating func begin(_ touch: Touch, _ edge: Edge) -> [Output] {
        slidePlace = touch.place
        // Right and up are up, unless it's reversed. The vertical axis runs down.
        let goesUp = !touch.area.slide.kind.goesDown
        let sign = (edge.isHorizontal || !goesUp ? 1.0 : -1.0) * (touch.area.slide.reversed ? -1 : 1)
        phase = .sliding(Slide(id: touch.id, last: touch.last, edge: edge, sign: sign, hasPopup: touch.area.slide.kind.opensPopup))
        return finishSequence() + [.slideBegan(touch.area.slide)]
    }

    /// When the menu of the area that's being held opens.
    private var menuTime: TimeInterval? {
        guard case .watching(let touch) = phase, touch.area.slide.kind.opensPopup, case .edge = touch.place,
              touch.pressed != nil || !touch.wasPressed && touch.moved <= Self.tapMovement else { return nil }
        return (touch.pressed ?? touch.began) + Self.holdTime
    }

    // MARK: Presses

    /// The mouse button went down. `swallow`: the click was meant for an area, so no app should get it.
    mutating func mouseDown(time: TimeInterval) -> (swallow: Bool, outputs: [Output]) {
        // With "Tap to click" on, macOS clicks for a tap that was just used.
        let isForTap = time - tapped <= Self.tapClickTime
        tapped = -.infinity
        switch phase {
        case .idle: return (isForTap, [])
        case .ignoring, .stopped: return (false, [])
        case .sliding, .lost: return (true, [])
        case .watching(var touch):
            if isForTap { return (true, []) }
            let hasMenu = touch.area.slide.kind.opensPopup
            guard hasMenu || !touch.area.activeTaps.isEmpty else {
                phase = .ignoring
                return (false, [])
            }
            touch.wasPressed = true
            // Don't wait for the release if only a short press fits. Holding it could still open a menu.
            let so = sequence?.pattern ?? ""
            let fitting = touch.area.activeTaps.filter { $0.pattern.hasPrefix(so) }
            if !hasMenu, let only = fitting.first(where: { $0.pattern == so + "." }),
               fitting.allSatisfy({ $0.pattern == so || $0.pattern == so + "." }) {
                sequence = nil
                phase = .watching(touch)
                return (true, [.fired(only)])
            }
            touch.pressed = time
            phase = .watching(touch)
            return (true, [])
        }
    }

    mutating func mouseUp(time: TimeInterval) -> [Output] {
        guard case .watching(var touch) = phase, let pressed = touch.pressed else { return [] }
        touch.pressed = nil
        phase = .watching(touch)
        return released(touch, after: time - pressed, time)
    }

    // MARK: Taps

    private mutating func lifted(_ touch: Touch, _ time: TimeInterval) -> [Output] {
        guard !touch.wasPressed, touch.area.trigger == .tapOrPress, !touch.area.activeTaps.isEmpty,
              touch.moved <= Self.tapMovement else { return [] }
        let length = time - touch.began
        let knowsLong = touch.area.activeTaps.contains { $0.pattern.contains("-") }
        guard length <= (knowsLong ? Self.longTap : Self.shortTap) else { return [] }
        tapped = time
        return add(length <= Self.shortTap ? "." : "-", touch, time)
    }

    private mutating func released(_ touch: Touch, after length: TimeInterval, _ time: TimeInterval) -> [Output] {
        let knowsLong = touch.area.activeTaps.contains { $0.pattern.contains("-") }
        return add(length <= Self.shortTap || !knowsLong ? "." : "-", touch, time)
    }

    /// Fires a pattern once no longer one can follow, and otherwise waits for the next tap.
    private mutating func add(_ beat: String, _ touch: Touch, _ time: TimeInterval) -> [Output] {
        let pattern = (sequence?.pattern ?? "") + beat
        sequence = nil
        let fitting = touch.area.activeTaps.filter { $0.pattern.hasPrefix(pattern) }
        guard let first = fitting.first else { return [] }
        if fitting.allSatisfy({ $0.pattern == pattern }) { return [.fired(first)] }
        sequence = Sequence(place: touch.place, taps: fitting, pattern: pattern, deadline: time + Self.pause)
        return []
    }

    /// Opens a menu after holding, and ends a pattern when the next tap doesn't come.
    mutating func tick(_ time: TimeInterval) -> [Output] {
        let ended = endLost(time)
        if !ended.isEmpty { return ended }
        if let menuTime, time >= menuTime, case .watching(let touch) = phase, case .edge(let edge, _) = touch.place { return begin(touch, edge) }
        guard let sequence, time >= sequence.deadline else { return [] }
        if case .watching(let touch) = phase {
            // The next tap has started, so its end decides.
            if touch.pressed != nil { return [] }
            if touch.area.trigger == .tapOrPress, !touch.wasPressed, time - touch.began <= Self.longTap { return [] }
        }
        return finishSequence()
    }

    private mutating func finishSequence() -> [Output] {
        guard let ended = sequence else { return [] }
        sequence = nil
        return ended.taps.first { $0.pattern == ended.pattern }.map { [.fired($0)] } ?? []
    }

    /// Forgets the touch that's going on.
    mutating func cancel() -> [Output] {
        defer { phase = .ignoring }
        sequence = nil
        return isSliding ? [.slideEnded] : []
    }
}
