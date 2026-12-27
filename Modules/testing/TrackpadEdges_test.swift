import AppKit
import CryptoKit
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)
// Run again with this, it's another app in full screen.
if CommandLine.arguments.contains("full-screen") {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.collectionBehavior = [.fullScreenPrimary]
    app.finishLaunching()
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { window.toggleFullScreen(nil) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }
    app.run()
}

NSApplication.shared.setActivationPolicy(.accessory)

/// What reaches the apps, seen from behind the tool's own tap.
final class Seen {
    static var clicks = 0
    static var keys: [(code: Int64, flags: CGEventFlags)] = []
    /// Keeps them from the app in front, which could be a Finder window.
    static var swallowsKeys = false
}

/// Stands in for the Secure Enclave, which GitHub's Macs don't have.
final class SoftKeys: LoginKeys {
    var asked = 0
    func create() throws -> (saved: Data, open: P256.KeyAgreement.PublicKey) {
        let key = P256.KeyAgreement.PrivateKey()
        return (key.rawRepresentation, key.publicKey)
    }
    func unlock(_ saved: Data, _ reason: String, reuse: TimeInterval, _ done: @escaping (Result<LoginKeys.Agree, Error>) -> Void) {
        asked += 1
        done(Result { try P256.KeyAgreement.PrivateKey(rawRepresentation: saved) }.map { key in { try key.sharedSecretFromKeyAgreement(with: $0) } })
    }
    func lock() {}
}

final class Answer { var text: String?? }

/// Another app with a window to log in: a name, a password and a text. It keeps writing down what's in them.
@MainActor func runForm(_ focus: String, _ file: URL) -> Never {
    NSApp.setActivationPolicy(.regular)
    let menu = NSMenu()
    menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = NSMenu()
    menu.items[0].submenu?.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    NSApp.mainMenu = menu
    let name = NSTextField(frame: CGRect(x: 20, y: 90, width: 260, height: 24))
    let secret = NSSecureTextField(frame: CGRect(x: 20, y: 50, width: 260, height: 24))
    let notes = NSTextView(frame: CGRect(x: 20, y: 5, width: 260, height: 40))
    let window = NSWindow(contentRect: CGRect(x: 200, y: 300, width: 300, height: 140), styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Log in"
    let views: [NSView] = focus == "alone" ? [name, notes] : [name, secret, notes]
    for view in views { window.contentView?.addSubview(view) }
    name.nextKeyView = focus == "alone" ? nil : secret
    if focus == "name" || focus == "alone" { name.stringValue = "old" }
    NSApp.finishLaunching()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(focus == "password" ? secret : focus == "notes" ? notes : name)
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
        MainActor.assumeIsolated {
            let typed = [name.currentEditor()?.string ?? name.stringValue, secret.stringValue, notes.string]
            try? JSONEncoder().encode(typed).write(to: file, options: .atomic)
        }
    }
    NSApp.run()
    exit(0)
}

if CommandLine.arguments.count > 3, CommandLine.arguments[1] == "--form" {
    MainActor.assumeIsolated { runForm(CommandLine.arguments[2], URL(fileURLWithPath: CommandLine.arguments[3])) }
}

let pad = CGSize(width: 119, height: 80)

/// Plays touches to a recognizer, with a clock of its own.
struct Player {
    var recognizer = EdgeRecognizer()
    var settings: EdgeSettings
    var time = 100.0
    var out: [EdgeRecognizer.Output] = []

    mutating func touch(_ points: [CGPoint], after: Double = 0.01, busy: Bool = false) {
        time += after
        out += recognizer.update(points.enumerated().map { Contact(id: Int32($0.offset), at: $0.element) }, pad: pad, settings: settings, time: time, busy: busy)
    }

    /// `pause`: how long the trackpad was empty before it.
    mutating func slide(_ from: CGPoint, _ to: CGPoint, steps: Int = 20, pause: Double = 0.2) {
        time += pause
        for step in 0...steps {
            let part = Double(step) / Double(steps)
            touch([CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)])
        }
        touch([])
        // The end of a slide waits a moment, in case the trackpad only lost the finger.
        if recognizer.isSliding { wait(0.1) }
    }

    mutating func tap(_ at: CGPoint, for length: Double = 0.1, pause: Double = 0.1) {
        touch([at], after: pause)
        touch([at], after: length / 2)
        touch([], after: length / 2)
    }

    mutating func press(_ at: CGPoint, for length: Double = 0.1) -> Bool {
        touch([at], after: 0.1)
        let down = recognizer.mouseDown(time: time)
        out += down.outputs
        time += length
        out += recognizer.mouseUp(time: time)
        touch([])
        return down.swallow
    }

    mutating func wait(_ seconds: Double) {
        time += seconds
        out += recognizer.tick(time)
    }

    /// What happened since the last time this was asked.
    mutating func take() -> [EdgeRecognizer.Output] {
        defer { out = [] }
        return out
    }
}

extension Array where Element == EdgeRecognizer.Output {
    var fired: [TapKind] { compactMap { if case .fired(let action) = $0 { return action.kind } else { return nil } } }
    var began: [SlideKind] { compactMap { if case .slideBegan(let action) = $0 { return action.kind } else { return nil } } }
    var distance: Double { reduce(0) { if case .slid(let by) = $1 { return $0 + by } else { return $0 } } }
}

