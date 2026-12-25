// What an area can do: the list of actions for a slide and for a tap, with their settings.

import CoreGraphics
import Foundation

enum SlideKind: String, Codable, CaseIterable, Identifiable {
    case none, menu, clipboard, logins, volume, brightness, keyboardLight, playBar, scroll, scrollSideways, tabs, desktops, zoom, undo, arrows, keys, script

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "Nothing"
        case .menu: return "Option slider"
        case .clipboard: return "Paste something you copied"
        case .logins: return "Fill in a login"
        case .volume: return "Volume"
        case .brightness: return "Display brightness"
        case .keyboardLight: return "Keyboard brightness"
        case .playBar: return "Go through the play bar"
        case .scroll: return "Scroll"
        case .scrollSideways: return "Scroll sideways"
        case .tabs: return "Switch tabs"
        case .desktops: return "Switch desktops"
        case .zoom: return "Zoom"
        case .undo: return "Undo and redo"
        case .arrows: return "Arrow keys"
        case .keys: return "Your own keys"
        case .script: return "Your own code"
        }
    }

    var symbol: String {
        switch self {
        case .none: return "minus"
        case .menu: return "filemenu.and.selection"
        case .clipboard: return "list.clipboard"
        case .logins: return "key.fill"
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .keyboardLight: return "light.max"
        case .playBar: return "slider.horizontal.below.rectangle"
        case .scroll: return "arrow.up.arrow.down"
        case .scrollSideways: return "arrow.left.arrow.right"
        case .tabs: return "square.on.square"
        case .desktops: return "rectangle.split.3x1"
        case .zoom: return "plus.magnifyingglass"
        case .undo: return "arrow.uturn.backward"
        case .arrows: return "arrowkeys"
        case .keys: return "keyboard"
        case .script: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// What happens when you slide in the direction that's chosen in Settings.
    var upLabel: String {
        switch self {
        case .menu: return "Next option"
        case .clipboard: return "Older"
        case .logins: return "Next login"
        case .volume: return "Louder"
        case .brightness, .keyboardLight: return "Brighter"
        case .playBar: return "Ahead"
        case .scroll: return "Scroll up"
        case .scrollSideways: return "Scroll right"
        case .tabs: return "Next tab"
        case .desktops: return "Next desktop"
        case .zoom: return "Zoom in"
        case .undo: return "Redo"
        case .arrows: return "Right arrow"
        case .keys, .script, .none: return "Up"
        }
    }

    /// What happens the other way, for the actions that go in steps.
    var downLabel: String {
        switch self {
        case .tabs: return "Previous tab"
        case .desktops: return "Previous desktop"
        case .zoom: return "Zoom out"
        case .undo: return "Undo"
        case .arrows: return "Left arrow"
        default: return "Down"
        }
    }

    /// Whether it sets a level, which can snap to steps.
    var isLevel: Bool { self == .volume || self == .brightness || self == .keyboardLight }

    /// Whether it opens a popup to choose from. Holding still opens it too, and it does something
    /// when the finger lets go.
    var opensPopup: Bool { self == .menu || self == .clipboard || self == .logins }

    /// On the sides, down is the direction that goes ahead, because its list runs down.
    var goesDown: Bool { self == .logins }

    /// Millimeters for one step, for the actions that go in steps.
    var step: Double? {
        switch self {
        case .none, .menu, .clipboard, .logins, .volume, .brightness, .keyboardLight, .playBar, .scroll, .scrollSideways: return nil
        case .desktops: return 25
        case .arrows: return 8
        case .tabs, .zoom, .undo, .keys, .script: return 12
        }
    }
}

struct KeyPress: Codable, Equatable {
    var code: UInt16
    var flags: UInt64 = 0
    /// How it's shown, like "⌘K".
    var label: String

    func press() { Keys.press(code, CGEventFlags(rawValue: flags)) }
}

struct SlideAction: Codable, Equatable {
    var kind = SlideKind.none
    /// Up when you slide left or down, instead of right or up.
    var reversed = false
    /// How far it goes for the same slide.
    var speed = 1.0
    var upKey: KeyPress?
    var downKey: KeyPress?
    var script = Script()
    /// What's in the menu, for `.menu`.
    var options: [TapAction] = []
    var hasCancel = true
    /// Whether the popup has the names of the options below their icons.
    var hasNames = false
    /// How many steps a level or the play bar has. The trackpad clicks at each one.
    var steps = 16
    /// Volume and brightness only stop at a step.
    var snapsToSteps = true
    /// Of what's selected in its popup, if it's not the same as everywhere.
    var color: SelectionColor?

    func snapped(_ level: Double) -> Double { snapsToSteps ? (level * Double(steps)).rounded() / Double(steps) : level }
    static let allSteps = 4...40

    var menuItems: [TapAction] { options.filter { $0.kind != .none } }

    mutating func move(_ id: UUID, to index: Int) {
        guard let from = options.firstIndex(where: { $0.id == id }), options.indices.contains(index) else { return }
        options.insert(options.remove(at: from), at: index)
    }

    static let maxOptions = 8
    static let firstOptions = [TapAction(kind: .screenshot), TapAction(kind: .missionControl), TapAction(kind: .lockScreen)]
}

extension SlideAction {
    /// Settings from an older version keep working.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        kind = try saved.decode(SlideKind.self, forKey: .kind)
        reversed = try saved.decode(Bool.self, forKey: .reversed)
        speed = try saved.decode(Double.self, forKey: .speed)
        upKey = try saved.decodeIfPresent(KeyPress.self, forKey: .upKey)
        downKey = try saved.decodeIfPresent(KeyPress.self, forKey: .downKey)
        script = try saved.decode(Script.self, forKey: .script)
        options = try saved.decode([TapAction].self, forKey: .options)
        hasCancel = try saved.decode(Bool.self, forKey: .hasCancel)
        hasNames = try saved.decodeIfPresent(Bool.self, forKey: .hasNames) ?? false
        steps = try saved.decodeIfPresent(Int.self, forKey: .steps) ?? 16
        snapsToSteps = try saved.decodeIfPresent(Bool.self, forKey: .snapsToSteps) ?? true
        color = try saved.decodeIfPresent(SelectionColor.self, forKey: .color)
    }
}

