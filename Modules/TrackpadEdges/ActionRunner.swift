// Does what the areas say.

import AppKit

@MainActor
final class ActionRunner {
    var haptics: Haptics?

    private let hud = EdgeHUD()
    private let menu = MenuPanel()
    let clips = ClipHistory()
    private let logins: LoginStore
    private let list = ListPanel()
    private let clipRow = ClipPanel()
    private var showsOnScreen = true
    private var loginOptions = LoginOptions()
    private var usesNativePopups = false
    private var hidesForPlayer = false
    private var showsInFullScreen = true
    /// Looked at once for every slide or tap.
    private var fullScreen: Bool?
    private var isInFullScreen: Bool {
        if let fullScreen { return fullScreen }
        let now = FullScreen.isFront()
        fullScreen = now
        return now
    }
    /// Whether a popup that only tells something may show now. The ones to choose from always do.
    private var showsPopups: Bool { showsOnScreen && (showsInFullScreen || !isInFullScreen) }
    private let seeker = LiveSeek()
    /// Where the song was when the slide began.
    private var playBarStart = 0.0
    /// How many quarter steps the media keys have gone, up minus down.
    private var quarters = 0
    private var feel = HapticSettings()

    /// Millimeters for a level to go all the way, at normal speed.
    private static let fullSlide = 80.0
    /// Millimeters from one option in a menu to the next.
    private static let optionLength = 9.0
    private static let clipLength = 7.0

    init(_ logins: LoginStore) { self.logins = logins }

    // MARK: Slides

    private enum Slide {
        case level(Level, value: Double)
        /// The media keys, which show macOS's own popup. Without a level when it can't be read or
        /// set, like the volume of some monitors.
        case keys(up: MediaKey, down: MediaKey, Level?)
        case playBar(NowPlaying.State?)
        case scroll
        case steps(Double)
        /// The option slider, or what you copied.
        case popup(position: Double, hasStrayed: Bool)
    }

    private var action = SlideAction()
    private var slide: Slide?
    /// Millimeters that haven't become a step yet.
    private var rest = 0.0
    /// Millimeters since the last click in the trackpad.
    private var travelled = 0.0
    private var slideNumber = 0
    private var movedPlayBar = false
    /// Steps up minus steps down.
    private var taken = 0
    private var scrolled: Previews.ScrollPosition?
    private var desktops: (count: Int, current: Int)?

