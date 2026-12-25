// The part of the Settings page about the area that's selected: what a slide and each kind of tap
// do in it.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AreaSettings: View {
    @ObservedObject var edges: TrackpadEdges
    let place: Place
    @Binding var area: EdgeArea
    let select: (Place) -> Void

    private var edge: Edge? { if case .edge(let edge, _) = place { return edge } else { return nil } }

    var body: some View {
        if let edge {
            Section {
                SlideSettings(edge: edge, slide: $area.slide, logins: $edges.settings.logins, store: edges.logins, look: edges.settings.color,
                              colorsBars: edges.settings.colorsBars, areaColor: edges.settings.colors[place])
                    .environment(\.selectionColor, edges.settings.selectionColor(area.slide, at: place))
            } header: {
                HStack {
                    Text("\(edges.settings.label(place)): slide")
                    Spacer()
                    media(edge)
                    if edges.settings[edge].areas.count > 1 {
                        Button("Remove Area", role: .destructive, action: remove)
                    }
                }
            }
        }

        Section {
            ForEach($area.taps) { $tap in
                TapSettings(tap: $tap, isDouble: area.taps.filter { $0.pattern == tap.pattern }.count > 1, test: { edges.perform(tap) },
                            remove: area.taps.count > 1 ? { area.taps.removeAll { $0.id == tap.id } } : nil)
            }
            Picker("React to", selection: $area.trigger) {
                ForEach(Trigger.allCases) { Text($0.label).tag($0) }
            }
        } header: {
            HStack {
                Text("\(edges.settings.label(place)): tap")
                Spacer()
                Menu("Add") {
                    ForEach([TapAction.once, TapAction.twice, TapAction.thrice], id: \.self) { pattern in
                        Button(TapAction.label(pattern)) { area.taps.append(TapAction(pattern: pattern)) }
                            .disabled(area.taps.contains { $0.pattern == pattern })
                    }
                    Button("Your own pattern") { area.taps.append(TapAction(pattern: ".-")) }
                }
                .fixedSize()
            }
        } footer: {
            SectionNote("A press is pushing the trackpad down until it clicks. With a double tap or longer pattern in the same area, a single tap waits a moment to see if another one follows.")
        }
    }

    private func media(_ edge: Edge) -> some View {
        Menu("Set Up Media Controls") {
            Button("Previous and next song at the ends") { useMedia(edge, false) }
            Button("Skip 10 seconds at the ends") { useMedia(edge, true) }
        }
        .fixedSize()
        .help("Sets up this whole edge: buttons at both ends, and the play bar between them")
    }

    private func useMedia(_ edge: Edge, _ skipping: Bool) {
        edges.settings.useMediaControls(on: edge, skipping: skipping, edges.padSize)
        select(.edge(edge, 1))
    }

    private func remove() {
        guard case .edge(let edge, let index) = place else { return }
        // First the selection, so it never points past the last area.
        select(.edge(edge, max(0, index - 1)))
        edges.settings[edge].remove(index)
    }
}

private struct SlideSettings: View {
    let edge: Edge
    @Binding var slide: SlideAction
    @Binding var logins: LoginOptions
    let store: LoginStore
    /// The color for every area, for when this one gets its own.
    let look: SelectionColor
    let colorsBars: Bool
    let areaColor: Color?
    @Environment(\.selectionColor) private var selectionColor

    private var showsColor: Bool {
        slide.kind.opensPopup || colorsBars && (slide.kind.isLevel || [.playBar, .scroll, .scrollSideways, .desktops].contains(slide.kind))
    }