enum Trigger: String, Codable, CaseIterable, Identifiable {
    case tapOrPress, press

    var id: String { rawValue }
    var label: String { self == .press ? "Press only" : "Tap or press" }
}

enum TapKind: String, Codable, CaseIterable, Identifiable {
    case none, app, shortcut, file, website, key, script
    case playPause, nextTrack, previousTrack, skipAhead, skipBack, mute
    case missionControl, showDesktop, lockScreen, screenshot, sleepDisplay

    static let open: [TapKind] = [.app, .shortcut, .file, .website, .key, .script]
    static let media: [TapKind] = [.playPause, .nextTrack, .previousTrack, .skipAhead, .skipBack, .mute]
    static let system: [TapKind] = [.missionControl, .showDesktop, .screenshot, .lockScreen, .sleepDisplay]

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "Nothing"
        case .app: return "Open an app"
        case .shortcut: return "Run a shortcut"
        case .file: return "Open a file or folder"
        case .website: return "Open a website"
        case .key: return "Press keys"
        case .script: return "Your own code"
        case .playPause: return "Play or pause"
        case .nextTrack: return "Next song"
        case .previousTrack: return "Previous song"
        case .skipAhead: return "Skip ahead"
        case .skipBack: return "Skip back"
        case .mute: return "Mute"
        case .missionControl: return "Mission Control"
        case .showDesktop: return "Show the desktop"
        case .lockScreen: return "Lock the screen"
        case .screenshot: return "Take a screenshot"
        case .sleepDisplay: return "Turn the display off"
        }
    }

    var symbol: String {
        switch self {
        case .none: return "minus"
        case .app: return "arrow.up.forward.app.fill"
        case .shortcut: return "square.stack.3d.up.fill"
        case .file: return "folder.fill"
        case .website: return "globe"
        case .key: return "keyboard"
        case .script: return "chevron.left.forwardslash.chevron.right"
        case .playPause: return "playpause.fill"
        case .nextTrack: return "forward.end.fill"
        case .previousTrack: return "backward.end.fill"
        case .skipAhead: return "goforward"
        case .skipBack: return "gobackward"
        case .mute: return "speaker.slash.fill"
        case .missionControl: return "rectangle.3.group"
        case .showDesktop: return "menubar.dock.rectangle"
        case .lockScreen: return "lock.fill"
        case .screenshot: return "camera.viewfinder"
        case .sleepDisplay: return "moon.fill"
        }
    }
}

struct TapAction: Codable, Equatable, Identifiable {
    var id = UUID()
    static let once = ".", twice = "..", thrice = "..."

    /// The taps that set it off: "." for a short one and "-" for a long one.
    var pattern = once
    var kind = TapKind.none
    /// The app or file (a path), the shortcut (its name) or the website.
    var target = ""
    var key: KeyPress?
    var seconds = 10
    var script = Script()

    static func label(_ pattern: String) -> String {
        switch pattern {
        case once: return "Tap"
        case twice: return "Double tap"
        case thrice: return "Triple tap"
        default: return pattern.map { $0 == "-" ? "long" : "short" }.joined(separator: ", ")
        }
    }

    /// What it's called on screen.
    var title: String {
        switch kind {
        case .app where !target.isEmpty: return URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
        case .app, .file: return target.isEmpty ? kind.label : FileManager.default.displayName(atPath: target)
        case .shortcut: return target.isEmpty ? kind.label : target
        case .website:
            let name = target.replacing(#/^\s*(https?://)?(www\.)?/#.ignoresCase(), with: "").replacing(#//\s*$/#, with: "")
            return name.isEmpty ? kind.label : name
        case .key: return key?.label ?? kind.label
        case .skipAhead: return "\(seconds) seconds ahead"
        case .skipBack: return "\(seconds) seconds back"
        case .script: return script.name.isEmpty ? kind.label : script.name
        default: return kind.label
        }
    }
}

/// Code of your own. It only runs as it was saved in Settings.
struct Script: Codable, Equatable {
    enum Language: String, Codable, CaseIterable, Identifiable {
        case shell, appleScript, javaScript

        var id: String { rawValue }
        var label: String {
            switch self {
            case .shell: return "Shell (zsh)"
            case .appleScript: return "AppleScript"
            case .javaScript: return "JavaScript"
            }
        }
    }

    var name = ""
    var language = Language.shell
    var code = ""

    var isEmpty: Bool { code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Runs it on a thread of its own. `done` gets what it printed, on the main thread.
    func run(_ environment: [String: String] = [:], done: @escaping (_ worked: Bool, _ output: String) -> Void) {
        switch language {
        case .shell: Command.run("/bin/zsh", ["-c", code], environment, done: done)
        case .appleScript: Command.run("/usr/bin/osascript", ["-e", code], environment, done: done)
        case .javaScript: Command.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", code], environment, done: done)
        }
    }
}

enum Command {
    static func run(_ tool: String, _ arguments: [String], _ environment: [String: String] = [:],
                    done: @escaping (_ worked: Bool, _ output: String) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        DispatchQueue.global(qos: .userInitiated).async {
            do { try process.run() } catch {
                DispatchQueue.main.async { done(false, error.localizedDescription) }
                return
            }
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            let worked = process.terminationStatus == 0
            DispatchQueue.main.async { done(worked, output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }
}