    /// `place`: the area it's in, for its color.
    func beginSlide(_ action: SlideAction, _ settings: EdgeSettings, at place: Place? = nil) {
        use(settings)
        let color = settings.selectionColor(action, at: place)
        hud.color = settings.colorsBars ? color : nil
        endSlide(finished: false, settings)
        self.action = action
        rest = 0
        travelled = 0
        movedPlayBar = false
        taken = 0
        slideNumber += 1
        switch action.kind {
        case .none: return
        case .menu:
            let options = action.menuItems
            guard !options.isEmpty else { return show(action.kind.symbol, "This menu has no options yet") }
            // In the middle, so there's room to slide both ways.
            let middle = Double((options.count - 1) / 2)
            slide = .popup(position: middle, hasStrayed: false)
            hud.hide()
            menu.show(options, action, chosen: Int(middle), color: color)
            click(sliding: true)
        case .clipboard:
            clips.look()
            guard !clips.clips.isEmpty else {
                return show(action.kind.symbol, clips.isDenied ? "Let MacMod's read the clipboard in System Settings, under Privacy & Security" : "You haven't copied anything yet")
            }
            slide = .popup(position: 0, hasStrayed: false)
            hud.hide()
            clipRow.show(clips.clips, reversed: action.reversed, color: color)
            click(sliding: true)
        case .logins:
            guard !logins.logins.isEmpty else { return show(action.kind.symbol, "Add your logins in Settings first") }
            slide = .popup(position: 0, hasStrayed: false)
            hud.hide()
            list.show(logins.logins.map(\.item), color: color)
            click(sliding: true)
        case .volume: beginLevel(VolumeLevel(), .soundUp, .soundDown)
        case .brightness: beginLevel(DisplayLevel(), .brightnessUp, .brightnessDown)
        case .keyboardLight: beginLevel(KeyboardLightLevel(), .lightUp, .lightDown)
        case .playBar:
            slide = .playBar(nil)
            let number = slideNumber
            NowPlaying.shared.read { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self, self.slideNumber == number, case .playBar = self.slide else { return }
                    guard let state else {
                        self.slide = nil
                        self.show(action.kind.symbol, "Nothing to go through is playing")
                        return
                    }
                    self.slide = .playBar(state)
                    self.playBarStart = state.elapsed
                    self.movePlayBar(self.rest)
                }
            }
        case .scroll, .scrollSideways:
            slide = .scroll
            show(action.kind.symbol, action.kind.label)
            scrolled = showsPopups ? Previews.ScrollPosition(at: CGEvent(source: nil)?.location ?? .zero, sideways: action.kind == .scrollSideways) : nil
            showScrolled()
        case .tabs, .desktops, .zoom, .undo, .arrows, .keys, .script:
            slide = .steps(action.kind.step ?? 12)
            desktops = action.kind == .desktops ? Previews.desktops() : nil
            showSteps()
        }
    }

    private func beginLevel(_ level: Level, _ up: MediaKey, _ down: MediaKey) {
        guard let value = level.get() else {
            slide = .keys(up: up, down: down, nil)
            return
        }
        if usesNativePopups {
            slide = .keys(up: up, down: down, level)
            quarters = 0
            return
        }
        slide = .level(level, value: value)
        show(action.kind.symbol, action.kind.label, value, steps: action.steps)
    }

    func slide(_ millimeters: Double) {
        let distance = millimeters * action.speed
        switch slide {
        case .none: return
        case .level(let level, let value):
            let new = min(1, max(0, value + distance / Self.fullSlide))
            slide = .level(level, value: new)
            let before = action.snapped(value), now = action.snapped(new)
            guard now != before else { return }
            level.set(now)
            show(action.kind.symbol, action.kind.label, now, steps: action.steps)
            clickSteps(from: before, to: now)
        case .keys(let up, let down, nil):
            step(distance, 5) { ($0 ? up : down).press() }
        case .keys(let up, let down, let level?):
            // macOS goes in 16 steps, or in quarters of them.
            let size = action.snapsToSteps ? 4 : 1
            step(distance, Self.fullSlide / 64 * Double(size), clicks: false) { isUp in
                (isUp ? up : down).press(quarter: size == 1)
                quarters += isUp ? size : -size
                let value = level.get() ?? 0.5
                if quarters % 4 == 0, isUp ? value < 1 : value > 0 { click(sliding: true) }
            }
        case .playBar(let state):
            // Until it's known what plays, the distance is kept for later.
            rest += distance
            if state != nil {
                movePlayBar(rest)
            }
        case .scroll:
            scroll(distance)
            travel(millimeters)
            showScrolled()
        case .popup(let position, let hasStrayed):
            guard !hasStrayed else { return }
            let isMenu = action.kind == .menu
            let last = Double(isMenu ? action.menuItems.count - (action.hasCancel ? 0 : 1) : (action.kind == .logins ? logins.logins.count : clips.clips.count) - 1)
            let new = min(last, max(0, position + distance / (isMenu ? Self.optionLength : Self.clipLength)))
            slide = .popup(position: new, hasStrayed: false)
            if Int(new.rounded()) != Int(position.rounded()) {
                choose(Int(new.rounded()))
                click(sliding: true)
            }
        case .steps(let length):
            var steps = 0
            step(distance, length) { steps += $0 ? 1 : -1 }
            if steps != 0 {
                take(steps)
                taken += steps
                if let desktops { taken = min(desktops.count - 1 - desktops.current, max(-desktops.current, taken)) }
                showSteps(up: steps > 0)
            }
        }
    }

    /// Out of the area means cancel, but the finger can still come back.
    func stray(_ out: Bool) {
        guard case .popup(let position, _) = slide else { return }
        slide = .popup(position: position, hasStrayed: out)
        choose(out ? nil : Int(position.rounded()))
        click(sliding: true)
    }

    private func choose(_ index: Int?) {
        switch action.kind {
        case .menu: menu.choose(index)
        case .clipboard: clipRow.choose(index)
        default: list.choose(index)
        }
    }

    /// `finished`: the finger let go, and it wasn't cut short by something else.
    func endSlide(finished: Bool, _ settings: EdgeSettings) {
        defer {
            slide = nil
            scrolled = nil
            pendingSteps = 0
        }
        if case .popup(let position, let hasStrayed) = slide {
            menu.hide()
            list.hide()
            clipRow.hide()
            let index = Int(position.rounded())
            if finished, !hasStrayed {
                if action.kind == .menu {
                    let options = action.menuItems
                    if options.indices.contains(index) { perform(options[index], settings) }
                } else if action.kind == .logins {
                    if logins.logins.indices.contains(index) { fill(logins.logins[index]) }
                } else if clips.clips.indices.contains(index) {
                    clips.restore(clips.clips[index])
                    Keys.press(Keys.code(for: "v") ?? 9, .maskCommand)
                }
            }
        }
        // A slide that's cut short puts the song back.
        if case .playBar(let state?) = slide, movedPlayBar { seeker.finish(at: finished ? state.elapsed : playBarStart) }
    }

    private func fill(_ login: Login) {
        let options = loginOptions
        Task { @MainActor in
            if let problem = await LoginFiller.fill(login, from: logins, options) { hud.show(SlideKind.logins.symbol, problem) }
        }
    }

    /// Clicks when a step of the bar in the popup fills up or empties, and firmer at the ends.
    private func clickSteps(from old: Double, to new: Double) {
        if new != old, new == 0 || new == 1 { return click(feel.strength.stronger, sliding: true) }
        let steps = Double(action.steps)
        // A snapped value can be a hair below its step.
        if Int(old * steps + 1e-6) != Int(new * steps + 1e-6) { click(sliding: true) }
    }

    private func step(_ distance: Double, _ length: Double, clicks: Bool = true, _ each: (_ up: Bool) -> Void) {
        rest += distance
        while abs(rest) >= length {
            each(rest > 0)
            rest -= rest > 0 ? length : -length
            if clicks { click(sliding: true) }
        }
    }

    private func movePlayBar(_ distance: Double) {
        guard case .playBar(var state?) = slide else { return }
        // The whole bar for a song. In a long video that would jump minutes at a time.
        let perMillimeter = min(state.duration / Self.fullSlide, 10)
        let before = state.elapsed
        state.elapsed = min(state.duration, max(0, state.elapsed + distance * perMillimeter))
        slide = .playBar(state)
        if distance != 0 {
            rest = 0
            movedPlayBar = true
            clickSteps(from: before / state.duration, to: state.elapsed / state.duration)
            if state.elapsed != before { seeker.move(to: state.elapsed) }
        }
        guard !isHidden(for: state) else { return }
        show(action.kind.symbol, "\(Self.time(state.elapsed)) / \(Self.time(state.duration))", state.elapsed / state.duration, steps: action.steps)
    }

    /// Whether you can see it in the app that plays it.
    private func isHidden(for state: NowPlaying.State) -> Bool {
        // In full screen the app's own controls are often out of sight, so then the popup stays.
        hidesForPlayer && state.app != nil && state.app == NSWorkspace.shared.frontmostApplication?.bundleIdentifier && !isInFullScreen
    }

    private static func time(_ seconds: Double) -> String {
        let all = Int(seconds)
        let short = String(format: "%d:%02d", all / 60 % 60, all % 60)
        return all < 3600 ? short : String(format: "%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60)
    }

    private func scroll(_ distance: Double) {
        rest += distance * 12
        let points = Int32(rest)
        guard points != 0 else { return }
        rest -= Double(points)
        let sideways = action.kind == .scrollSideways
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: sideways ? 0 : points, wheel2: sideways ? -points : 0, wheel3: 0)?.post(tap: .cgSessionEventTap)
    }

    private func take(_ steps: Int) {
        if action.kind == .script {
            runSlideScript(steps)
            return
        }
        guard let key = key(up: steps > 0) else { return }
        for _ in 0..<abs(steps) { Keys.press(key.code, key.flags) }
    }

    private func key(up: Bool) -> (code: CGKeyCode, flags: CGEventFlags)? {
        // macOS marks the arrow keys this way, and its own shortcuts look for that.
        let arrow: CGEventFlags = [.maskSecondaryFn, .maskNumericPad]
        switch action.kind {
        case .tabs: return (48, up ? .maskControl : [.maskControl, .maskShift])
        case .desktops: return (up ? 124 : 123, arrow.union(.maskControl))
        case .arrows: return (up ? 124 : 123, arrow)
        // The keys where = and - are on a US keyboard, for layouts that need Shift for them.
        case .zoom: return (up ? Keys.code(for: "+") ?? Keys.code(for: "=") ?? 24 : Keys.code(for: "-") ?? 27, .maskCommand)
        case .undo: return (Keys.code(for: "z") ?? 6, up ? [.maskCommand, .maskShift] : .maskCommand)
        case .keys: return (up ? action.upKey : action.downKey).map { ($0.code, CGEventFlags(rawValue: $0.flags)) }
        default: return nil
        }
    }

    // Code of your own runs once at a time. Steps made meanwhile go to the next run together.
    private var pendingSteps = 0
    private var isRunningScript = false

    private func runSlideScript(_ steps: Int) {
        pendingSteps += steps
        guard !isRunningScript, pendingSteps != 0, !action.script.isEmpty else { return }
        let environment = ["DIRECTION": pendingSteps > 0 ? "up" : "down", "STEPS": "\(abs(pendingSteps))"]
        pendingSteps = 0
        isRunningScript = true
        run(action.script, environment) { [weak self] in
            self?.isRunningScript = false
            self?.runSlideScript(0)
        }
    }

    // MARK: Previews

    /// Where you are now, or what the slide has done so far.
    private func showSteps(up: Bool? = nil) {
        guard showsPopups else { return }
        let kind = action.kind, number = slideNumber
        if kind == .desktops, let desktops {
            let now = desktops.current + taken
            return hud.show(kind.symbol, "Desktop \(now + 1) of \(desktops.count)", dots: (desktops.count, now))
        }
        if kind == .tabs {
            if up == nil { show(kind.symbol, kind.label) }
            // The app needs a moment to switch.
            DispatchQueue.main.asyncAfter(deadline: .now() + (up == nil ? 0 : 0.08)) { [weak self] in
                MainActor.assumeIsolated {
                    Previews.windowTitle { title in
                        guard let self, self.slideNumber == number, self.action.kind == .tabs else { return }
                        self.show(kind.symbol, title ?? (up == nil ? kind.label : up == true ? kind.upLabel : kind.downLabel))
                    }
                }
            }
            return
        }
        guard taken != 0 else { return show(kind.symbol, kind.label) }
        let key = taken > 0 ? action.upKey : action.downKey
        let name = kind == .keys ? key?.label ?? kind.label
            : kind == .script && !action.script.name.isEmpty ? "\(action.script.name): \(taken > 0 ? "up" : "down")"
            : taken > 0 ? kind.upLabel : kind.downLabel
        show(kind.symbol, abs(taken) == 1 ? name : "\(name) \(abs(taken))×")
    }

    /// How far down the page is, for apps that say so.
    private func showScrolled() {
        let kind = action.kind, number = slideNumber
        scrolled?.read { [weak self] position in
            guard let self, self.slideNumber == number, case .scroll = self.slide else { return }
            self.show(kind.symbol, position.map { "\(kind.label): \(Int(($0 * 100).rounded()))%" } ?? kind.label, position)
        }
    }

    // MARK: Taps

    /// `shape`: the name of the shape that was drawn for it, to show that it was understood.
    func perform(_ action: TapAction, _ settings: EdgeSettings, for shape: String? = nil) {
        use(settings)
        guard action.kind != .none else { return }
        click(sliding: false)
        if let shape { show(action.kind.symbol, "\(shape): \(action.title)") }
        switch action.kind {
        case .none: return
        case .app, .file:
            guard !action.target.isEmpty else { return missing(action) }
            NSWorkspace.shared.open(URL(fileURLWithPath: action.target), configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
                if error != nil { DispatchQueue.main.async { MainActor.assumeIsolated { self?.show("exclamationmark.triangle.fill", "Couldn't open \(action.title)") } } }
            }
        case .website:
            guard let url = Self.website(action.target) else { return missing(action) }
            NSWorkspace.shared.open(url)
        case .shortcut:
            guard !action.target.isEmpty else { return missing(action) }
            show(action.kind.symbol, action.title)
            Command.run("/usr/bin/shortcuts", ["run", action.target]) { [weak self] worked, _ in
                if !worked { self?.show("exclamationmark.triangle.fill", "\(action.title) didn't work") }
            }
        case .key:
            guard let key = action.key else { return missing(action) }
            key.press()
        case .script:
            guard !action.script.isEmpty else { return missing(action) }
            run(action.script, [:]) {}
        case .playPause: MediaKey.playPause.press()
        case .nextTrack: MediaKey.next.press()
        case .previousTrack: MediaKey.previous.press()
        case .mute: MediaKey.mute.press()
        case .skipAhead: skip(action, Double(action.seconds))
        case .skipBack: skip(action, -Double(action.seconds))
        case .missionControl: missionControl([])
        case .showDesktop: missionControl(["1"])
        case .lockScreen: Keys.press(Keys.code(for: "q") ?? 12, [.maskCommand, .maskControl])
        case .screenshot: NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"))
        case .sleepDisplay: Command.run("/usr/bin/pmset", ["displaysleepnow"]) { _, _ in }
        }
        if [.nextTrack, .previousTrack].contains(action.kind) { show(action.kind.symbol, action.title, isSmall: true) }
    }

    static func website(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return URL(string: text.contains(":") ? text : "https://" + text)
    }

    private func skip(_ action: TapAction, _ seconds: Double) {
        NowPlaying.shared.read { [weak self] state in
            MainActor.assumeIsolated {
                guard let state else {
                    self?.show(action.kind.symbol, "Nothing to skip in is playing")
                    return
                }
                let new = min(state.duration, max(0, state.elapsed + seconds))
                NowPlaying.shared.seek(to: new)
                if self?.isHidden(for: state) == false {
                    self?.show(action.kind.symbol, "\(Self.time(new)) / \(Self.time(state.duration))", isSmall: true)
                }
            }
        }
    }

    private func missionControl(_ arguments: [String]) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.createsNewApplicationInstance = !arguments.isEmpty
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: configuration)
    }

    private func run(_ script: Script, _ environment: [String: String], _ done: @escaping @MainActor () -> Void) {
        script.run(environment) { [weak self] worked, output in
            MainActor.assumeIsolated {
                let name = script.name.isEmpty ? "Your code" : script.name
                if !worked { self?.show("exclamationmark.triangle.fill", "\(name) didn't work\(output.isEmpty ? "" : ": \(output.prefix(120))")") }
                done()
            }
        }
    }

    // MARK: Feedback

    private func use(_ settings: EdgeSettings) {
        showsOnScreen = settings.showsOnScreen
        showsInFullScreen = settings.showsInFullScreen
        fullScreen = nil
        usesNativePopups = settings.usesNativePopups
        hidesForPlayer = settings.hidesForPlayer
        loginOptions = settings.logins
        feel = settings.haptics
    }

    private func click(_ strength: HapticSettings.Strength? = nil, sliding: Bool) {
        if feel.isOn, sliding ? feel.onSlides : feel.onTaps { haptics?.click(strength ?? feel.strength) }
    }

    /// Clicks at even distances, for sliders without steps.
    private func travel(_ millimeters: Double) {
        travelled += millimeters
        guard abs(travelled) >= feel.spacing else { return }
        travelled = travelled.truncatingRemainder(dividingBy: feel.spacing)
        click(sliding: true)
    }

    private func show(_ symbol: String, _ title: String, _ value: Double? = nil, steps: Int = 16, isSmall: Bool = false) {
        if showsPopups { hud.show(symbol, title, value, steps: steps, isSmall: isSmall) }
    }

    private func missing(_ action: TapAction) {
        show("exclamationmark.triangle.fill", "\(action.kind.label): choose which one in Settings")
    }
}