    var body: some View {
        Picker("Slide", selection: $slide.kind) {
            ForEach(SlideKind.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
        }
        .onChange(of: slide.kind) { if slide.kind == .menu, slide.options.isEmpty { slide.options = SlideAction.firstOptions } }
        if slide.kind == .menu { OptionSettings(slide: $slide) }
        if slide.kind == .logins { LoginSettings(store: store, options: $logins) }
        if slide.kind != .none {
            Picker(slide.kind.upLabel, selection: $slide.reversed) {
                Text(edge.isHorizontal ? "Slide right" : slide.kind.goesDown ? "Slide down" : "Slide up").tag(false)
                Text(edge.isHorizontal ? "Slide left" : slide.kind.goesDown ? "Slide up" : "Slide down").tag(true)
            }
            .pickerStyle(.segmented)
            LabeledContent("Speed") {
                Slider(value: $slide.speed, in: 0.25...3) { Text("Speed") } minimumValueLabel: { Image(systemName: "tortoise") } maximumValueLabel: { Image(systemName: "hare") }
                    .labelsHidden()
                    .frame(width: 220)
            }
        }
        if slide.kind.isLevel || slide.kind == .playBar {
            if slide.kind.isLevel { Toggle("Snap to the steps", isOn: $slide.snapsToSteps) }
            LabeledContent("Number of steps") {
                HStack {
                    Slider(value: Binding { Double(slide.steps) } set: { slide.steps = Int($0.rounded()) },
                           in: Double(SlideAction.allSteps.lowerBound)...Double(SlideAction.allSteps.upperBound))
                        .frame(width: 180)
                        .labelsHidden()
                    Text("\(slide.steps)").monospacedDigit().frame(width: 30, alignment: .trailing)
                }
            }
            StepBar(value: 0.5, steps: slide.steps, color: colorsBars ? selectionColor : nil).padding(.vertical, 4)
            if slide.kind == .volume || slide.kind == .brightness { SectionNote("macOS's own popup always has 16 steps.") }
        }
        if slide.kind == .keys {
            KeyRow(title: "Keys for up", key: $slide.upKey)
            KeyRow(title: "Keys for down", key: $slide.downKey)
        }
        if showsColor {
            Toggle("A selection color of its own", isOn: Binding { slide.color != nil } set: { slide.color = $0 ? look : nil })
            if let own = slide.color { ColorRow(title: "Selection color here", choice: Binding { own } set: { slide.color = $0 }, area: areaColor) }
        }
        if slide.kind == .script { ScriptRow(script: $slide.script, isSlide: true) }
        if slide.kind == .logins {
            SectionNote("Click in a username or password field, slide to a login and let go to fill it in, or move your finger out of the edge to cancel. You can add up to \(LoginStore.max). The passwords are encrypted, need Touch ID or your Mac's password, and never go through the clipboard.")
        }
        if slide.kind == .clipboard {
            SectionNote("Slide, or hold your finger still or pressed down, to go through the last \(ClipHistory.max) things you copied. Let go to paste the one that's selected, or move your finger out of the edge to cancel. They're only kept in memory, and what password managers mark as private is skipped. macOS may ask once if MacMod's can read the clipboard.")
        }
        if slide.kind == .menu {
            SectionNote("Slide, or hold your finger still or pressed down, and the popup opens at the bottom of the screen. Slide to an option and let go to use it. Moving your finger out of the edge cancels.")
        }
    }
}

struct TapSettings: View {
    /// Instead of the pattern, for an option of an option slider.
    var title: String?
    @Binding var tap: TapAction
    var isDouble = false
    var test: (() -> Void)?
    var remove: (() -> Void)?

    private var isOwnPattern: Bool { title == nil && ![TapAction.once, TapAction.twice, TapAction.thrice].contains(tap.pattern) }