MainActor.assumeIsolated {
    // MARK: The areas

    var settings = EdgeSettings()
    Test.check("the top edge is the keyboard's light", settings.place(at: CGPoint(x: 60, y: 3), pad) == .edge(.top, 0))
    Test.check("the middle is nothing", settings.place(at: CGPoint(x: 60, y: 40), pad) == nil)
    Test.check("just past the area is nothing", settings.place(at: CGPoint(x: 60, y: 8.5), pad) == nil)
    Test.check("an unused corner belongs to its edges", settings.place(at: CGPoint(x: 5, y: 1), pad) == .edge(.top, 0) && settings.place(at: CGPoint(x: 1, y: 5), pad) == .edge(.left, 0))
    settings[.corner(.topLeft)].taps[0].kind = .mute
    Test.check("a used corner doesn't", settings.place(at: CGPoint(x: 5, y: 1), pad) == .corner(.topLeft))

    settings.setDepth(12, for: .left)
    Test.check("one size for every edge", Edge.allCases.allSatisfy { settings[$0].depth == 12 })
    settings.sameDepth = false
    settings.setDepth(5, for: .left)
    Test.check("a size for one edge", settings[.left].depth == 5 && settings[.top].depth == 12)

    for edge in Edge.allCases {
        let shortest = EdgeSettings.minLength / settings.span(edge, pad).length
        // Drops new areas wherever there's still room.
        for _ in 0..<20 {
            for at in stride(from: 0.02, to: 1, by: 0.05) {
                guard let spot = settings[edge].insertion(at: at, max: edge.maxAreas, minLength: shortest) else { continue }
                settings[edge].insert(EdgeArea(), spot)
                Test.check("a new area lands where it was shown", settings[edge].range(spot.index).lowerBound == spot.range.lowerBound && abs(settings[edge].range(spot.index).upperBound - spot.range.upperBound) < 1e-9)
            }
        }
        Test.check("\(edge.label) has at most \(edge.maxAreas) areas", settings[edge].areas.count <= edge.maxAreas && settings[edge].areas.count >= 4 && settings[edge].isValid, "\(settings[edge].areas.count): \(settings[edge].cuts)")
        while settings[edge].areas.count > 1 { settings[edge].remove(settings[edge].areas.count / 2) }
        Test.check("and goes back to one", settings[edge].cuts.isEmpty && settings[edge].isValid)
    }

    settings = EdgeSettings()
    settings[.top].insert(EdgeArea(), settings[.top].insertion(at: 0.1, max: 8, minLength: 0.05)!)
    var cut = settings.cut(0, of: .top, draggedTo: 0.505, pad, freely: false)
    Test.check("a boundary snaps to the middle", cut.at == 0.5 && cut.snapped, "\(cut)")
    cut = settings.cut(0, of: .top, draggedTo: 0.505, pad, freely: true)
    Test.check("and not with ⌘", cut.at == 0.505 && !cut.snapped)
    cut = settings.cut(0, of: .top, draggedTo: -1, pad, freely: true)
    Test.check("an area can't get too short", abs(cut.at * settings.span(.top, pad).length - EdgeSettings.minLength) < 0.001, "\(cut)")
    cut = settings.cut(0, of: .top, draggedTo: 0.225, pad, freely: false)
    Test.check("or goes to the grid", cut.snapped && abs((cut.at * settings.span(.top, pad).length).truncatingRemainder(dividingBy: 5)) < 0.001, "\(cut)")
    settings.setLength(25, of: 0, on: .top, pad)
    Test.check("an area can be 2.5 cm", abs(settings.rect(.edge(.top, 0), pad).width - 25) < 0.001)
    var grown = settings[.left]
    grown.grow(atStart: true, to: 0.2)
    grown.grow(atStart: false, to: 0.7)
    Test.check("new areas can be pulled from both ends", grown.isValid && grown.cuts == [0.2, 0.7] && grown.areas[1].slide.kind == .volume)
    grown.divide(1)
    Test.check("an area can be divided", grown.isValid && abs(grown.cuts[1] - 0.45) < 1e-9 && grown.areas[1].slide.kind == .volume && grown.areas[2].isOff)
    settings.useMediaControls(on: .top, skipping: false, pad)
    Test.check("the media controls have 2.5 cm at both ends", [0, 2].allSatisfy { abs(settings.rect(.edge(.top, $0), pad).width - 25) < 0.001 })

    var feel = SlideAction(kind: .volume)
    Test.check("a level snaps to the steps", feel.snapped(0.53) == 0.5 && feel.snapped(0.99) == 1 && feel.snapped(0.02) == 0)
    feel.snapsToSteps = false
    Test.check("unless that's off", feel.snapped(0.53) == 0.53)

    let saved = try! JSONDecoder().decode(EdgeSettings.self, from: JSONEncoder().encode(settings))
    Test.check("the layout can be saved", saved == settings)

    // MARK: Fingers

    var player = Player(settings: EdgeSettings())
    player.slide(CGPoint(x: 40, y: 3), CGPoint(x: 80, y: 4))
    var out = player.take()
    Test.check("a slide to the right along the top goes up", out.began == [.keyboardLight] && out.distance > 30 && out.last == .slideEnded, "\(out.distance)")
    player.slide(CGPoint(x: 3, y: 30), CGPoint(x: 3, y: 60))
    out = player.take()
    Test.check("a slide down the left side goes down", out.began == [.volume] && out.distance < -20, "\(out.distance)")
    player.settings[.edge(.left, 0)].slide.reversed = true
    player.slide(CGPoint(x: 3, y: 30), CGPoint(x: 3, y: 60))
    Test.check("unless it's the other way around", player.take().distance > 20)

    player.slide(CGPoint(x: 60, y: 40), CGPoint(x: 60, y: 1))
    player.slide(CGPoint(x: 60, y: 2), CGPoint(x: 62, y: 50))
    player.slide(CGPoint(x: 60, y: 2), CGPoint(x: 75, y: 40))
    Test.check("pointing to and from an edge does nothing", player.take().isEmpty)
    player.slide(CGPoint(x: 60, y: 40), CGPoint(x: 60, y: 6))
    player.slide(CGPoint(x: 60, y: 5), CGPoint(x: 90, y: 5), pause: 0)
    Test.check("a finger that moves in and is lost for a moment hasn't landed", player.take().isEmpty)
    player.wait(0.2)
    for step in 0...20 { player.touch([CGPoint(x: 40 + Double(step), y: 3), CGPoint(x: 60 + Double(step), y: 10)]) }
    player.touch([])
    player.wait(0.2)
    player.touch([CGPoint(x: 40, y: 77)])
    for step in 0...20 { player.touch([CGPoint(x: 40 + Double(step) / 2, y: 77), CGPoint(x: 60, y: 30 + Double(step))]) }
    player.touch([])
    Test.check("two fingers and a resting thumb do nothing", player.take().isEmpty)
    player.touch([CGPoint(x: 40, y: 3)], busy: true)
    player.slide(CGPoint(x: 40, y: 3), CGPoint(x: 80, y: 3))
    Test.check("a palm while typing, or landing while dragging, does nothing", player.take().isEmpty)
    player.wait(0.2)
    player.touch([CGPoint(x: 40, y: 3)])
    Test.check("the pointer waits while it can still be a slide", player.recognizer.holdsPointer(player.time) && !player.recognizer.holdsPointer(player.time + 1.1))
    Test.check("a click in a slider still clicks", !player.recognizer.mouseDown(time: player.time).swallow)
    player.touch([])

    let corner = CGPoint(x: 4, y: 4)
    player.settings[.corner(.topLeft)] = EdgeArea(trigger: .press, taps: [TapAction(kind: .mute)])
    player.tap(corner)
    Test.check("press only: a tap does nothing, and still clicks", player.take().isEmpty && !player.recognizer.mouseDown(time: player.time).swallow)
    var swallowed = player.press(corner)
    out = player.take()
    Test.check("a press works and doesn't click", swallowed && out.fired == [.mute], "\(out)")

    player.settings[.corner(.topLeft)].trigger = .tapOrPress
    player.wait(1)
    player.tap(corner)
    Test.check("a tap works right away", player.take().fired == [.mute])
    Test.check("and the click macOS makes of it is kept away", player.recognizer.mouseDown(time: player.time + 0.05).swallow)
    player.wait(1)
    player.tap(corner, for: 0.8)
    Test.check("resting a finger isn't a tap", player.take().isEmpty)

    player.settings[.corner(.topLeft)].taps = [TapAction(pattern: ".", kind: .mute), TapAction(pattern: "..", kind: .app),
                                               TapAction(pattern: "...", kind: .website), TapAction(pattern: ".-.", kind: .script)]
    player.wait(1)
    player.tap(corner)
    Test.check("with a double tap, a single one waits", player.take().isEmpty)
    player.wait(0.4)
    Test.check("and then works", player.take().fired == [.mute])
    player.tap(corner); player.tap(corner)
    player.wait(0.4)
    Test.check("double tap", player.take().fired == [.app])
    player.tap(corner); player.tap(corner); player.tap(corner)
    Test.check("triple tap, right away", player.take().fired == [.website])
    player.tap(corner); player.tap(corner, for: 0.6); player.tap(corner)
    Test.check("a pattern of short and long", player.take().fired == [.script])
    player.tap(corner); player.tap(corner, for: 0.6)
    player.wait(0.4)
    Test.check("half a pattern does nothing", player.take().isEmpty)
    _ = player.press(corner); _ = player.press(corner)
    player.wait(0.4)
    Test.check("a double press is a double tap", player.take().fired == [.app])
    player.tap(corner)
    player.slide(CGPoint(x: 60, y: 40), CGPoint(x: 90, y: 40))
    player.wait(0.4)
    Test.check("a tap and then pointing is one tap", player.take().fired == [.mute])

    player.settings.useMediaControls(on: .top, skipping: true, pad)
    player.tap(CGPoint(x: 60, y: 3))
    Test.check("tap the play bar to pause", player.take().fired == [.playPause])
    player.wait(1)
    player.slide(CGPoint(x: 50, y: 3), CGPoint(x: 70, y: 3))
    out = player.take()
    Test.check("slide on it to go through the song", out.began == [.playBar] && out.fired.isEmpty)
    player.tap(CGPoint(x: 20, y: 3)); player.tap(CGPoint(x: 100, y: 3))
    Test.check("skip at the ends", player.take().fired == [.skipBack, .skipAhead])

    player.settings[.edge(.left, 0)].slide = SlideAction(kind: .logins)
    player.wait(1)
    player.slide(CGPoint(x: 3, y: 30), CGPoint(x: 3, y: 50))
    out = player.take()
    Test.check("the logins go down when you slide down", out.began == [.logins] && out.distance > 10, "\(out.distance)")
    player.settings[.edge(.left, 0)].slide = SlideAction(kind: .volume)
    player.settings.stopsOutside = true
    player.wait(1)
    player.touch([CGPoint(x: 3, y: 30)])
    player.touch([CGPoint(x: 3, y: 40)])
    player.touch([CGPoint(x: 30, y: 45)])
    let stays = player.recognizer.holdsPointer(player.time)
    player.touch([CGPoint(x: 3, y: 60)])
    let stillStays = player.recognizer.holdsPointer(player.time)
    player.touch([])
    Test.check("the pointer waits for the finger to lift after that", stays && stillStays && !player.recognizer.holdsPointer(player.time))
    out = player.take()
    Test.check("leaving the area can stop a slide", out.began == [.volume] && out.last == .slideStopped, "\(out.count)")
    player.settings.stopsOutside = false

    // The trackpad loses the finger for a moment, or gives it another number.
    player.wait(1)
    player.touch([CGPoint(x: 3, y: 30)])
    player.touch([CGPoint(x: 3, y: 36)])
    player.touch([])
    let isHeld = player.recognizer.holdsPointer(player.time)
    player.touch([CGPoint(x: 3, y: 38)], after: 0.03)
    player.touch([CGPoint(x: 3, y: 40)])
    player.time += 0.01
    let now = player.time, renumbered = [Contact(id: 9, at: CGPoint(x: 3, y: 41))], layout = player.settings
    out = player.take()
    out += player.recognizer.update(renumbered, pad: pad, settings: layout, time: now, busy: false)
    Test.check("a slide goes on when its finger was lost for a moment", isHeld && out.began == [.volume] && !out.contains(.slideEnded) && player.recognizer.holdsPointer(player.time), "\(out)")
    player.touch([])
    player.wait(0.1)
    Test.check("and ends when it's gone", player.take() == [.slideEnded] && !player.recognizer.holdsPointer(player.time))

    player.wait(1)
    player.touch([CGPoint(x: 3, y: 30)])
    player.touch([CGPoint(x: 3, y: 36)])
    let resting = Contact(id: 5, at: CGPoint(x: 15, y: 36)), current = player.settings
    for contacts in [[Contact(id: 0, at: CGPoint(x: 3, y: 37)), resting], [resting]] {
        player.time += 0.01
        let time = player.time
        player.out += player.recognizer.update(contacts, pad: pad, settings: current, time: time, busy: false)
    }
    Test.check("another finger that rests doesn't take over the slide", player.take().last == .slideEnded)
    player.touch([])

    // A menu on the right edge.
    player.wait(1)
    player.settings[.edge(.right, 0)].slide = SlideAction(kind: .menu, options: SlideAction.firstOptions)
    let side = CGPoint(x: 117, y: 40)
    player.touch([side])
    player.wait(0.4)
    Test.check("holding still opens the menu", player.take().began == [.menu])
    player.touch([CGPoint(x: 116, y: 30)])
    Test.check("and then the finger chooses", player.take() == [.slid(10)])
    player.touch([CGPoint(x: 100, y: 30)])
    Test.check("moving out of the area cancels", player.take() == [.strayed(true)])
    player.touch([side])
    Test.check("coming back doesn't", player.take().contains(.strayed(false)))
    player.touch([])
    player.wait(0.1)
    Test.check("letting go ends it", player.take() == [.slideEnded])
    player.slide(side, CGPoint(x: 117, y: 20))
    Test.check("sliding opens it too", player.take().began == [.menu])
    player.touch([side], after: 0.1)
    swallowed = player.recognizer.mouseDown(time: player.time).swallow
    player.wait(0.4)
    Test.check("and pressing and holding", swallowed && player.take().began == [.menu])
    player.touch([])
    _ = player.take()
    player.settings[.edge(.right, 0)].taps[0].kind = .mute
    player.tap(side)
    Test.check("a tap in it can do something else", player.take().fired == [.mute])

    var menu = SlideAction(kind: .menu, options: SlideAction.firstOptions)
    menu.move(menu.options[0].id, to: 2)
    Test.check("an option can be moved", menu.options.map(\.kind) == [.missionControl, .lockScreen, .screenshot])
    menu.move(menu.options[2].id, to: 3)
    Test.check("and not past the end", menu.options.map(\.kind) == [.missionControl, .lockScreen, .screenshot])

    Test.check("a website is called by its name", ["https://www.example.com/", "example.com"].allSatisfy { TapAction(kind: .website, target: $0).title == "example.com" })

    // MARK: Shapes

    /// A preset as a hand would draw it: about 30 mm, a bit uneven, turned and squashed.
    func drawing(_ preset: ShapePreset, turned: Double = 0.12, reversed: Bool = false) -> [CGPoint] {
        let corners = preset.points
        var line: [CGPoint] = []
        for (from, to) in zip(corners, corners.dropFirst()) {
            for step in 0..<12 { line.append(CGPoint(x: from.x + (to.x - from.x) * Double(step) / 12, y: from.y + (to.y - from.y) * Double(step) / 12)) }
        }
        line.append(corners.last!)
        if reversed { line.reverse() }
        return line.enumerated().map { index, point in
            let x = point.x * 30 + sin(Double(index) * 0.9) * 0.8, y = point.y * 26 + cos(Double(index) * 0.7) * 0.8
            return CGPoint(x: 40 + x * cos(turned) - y * sin(turned), y: 20 + x * sin(turned) + y * cos(turned))
        }
    }
    let all = ShapePreset.allCases.map { DrawnShape(name: $0.label, preset: $0) }
    for preset in ShapePreset.allCases {
        let found = [false, true].map { ShapeMatcher.match(drawing(preset, reversed: $0), all)?.preset }
        Test.check("\(preset.label) is recognized, both ways around", found == [preset, preset], "\(found)")
    }
    var pen = Drawing()
    func draws(_ x: Double?, held: Bool = true, _ time: Double) -> Bool {
        _ = pen.update(x.map { [Contact(id: 1, at: CGPoint(x: $0, y: 30))] } ?? [], isHeld: held, time: time)
        return pen.holdsPointer
    }
    Test.check("the pointer is free without the key, also when it's pressed later", !draws(20, held: false, 0) && !draws(30, 0.1) && !draws(nil, 0.2))
    Test.check("it waits while drawing", draws(20, 1) && !pen.hasMoved && draws(40, 1.1) && pen.hasMoved)
    Test.check("and until the finger lifts when the key is let go first", draws(41, held: false, 1.2) && draws(42, held: false, 1.3) && !draws(nil, held: false, 1.4))
    Test.check("something small lets go with the key", draws(20, 2) && !draws(21, held: false, 2.1) && !draws(nil, 2.2))
    Test.check("a finger that keeps going is pointing", draws(20, 3) && !draws(40, 3.1 + Drawing.longest) && !draws(50, 3.2 + Drawing.longest))
    let circle = [DrawnShape(name: "Circle", preset: .circle)]
    Test.check("a square isn't a circle", ShapeMatcher.match(drawing(.square), circle) == nil)
    let half = Array(drawing(.circle).prefix(300))
    Test.check("half a circle isn't one", ShapeMatcher.match(half, circle) == nil, "\(half.count) points")
    Test.check("a straight line is nothing", ShapeMatcher.match((0...30).map { CGPoint(x: 30 + Double($0), y: 40) }, all) == nil)
    let own = (0...40).map { CGPoint(x: Double($0), y: 12 * sin(Double($0) / 40 * 4 * .pi)) }
    let shapes = all + [DrawnShape(name: "Wave", drawn: ShapeMatcher.normalized(own))]
    Test.check("a shape of your own", ShapeMatcher.match(own.map { CGPoint(x: 20 + $0.x * 1.3, y: 30 + $0.y * 1.2) }, shapes)?.name == "Wave")

    // The picture of the fingers in Settings.
    let live = LiveTouches()
    let one = Contact(id: 1, at: CGPoint(x: 20, y: 20)), two = Contact(id: 2, at: CGPoint(x: 60, y: 20))
    live.update([one, two], 10)
    live.update([two], 10.01)
    Test.check("a finger that's lost for a moment doesn't flicker", live.contacts == [one, two])
    live.update([Contact(id: 3, at: CGPoint(x: 21, y: 20)), two], 10.02)
    Test.check("and is there once when it's back", live.contacts.map(\.id) == [2, 3])
    live.update([two], 10.2)
    Test.check("a finger that's gone goes", live.contacts == [two])
    live.update([], 10.21)
    Test.wait(0.2)
    Test.check("also the last one", live.contacts.isEmpty)

    var old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
    for key in ["shapes", "usesNativePopups", "stopsOutside", "logins", "snapsToGrid", "showsFinger"] { old[key] = nil }
    old["haptics"] = ["isOn": true, "strength": "medium", "onTaps": true, "onSlides": true, "spacing": 5.0]
    let kept = try? JSONDecoder().decode(EdgeSettings.self, from: JSONSerialization.data(withJSONObject: old))
    Test.check("a layout from the first version is kept", kept == settings)

    old["haptics"] = ["isOn": true, "strength": "medium", "onTaps": true, "onSlides": true, "spacing": 5.0, "steps": 24, "snapsToSteps": false]
    var moved = try? JSONDecoder().decode(EdgeSettings.self, from: JSONSerialization.data(withJSONObject: old))
    Test.check("the steps that every slider shared go to each of them", Edge.allCases.allSatisfy { moved?[$0].areas.allSatisfy { $0.slide.steps == 24 && !$0.slide.snapsToSteps } == true })
    moved?[.left].areas[0].slide.steps = 8
    let again = moved.flatMap { try? JSONDecoder().decode(EdgeSettings.self, from: JSONEncoder().encode($0)) }
    Test.check("and then each has its own", again == moved && again?[.left].areas[0].slide.steps == 8 && again?[.right].areas[0].slide.steps == 24)

    var border = EdgeSettings()
    border.onlyAtBorder = true
    border[.corner(.topLeft)].taps = [TapAction(kind: .mute)]
    Test.check("only on the border", border.place(at: CGPoint(x: 60, y: 0.6), pad) == .edge(.top, 0) && border.place(at: CGPoint(x: 60, y: 1.6), pad) == nil)
    Test.check("also in the corners", border.place(at: CGPoint(x: 0, y: 6), pad) == .corner(.topLeft) && border.place(at: CGPoint(x: 6, y: 6), pad) == nil)
    let borderAgain = (try? JSONEncoder().encode(border)).flatMap { try? JSONDecoder().decode(EdgeSettings.self, from: $0) }
    Test.check("that's saved", borderAgain?.onlyAtBorder == true)

    var quiet = EdgeSettings()
    Test.check("popups show in full screen unless you turn that off", quiet.showsInFullScreen)
    quiet.showsInFullScreen = false
    let quietAgain = (try? JSONEncoder().encode(quiet)).flatMap { try? JSONDecoder().decode(EdgeSettings.self, from: $0) }
    Test.check("and that's saved", quietAgain?.showsInFullScreen == false)

    // Colors.
    var colored = settings
    colored[.left].areas[0].slide.color = SelectionColor("#3366CC")
    colored.color = .area
    let reread = (try? JSONEncoder().encode(colored)).flatMap { try? JSONDecoder().decode(EdgeSettings.self, from: $0) }
    Test.check("colors are saved", reread == colored)
    let leftSlide = colored[.left].areas[0].slide
    Test.check("an area can have its own", SelectionColor.own(colored.selectionColor(leftSlide, at: .edge(.left, 0))) == SelectionColor("#3366CC"))
    Test.check("or the color it has in the picture", colored.selectionColor(nil, at: .edge(.left, 0)) == colored.colors[.edge(.left, 0)])
    UserDefaults.standard.set("purple", forKey: SelectionColor.sharedKey)
    Test.check("or the same as all of MacMod's", settings.selectionColor(nil, at: .edge(.left, 0)) == .purple)
    UserDefaults.standard.removeObject(forKey: SelectionColor.sharedKey)
    Test.check("text on it can be read", Color.yellow.readable == .black && Color.white.readable == .black && Color.indigo.readable == .white && Color.black.readable == .white)

    // What a touch looks like in memory.
    var record = [UInt8](repeating: 0, count: 192)
    record.withUnsafeMutableBytes { bytes in
        for (index, state) in [Int32(4), 5].enumerated() {
            bytes.storeBytes(of: Int32(7 + index), toByteOffset: index * 96 + 16, as: Int32.self)
            bytes.storeBytes(of: state, toByteOffset: index * 96 + 20, as: Int32.self)
            bytes.storeBytes(of: 0.5, toByteOffset: index * 96 + 32, as: Float.self)
            bytes.storeBytes(of: 1, toByteOffset: index * 96 + 36, as: Float.self)
        }
    }
    let read = record.withUnsafeBytes { Trackpads.contacts($0.baseAddress, 2, pad) }
    Test.check("touches are read, with the top at the top", read == [Contact(id: 7, at: CGPoint(x: 59.5, y: 0))], "\(read)")

    // MARK: Real clicks and keys

    let mask: CGEventMask = [CGEventType.leftMouseDown, .leftMouseUp, .keyDown].reduce(0) { $0 | (1 << CGEventMask($1.rawValue)) }
    let watcher = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
        if type == .keyDown { Seen.keys.append((event.getIntegerValueField(.keyboardEventKeycode), event.flags)) } else { Seen.clicks += 1 }
        if type == .keyDown, Seen.swallowsKeys { return nil }
        return Unmanaged.passUnretained(event)
    }, userInfo: nil)!
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, watcher, 0), .commonModes)

    UserDefaults(suiteName: EdgeSettings.suite)?.removePersistentDomain(forName: EdgeSettings.suite)
    let loginFile = Test.out.appendingPathComponent("trackpad-logins.json")
    try? FileManager.default.removeItem(at: loginFile)
    let keys = SoftKeys()
    let store = LoginStore(loginFile, keys)
    let tool = TrackpadEdgesTool()
    tool.edges = TrackpadEdges(logins: store)
    let edges = tool.edges
    tool.start()
    Test.wait(0.5)
    print("Accessibility allowed: \(EventTap.isAllowed), trackpads: \(edges.pads.count)")

    @MainActor func finger(_ point: CGPoint?) {
        edges.touched(point.map { [Contact(id: 1, at: $0)] } ?? [], on: 1, size: pad, time: ProcessInfo.processInfo.systemUptime)
        Test.wait(0.015)
    }
    @MainActor func slide(_ from: CGPoint, _ to: CGPoint) {
        for step in 0...20 { finger(CGPoint(x: from.x + (to.x - from.x) * Double(step) / 20, y: from.y + (to.y - from.y) * Double(step) / 20)) }
    }
    @MainActor func mouse(_ type: CGEventType, at: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
        Test.wait(0.1)
    }

    let still = CGPoint(x: 400, y: 5)
    CGWarpMouseCursorPosition(still)
    Test.wait(0.5)
    Seen.keys = []
    slide(CGPoint(x: 40, y: 77), CGPoint(x: 70, y: 77))
    mouse(.mouseMoved, at: CGPoint(x: 500, y: 300))
    finger(CGPoint(x: 71, y: 77))
    let held = CGEvent(source: nil)!.location
    // Movements of the trackpad go on for a while.
    var furthest = 0.0
    for step in 1...20 {
        mouse(.mouseMoved, at: CGPoint(x: 500 + step, y: 300))
        finger(CGPoint(x: 71, y: 77))
        let now = CGEvent(source: nil)!.location
        furthest = max(furthest, Double(hypot(now.x - still.x, now.y - still.y)))
    }
    Test.check("and also in a long slide", furthest < 2, "\(furthest)")
    Test.check("the pointer stays put while sliding", abs(held.x - still.x) < 2 && abs(held.y - still.y) < 2, "\(held)")
    Test.screenshot("trackpad-sliding")
    finger(nil)
    Test.wait(0.3)
    Test.check("sliding along the bottom presses ⌃⇥", Seen.keys.count == 2 && Seen.keys.allSatisfy { $0.code == 48 && $0.flags.contains(.maskControl) }, "\(Seen.keys)")
    mouse(.mouseMoved, at: CGPoint(x: 500, y: 300))
    let after = CGEvent(source: nil)!.location
    Test.check("the pointer moves again after sliding", abs(after.x - 500) < 2, "\(after)")

    CGWarpMouseCursorPosition(still)
    edges.settings[.corner(.topLeft)] = EdgeArea(trigger: .press, taps: [TapAction(kind: .key, key: KeyPress(code: 40, flags: CGEventFlags([.maskCommand, .maskAlternate]).rawValue, label: "⌥⌘K"))])
    Seen.keys = []
    Seen.clicks = 0
    finger(corner)
    mouse(.leftMouseDown, at: still)
    mouse(.leftMouseUp, at: still)
    finger(nil)
    Test.wait(0.3)
    Test.check("pressing a corner presses its keys, and no app gets the click", Seen.clicks == 0 && Seen.keys.count == 1 && Seen.keys.first?.code == 40, "\(Seen.clicks) clicks, \(Seen.keys)")
    mouse(.leftMouseDown, at: still)
    mouse(.leftMouseUp, at: still)
    Test.check("other clicks get through", Seen.clicks == 2, "\(Seen.clicks)")

    // MARK: The menu

    @MainActor func option(_ word: String) -> TapAction { TapAction(kind: .script, script: Script(name: word, code: "echo \(word) > '\(Test.out.path)/trackpad-menu.txt'")) }
    @MainActor func chosen() -> String {
        Test.wait(1)
        defer { try? FileManager.default.removeItem(at: Test.out.appendingPathComponent("trackpad-menu.txt")) }
        return ((try? String(contentsOf: Test.out.appendingPathComponent("trackpad-menu.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .newlines)
    }
    edges.settings[.edge(.bottom, 0)].slide = SlideAction(kind: .menu, options: [option("one"), option("two"), option("three")], color: SelectionColor("yellow"))
    finger(CGPoint(x: 60, y: 77))
    Test.wait(0.5)
    Test.screenshot("trackpad-menu")
    finger(nil)
    Test.check("holding and letting go takes the middle option", chosen() == "two")
    slide(CGPoint(x: 60, y: 77), CGPoint(x: 73, y: 77))
    finger(nil)
    Test.check("sliding takes the next one", chosen() == "three")
    slide(CGPoint(x: 50, y: 77), CGPoint(x: 90, y: 77))
    Test.screenshot("trackpad-menu-cancel")
    finger(nil)
    Test.check("Cancel is at the end", chosen() == "")
    slide(CGPoint(x: 50, y: 77), CGPoint(x: 55, y: 77))
    finger(CGPoint(x: 55, y: 50))
    finger(nil)
    Test.check("moving out of the area cancels it", chosen() == "")

    // MARK: What you copied

    let board = NSPasteboard(name: NSPasteboard.Name("macmods.trackpad.test"))
    let history = ClipHistory(board)
    @MainActor func copy(_ text: String, _ type: String? = nil) {
        board.clearContents()
        board.setString(text, forType: .string)
        if let type { board.setString("", forType: NSPasteboard.PasteboardType(type)) }
        history.look()
    }
    for word in ["one", "two", "three", "one"] { copy(word) }
    copy("secret", "org.nspasteboard.ConcealedType")
    Test.check("what you copied is kept, the newest first, without passwords", history.clips.map(\.title) == ["one", "three", "two"], "\(history.clips.map(\.title))")
    history.restore(history.clips[2])
    Test.check("and can be put back", board.string(forType: .string) == "two" && history.clips.map(\.title) == ["two", "one", "three"])
    for number in 1...20 { copy("\(number)") }
    Test.check("only the last few are kept", history.clips.count == ClipHistory.max && history.clips[0].title == "20")
    let row = ClipPanel()
    let screen = NSScreen.main!.visibleFrame
    /// The size of the popup without its window.
    @MainActor func popupSize(_ clips: [Clip]) -> CGSize {
        NSHostingView(rootView: ClipPopup(clips: clips, reversed: false, width: ClipPopup.width(clips.count, in: screen.width), chosen: 0)).fittingSize
    }
    let long = "A long text that you copied, that needs all four of the lines there are"
    for word in [long, "https://github.com/Tcord360/MacMods"] { copy(word) }
    // First with only one, because the same window has to grow for the rest.
    for count in [1, 4, ClipHistory.max] {
        let clips = Array(history.clips.prefix(count)), size = popupSize(clips)
        row.show(clips, reversed: false, color: .blue)
        Test.wait(0.4)
        let frame = row.frame ?? .zero
        Test.check("\(count) copied things fit on the screen", screen.contains(frame) && abs(frame.width - size.width) < 1 && abs(frame.height - size.height) < 1,
                   "\(frame), needs \(size), on \(screen)")
    }
    Test.screenshot("trackpad-clipboard-full")
    Test.check("they're next to each other", popupSize(history.clips).height < 130 && popupSize(history.clips).width > 3 * popupSize(history.clips).height)
    Test.check("and get narrower on a small screen", ClipPopup.width(8, in: 700) < 80 && ClipPopup.width(2, in: 700) == ClipPopup.widest)
    row.hide()
    board.releaseGlobally()

    let general = NSPasteboard.general
    edges.settings[.edge(.bottom, 0)].slide = SlideAction(kind: .clipboard)
    for word in ["first", "second", "third"] {
        general.clearContents()
        general.setString(word, forType: .string)
        Test.wait(1)
    }
    Seen.keys = []
    Seen.swallowsKeys = true
    slide(CGPoint(x: 50, y: 77), CGPoint(x: 58, y: 77))
    Test.screenshot("trackpad-clipboard")
    finger(nil)
    Test.wait(0.3)
    Test.check("sliding pastes something from before", general.string(forType: .string) == "second" && Seen.keys.map(\.code) == [9], "\(general.string(forType: .string) ?? "nothing"), \(Seen.keys)")
    slide(CGPoint(x: 50, y: 77), CGPoint(x: 58, y: 77))
    finger(CGPoint(x: 58, y: 50))
    finger(nil)
    Test.wait(0.3)
    Test.check("and leaving the area pastes nothing", Seen.keys.count == 1)
    Seen.swallowsKeys = false

    // MARK: Logins

    let csv = "Title,URL,Username,Password,Notes,OTPAuth\r\nexample.com (me@example.com),https://example.com/,me@example.com,\"a,\"\"b\"\"\",\"two\nlines\",\r\n,https://steam.example,sam,Pa$s é1,,\r\nWithout,https://x.example,nobody,,,\r\n"
    let imports = ImportedLogin.read(csv)
    Test.check("logins are read from Apple Passwords' file", imports.map { [$0.name, $0.username, $0.password] } == [["example.com", "me@example.com", "a,\"b\""], ["steam.example", "sam", "Pa$s é1"]], "\(imports.count)")
    for login in imports { try! store.add(name: login.name, username: login.username, password: login.password) }
    let written = (try? String(contentsOf: loginFile, encoding: .utf8)) ?? ""
    let mode = (try? FileManager.default.attributesOfItem(atPath: loginFile.path)[.posixPermissions] as? Int) ?? 0
    Test.check("no password is in the file, and only you can open it", written.contains("sam") && !written.contains("Pa$s") && mode == 0o600)
    Test.check("adding doesn't ask for Touch ID", keys.asked == 0)
    try! store.move(store.logins[1].id, to: 0)
    try! store.update(store.logins[0].id, name: "Steam", username: "sam", password: nil)
    let reopened = LoginStore(loginFile, keys)
    Test.check("the order and names are kept", reopened.logins.map(\.name) == ["Steam", "example.com"])

    // A window of another app to fill it in.
    @MainActor func fill(_ focus: String) -> (told: String?, name: String, secret: String, notes: String) {
        let file = Test.out.appendingPathComponent("trackpad-form.json")
        try? FileManager.default.removeItem(at: file)
        let app = Process()
        app.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        app.arguments = ["--form", focus, file.path]
        try! app.run()
        defer { app.terminate() }
        _ = Test.wait(upTo: 10) { FileManager.default.fileExists(atPath: file.path) }
        AXUIElementSetAttributeValue(AX.app(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        let isInFront = Test.wait(upTo: 5) { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier }
        Test.wait(0.7)
        let answer = Answer()
        Task { @MainActor in answer.text = .some(await LoginFiller.fill(store.logins[0], from: store, LoginOptions())) }
        _ = Test.wait(upTo: 12) { answer.text != nil }
        Test.wait(0.5)
        let typed = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: file))) ?? ["", "", ""]
        let told = answer.text ?? "no answer"
        print("Form \(focus), in front: \(isInFront), \(told ?? "filled in"), \(typed)")
        return (told, typed[0], typed[1], typed[2])
    }
    var form = fill("name")
    Test.check("a login is filled in from the name field", form.told == nil && form.name == "sam" && form.secret == "Pa$s é1")
    form = fill("password")
    Test.check("or only the password, from its field", form.told == nil && form.name.isEmpty && form.secret == "Pa$s é1")
    form = fill("notes")
    Test.check("and never in a text", form.told != nil && form.notes.isEmpty && form.secret.isEmpty)
    form = fill("alone")
    Test.check("without a password field, the password stays out", form.told != nil && form.name == "sam" && !form.notes.contains("Pa"))

    edges.settings[.edge(.bottom, 0)].slide = SlideAction(kind: .logins)
    slide(CGPoint(x: 50, y: 77), CGPoint(x: 58, y: 77))
    Test.screenshot("trackpad-logins")
    finger(CGPoint(x: 58, y: 40))
    finger(nil)
    Test.draw(NSHostingController(rootView: LoginImporter(store: store, file: ImportedFile(url: URL(fileURLWithPath: "/tmp/Passwords.csv"), logins: imports))), "trackpad-import")
    Test.draw(NSHostingController(rootView: LoginEditor(store: store, draft: EditedLogin(store.logins[0]))), "trackpad-login")

    // MARK: Popups

    print("Desktops: \(String(describing: Previews.desktops()))")
    Test.check("the desktops can be counted", (Previews.desktops()?.count ?? 0) > 0)

    let hud = EdgeHUD()
    hud.show(SlideKind.volume.symbol, "Volume", 0.53, steps: 16)
    Test.wait(0.4)
    Test.screenshot("trackpad-popup")
    hud.hide()
    Test.wait(0.2)

    /// How much of the bottom middle of the screen differs between two pictures.
    @MainActor func difference(_ one: String, _ other: String) -> Double {
        let pictures = [one, other].compactMap { try? Data(contentsOf: Test.out.appendingPathComponent("\($0).png")) }.compactMap(NSBitmapImageRep.init(data:))
        guard pictures.count == 2 else { return -1 }
        let scale = Double(pictures[0].pixelsWide) / NSScreen.main!.frame.width
        let bottom = Double(pictures[0].pixelsHigh) - (NSScreen.main!.visibleFrame.minY + 60) * scale
        var changed = 0, total = 0
        for x in stride(from: -120.0, through: 120, by: 4) {
            for y in stride(from: -20.0, through: 20, by: 4) {
                let at = (x: pictures[0].pixelsWide / 2 + Int(x * scale), y: Int(bottom + y * scale))
                guard let a = pictures[0].colorAt(x: at.x, y: at.y), let b = pictures[1].colorAt(x: at.x, y: at.y) else { continue }
                total += 1
                if abs(a.brightnessComponent - b.brightnessComponent) > 0.04 { changed += 1 }
            }
        }
        return Double(changed) / Double(max(1, total))
    }
    @MainActor func showsPopup(_ name: String) -> Double {
        Test.screenshot("\(name)-before")
        hud.show(SlideKind.volume.symbol, "Volume", 0.53)
        Test.wait(0.3)
        Test.screenshot(name)
        hud.hide()
        Test.wait(0.2)
        return difference("\(name)-before", name)
    }
    let normally = showsPopup("trackpad-popup-desktop")
    Test.check("the popup is on the screen", normally > 0.05, "\(normally)")
    edges.perform(TapAction(kind: .missionControl))
    Test.wait(2.5)
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    print("Mission Control's windows: \(windows.filter { $0[kCGWindowOwnerName as String] as? String == "Dock" }.compactMap { $0[kCGWindowLayer as String] })")
    let inMissionControl = showsPopup("trackpad-popup-missioncontrol")
    Test.check("and in Mission Control", inMissionControl > 0.05, "\(inMissionControl)")
    Test.press(53)
    Test.wait(1.5)

    Test.check("no full screen yet", !FullScreen.isFront())
    let other = Process()
    other.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    other.arguments = ["full-screen"]
    try! other.run()
    Test.wait(6)
    Test.check("an app in full screen is seen as that", FullScreen.isFront())
    let overFullScreen = showsPopup("trackpad-popup-fullscreen")
    Test.check("the popup shows over it", overFullScreen > 0.05, "\(overFullScreen)")
    other.terminate()
    Test.wait(3)

    // MARK: Drawing with a key held

    edges.settings.shapes.shapes = [DrawnShape(name: "Circle", preset: .circle, action: option("circle"))]
    @MainActor func draw(_ points: [CGPoint]) {
        for point in points.enumerated().filter({ $0.offset % 12 == 0 }).map(\.element) { finger(point) }
        finger(points.last)
        finger(nil)
    }
    draw(drawing(.circle))
    Test.check("without the key, a circle is just pointing", chosen() == "")
    Test.key(58, .maskAlternate, down: true)
    draw(drawing(.circle))
    Test.key(58, down: false)
    Test.check("with it, it does its action", chosen() == "circle")
    edges.recordsShape = true
    Test.key(58, .maskAlternate, down: true)
    CGWarpMouseCursorPosition(still)
    Test.wait(0.5)
    for point in drawing(.zigzag).prefix(30) { finger(point) }
    mouse(.mouseMoved, at: CGPoint(x: 500, y: 300))
    finger(drawing(.zigzag)[30])
    Test.wait(0.1)
    let recording = CGEvent(source: nil)!.location
    Test.check("the line shows while it's drawn", edges.sketch.points.count > 20 && edges.drawn.isEmpty, "\(edges.sketch.points.count)")
    Test.check("and the pointer stays put", abs(recording.x - still.x) < 2 && abs(recording.y - still.y) < 2, "\(recording)")
    Test.draw(NSHostingController(rootView: ShapeRecorder(edges: edges) { _ in }), "trackpad-drawing")
    edges.recordsShape = true   // closing the preview turned it off
    finger(nil)
    Test.check("the line goes with the finger", edges.sketch.points.isEmpty)
    draw(drawing(.zigzag))
    Test.key(58, down: false)
    Test.wait(0.2)
    Test.check("a new shape can be drawn", edges.drawn.count > 3)
    Test.draw(NSHostingController(rootView: ShapeRecorder(edges: edges) { _ in }), "trackpad-draw")
    edges.recordsShape = false

    // The pointer while drawing.
    CGWarpMouseCursorPosition(still)
    Test.wait(0.5)
    Test.key(58, .maskAlternate, down: true)
    var strayed = 0.0
    // Not too many of them, because it's only a drawing for a few seconds.
    for (step, point) in drawing(.circle).enumerated().filter({ $0.offset % 36 == 0 }) {
        finger(point)
        mouse(.mouseMoved, at: CGPoint(x: 500 + step, y: 300))
        let now = CGEvent(source: nil)!.location
        strayed = max(strayed, Double(hypot(now.x - still.x, now.y - still.y)))
    }
    Test.check("the pointer stays put while drawing", strayed < 2, "\(strayed)")
    finger(nil)
    Test.wait(0.3)
    mouse(.mouseMoved, at: CGPoint(x: 500, y: 300))
    let drawnAfter = CGEvent(source: nil)!.location
    Test.check("and moves again after it, also with the key still down", abs(drawnAfter.x - 500) < 2, "\(drawnAfter)")
    Test.key(58, down: false)
    _ = chosen()

    // MARK: Code

    let file = Test.out.appendingPathComponent("trackpad-code.txt")
    try? FileManager.default.removeItem(at: file)
    edges.settings[.corner(.topLeft)].taps = [TapAction(pattern: "..", kind: .script, script: Script(code: "echo tapped > '\(file.path)'"))]
    edges.settings[.corner(.topLeft)].trigger = .tapOrPress
    for _ in 0..<2 { finger(corner); Test.wait(0.05); finger(nil); Test.wait(0.05) }
    Test.check("a double tap runs your code", Test.wait(upTo: 5) { (try? String(contentsOf: file, encoding: .utf8)) == "tapped\n" })
    edges.settings[.edge(.top, 0)].slide = SlideAction(kind: .script, script: Script(code: "echo $DIRECTION $STEPS >> '\(file.path)'"))
    slide(CGPoint(x: 80, y: 3), CGPoint(x: 40, y: 3))
    finger(nil)
    Test.wait(1.5)
    let lines = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    Test.check("a slide tells it which way", lines.contains("down 1") && !lines.contains("up"), lines.replacingOccurrences(of: "\n", with: ", "))
    var answer: (Bool, String)?
    Script(language: .appleScript, code: "return system attribute \"DIRECTION\"").run(["DIRECTION": "up"]) { answer = ($0, $1) }
    _ = Test.wait(upTo: 15) { answer != nil }
    Test.check("AppleScript works", answer?.0 == true && answer?.1 == "up", "\(String(describing: answer))")
    answer = nil
    Script(language: .javaScript, code: "ObjC.import('stdlib'); $.getenv('DIRECTION')").run(["DIRECTION": "up"]) { answer = ($0, $1) }
    _ = Test.wait(upTo: 15) { answer != nil }
    Test.check("JavaScript works", answer?.0 == true && answer?.1 == "up", "\(String(describing: answer))")

    // MARK: What's playing

    var played: NowPlaying.State??
    NowPlaying.shared.read { played = .some($0) }
    Test.check("asking what's playing gets an answer", Test.wait(upTo: 15) { played != nil }, "\(String(describing: played))")

    var seeks: [Double] = []
    let seeker = LiveSeek { seeks.append($0) }
    let slideStart = Date()
    for second in 1...30 {
        seeker.move(to: Double(second))
        Test.wait(0.02)
    }
    let during = seeks.count, most = Date().timeIntervalSince(slideStart) / 0.12 + 2
    seeker.finish(at: 30.5)
    Test.wait(0.3)
    Test.check("a song moves along while you slide, but not at every bit", during > 2 && Double(during) <= most && seeks.first == 1, "\(seeks), at most \(most)")
    Test.check("and ends up where you let go", seeks.last == 30.5 && seeks == seeks.sorted())

    hud.show(TapKind.skipAhead.symbol, "1:23 / 4:56", isSmall: true)
    Test.wait(0.4)
    Test.screenshot("trackpad-popup-small")
    hud.hide()

    // MARK: Settings

    edges.settings = EdgeSettings()
    edges.settings.useMediaControls(on: .top, skipping: false, pad)
    edges.settings[.corner(.topLeft)].taps = [TapAction(kind: .missionControl)]
    edges.settings[.corner(.bottomRight)].taps = [TapAction(kind: .lockScreen), TapAction(pattern: "..", kind: .app, target: "/System/Applications/Calculator.app")]
    while let spot = edges.settings[.bottom].insertion(at: 0.1, max: 4, minLength: 0.06) { edges.settings[.bottom].insert(EdgeArea(taps: [TapAction(kind: .shortcut)]), spot) }
    edges.settings[.edge(.right, 0)].slide = SlideAction(kind: .menu, options: SlideAction.firstOptions)
    edges.settings[.edge(.left, 0)].slide = SlideAction(kind: .logins)
    edges.settings.shapes.shapes = [DrawnShape(name: "Circle", preset: .circle, action: TapAction(kind: .playPause)), DrawnShape(name: "Zigzag", preset: .zigzag)]
    edges.settings.showsFinger = true
    edges.touches.contacts = [Contact(id: 1, at: CGPoint(x: 58, y: 4))]
    Test.draw(tool.makeSettingsController(), "trackpad-settings")
    let used = edges.settings.places.filter { !edges.settings[$0].isOff }.compactMap { edges.settings.colors[$0] }
    Test.check("every area has a color of its own", used.count > 8 && (Set(used).count == used.count || used.count > 12), "\(used.count) areas, \(Set(used).count) colors")
    edges.settings.setDepth(5, for: .top)
    Test.draw(tool.makeSettingsController(), "trackpad-settings-thin")
    // As many areas as there can be, all thin: nothing is drawn through anything else.
    var full = EdgeSettings()
    full.cornerSize = 6
    for edge in Edge.allCases {
        full[edge].depth = 5
        while full.canDivide(edge, 0, pad), full[edge].areas.count < edge.maxAreas {
            let count = full[edge].areas.count + 1
            full[edge].divide(0)
            full[edge].cuts = (1..<count).map { Double($0) / Double(count) }
        }
    }
    for place in full.places { full[place] = EdgeArea(taps: [TapAction(kind: .playPause)]) }
    let scale: Double = PadEditor.width / pad.width
    let spots = full.places.map { AreaIcons.box(full[$0], in: full.iconSpot($0, pad, scale: scale)) }
    var clashes: [String] = []
    for a in spots.indices {
        for b in spots.indices where b > a && spots[a].intersects(spots[b]) {
            clashes.append(full.label(full.places[a]) + " + " + full.label(full.places[b]))
        }
    }
    Test.check("icons next to thin areas don't overlap", spots.count == 28 && clashes.isEmpty, "\(spots.count) areas, \(clashes)")
    // Also next to a corner, and at any length.
    var uneven = full
    var off: [String] = []
    for cut in stride(from: 0.1, through: 0.9, by: 0.1) {
        for edge in Edge.allCases {
            uneven[edge].areas = [full[.edge(.top, 0)], full[.edge(.top, 0)]]
            uneven[edge].cuts = [cut]
        }
        for place in uneven.places where !place.isCorner {
            let icons = AreaIcons.box(uneven[place], in: uneven.iconSpot(place, pad, scale: scale)), area = uneven.rect(place, pad)
            guard case .edge(let edge, _) = place else { continue }
            let apart: Double = edge.isHorizontal ? icons.midX - area.midX * scale : icons.midY - area.midY * scale
            if abs(apart) > 0.01 { off.append("\(uneven.label(place)) at \(cut): \(apart)") }
        }
    }
    Test.check("icons stay in the middle of their area", off.isEmpty, "\(off)")
    var touching: [String] = []
    for (across, down) in [(0.12, 0.2), (0.88, 0.8), (0.1, 0.1), (0.15, 0.3), (0.5, 0.5)] {
        for edge in Edge.allCases { uneven[edge].cuts = [edge.isHorizontal ? across : down] }
        let boxes = uneven.places.map { AreaIcons.box(uneven[$0], in: uneven.iconSpot($0, pad, scale: scale)) }
        for a in boxes.indices {
            for b in boxes.indices where b > a && boxes[a].intersects(boxes[b]) { touching.append("\(across), \(down): \(a) + \(b)") }
        }
    }
    Test.check("and don't touch in short areas next to a corner", touching.isEmpty, "\(touching)")
    let around = full.places.compactMap { full.colors[$0] }
    var same: [Int] = []
    for index in around.indices where EdgeSettings.isAlike(around[index], around[(index + 1) % around.count]) { same.append(index) }
    Test.check("areas next to each other don't look alike", around.count == 28 && same.isEmpty, "\(same)")
    let before = edges.settings
    edges.settings = full
    Test.draw(tool.makeSettingsController(), "trackpad-settings-full")
    edges.settings = before
    edges.settings.setDepth(8, for: .top)
    for (name, place) in [("corner", Place.corner(.bottomRight)), ("playbar", .edge(.top, 1)), ("menu", .edge(.right, 0)), ("logins", .edge(.left, 0))] {
        let view = TrackpadSettingsView(edges: edges, selection: place, height: 1700)
        Test.draw(NSHostingController(rootView: view), "trackpad-settings-\(name)")
    }
    Test.draw(NSHostingController(rootView: ScriptEditor(draft: Script(name: "Dark mode", language: .appleScript, code: "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"), isSlide: true) { _ in }), "trackpad-code")

    tool.stop()
    UserDefaults(suiteName: EdgeSettings.suite)?.removePersistentDomain(forName: EdgeSettings.suite)
    Test.finish()
}