    var body: some View {
        HStack {
            Picker(title ?? (isOwnPattern ? "Pattern" : TapAction.label(tap.pattern)), selection: $tap.kind) {
                Text(TapKind.none.label).tag(TapKind.none)
                group("Open and run", TapKind.open)
                group("Media", TapKind.media)
                group("Mac", TapKind.system)
            }
            if let remove {
                Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(title ?? TapAction.label(tap.pattern))")
            }
        }
        if isOwnPattern { PatternRow(pattern: $tap.pattern) }
        if isDouble { Label("This area already has this pattern, so only the first one works.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        details
        if let test, canTry { Button("Try It", action: test) }
    }

    private var canTry: Bool { TapKind.open.contains(tap.kind) && tap.kind != .key }

    private func group(_ title: String, _ kinds: [TapKind]) -> some View {
        Section(title) {
            ForEach(kinds) { Label($0.label, systemImage: $0.symbol).tag($0) }
        }
    }

    @ViewBuilder private var details: some View {
        switch tap.kind {
        case .app, .file:
            LabeledContent(tap.kind == .app ? "App" : "File or folder") {
                if !tap.target.isEmpty { Text(tap.title) }
                Button("Choose…", action: choose)
            }
        case .shortcut: ShortcutPicker(name: $tap.target)
        case .website: TextField("Website", text: $tap.target, prompt: Text("example.com"))
        case .key: KeyRow(title: "Keys", key: $tap.key)
        case .script: ScriptRow(script: $tap.script, isSlide: false)
        case .skipAhead, .skipBack:
            Stepper("\(tap.seconds) seconds", value: $tap.seconds, in: 1...600, step: tap.seconds < 5 ? 1 : 5)
        default: EmptyView()
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        if tap.kind == .app {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        } else {
            panel.canChooseDirectories = true
        }
        if panel.runModal() == .OK, let url = panel.url { tap.target = url.path }
    }
}

/// A pattern of your own, made of short and long taps.
private struct PatternRow: View {
    @Binding var pattern: String
    @Environment(\.selectionColor) private var selectionColor

    var body: some View {
        LabeledContent {
            Button("Short") { pattern += "." }.disabled(pattern.count >= 8)
            Button("Long") { pattern += "-" }.disabled(pattern.count >= 8)
            Button { pattern.removeLast() } label: { Image(systemName: "delete.left") }
                .disabled(pattern.count <= 1)
                .accessibilityLabel("Remove the last tap")
        } label: {
            HStack(spacing: 5) {
                ForEach(Array(pattern.enumerated()), id: \.offset) { _, beat in
                    Capsule().fill(selectionColor).frame(width: beat == "-" ? 24 : 9, height: 9)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(TapAction.label(pattern))
        }
    }
}

private struct ShortcutPicker: View {
    @Binding var name: String
    @State private var names: [String] = []

    var body: some View {
        Picker("Shortcut", selection: $name) {
            if name.isEmpty { Text("Choose…").tag("") }
            // One that was renamed or removed in the Shortcuts app still shows up.
            ForEach(names.contains(name) || name.isEmpty ? names : [name] + names, id: \.self) { Text($0).tag($0) }
        }
        .onAppear {
            Command.run("/usr/bin/shortcuts", ["list"]) { worked, output in
                if worked { names = Array(Set(output.split(separator: "\n").map(String.init))).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
            }
        }
    }
}

// MARK: Keys

private struct KeyRow: View {
    let title: String
    @Binding var key: KeyPress?
    @State private var monitor: Any?

    var body: some View {
        LabeledContent(title) {
            Button(monitor != nil ? "Press the keys…" : key?.label ?? "Record…") { monitor == nil ? record() : stop() }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            key = KeyPress(event)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension KeyPress {
    private static let names: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌅", 115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
        100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    init(_ event: NSEvent) {
        let modifiers: [(NSEvent.ModifierFlags, CGEventFlags, String)] = [
            (.control, .maskControl, "⌃"), (.option, .maskAlternate, "⌥"), (.shift, .maskShift, "⇧"), (.command, .maskCommand, "⌘"),
            // Set for the arrow and function keys, also without fn.
            (.function, .maskSecondaryFn, ""), (.numericPad, .maskNumericPad, ""),
        ]
        let held = modifiers.filter { event.modifierFlags.contains($0.0) }
        let name = Self.names[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)"
        self.init(code: event.keyCode, flags: held.reduce(0) { $0 | $1.1.rawValue }, label: held.map(\.2).joined() + name)
    }
}

// MARK: Your own code

private struct ScriptRow: View {
    @Binding var script: Script
    let isSlide: Bool
    @State private var edits = false

    var body: some View {
        LabeledContent("Code") {
            if !script.isEmpty { Text(script.name.isEmpty ? script.language.label : script.name).foregroundStyle(.secondary) }
            Button(script.isEmpty ? "Write…" : "Edit…") { edits = true }
        }
        .sheet(isPresented: $edits) { ScriptEditor(draft: script, isSlide: isSlide) { script = $0 } }
    }
}

struct ScriptEditor: View {
    @State var draft: Script
    let isSlide: Bool
    let save: (Script) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var result: (worked: Bool, output: String)?
    @State private var isRunning = false

    private var hint: String {
        guard isSlide else { return "This runs when you tap." }
        return "This runs for every step of the slide. " + (draft.language == .shell
            ? "$DIRECTION is up or down, and $STEPS is the number of steps."
            : draft.language == .appleScript
                ? "system attribute \"DIRECTION\" is up or down, and system attribute \"STEPS\" is the number of steps."
                : "After ObjC.import('stdlib'), $.getenv('DIRECTION') is up or down, and $.getenv('STEPS') is the number of steps.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Name", text: $draft.name, prompt: Text("Name"))
                Picker("Language", selection: $draft.language) {
                    ForEach(Script.Language.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            TextEditor(text: $draft.code)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                .frame(height: 220)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            SectionNote(hint)
            if let result {
                Label {
                    ScrollView { Text(result.output.isEmpty ? (result.worked ? "It worked." : "It didn't work.") : result.output).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 70)
                } icon: {
                    Image(systemName: result.worked ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(result.worked ? .green : .red)
                }
                .font(.callout)
            }
            HStack {
                Button(isRunning ? "Running…" : "Test") {
                    isRunning = true
                    draft.run(isSlide ? ["DIRECTION": "up", "STEPS": "1"] : [:]) { worked, output in
                        isRunning = false
                        result = (worked, output)
                    }
                }
                .disabled(isRunning || draft.isEmpty)
                Button("Copy Question for Claude", action: copyQuestion)
                    .help("Copies what Claude needs to know to write code that works here")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func copyQuestion() {
        let question = """
        Write a short \(draft.language.label) script for Trackpad Edges, a tool in MacMod's on my Mac. \(hint) \
        It runs without a window or Terminal, in my home folder, and should finish quickly. Give me only the code to paste.

        It should: 
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(question, forType: .string)
    }
}
