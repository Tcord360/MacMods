// Mac Colors as a MacMod's plug-in, and its Settings page.

import Cocoa
import SwiftUI

@MainActor
@objc(MMMacColorsTool)
final class MacColorsTool: NSObject, MacModPlugin {
    let toolID = "colors"
    let title = "Mac Colors"
    let symbol = "paintpalette"
    let blurb = "Your own accent, folder and text highlight color, in all of macOS."
    let canStopLive = true

    var colors = MacColors()

    func attach(host: MacModHost) { ModHost.host = host }
    func start() { colors.start() }
    func stop() { colors.stop() }

    var statusText: String { colors.statusText }
    var needsAttention: Bool { colors.hasOwnButtons && !EventTap.isAllowed }

    func buildMenu(_ menu: NSMenu) {
        colors.followSystemSettings()
        menu.addItem(ModMenu.disabled(colors.statusText))
        guard colors.hasOwnColor else { return }
        menu.addItem(.separator())
        menu.addItem(ModMenu.item("Use macOS's Own Colors", target: self, action: #selector(reset)))
    }

    @objc private func reset() { colors.chooseForAll(nil) }

    func makeSettingsController() -> NSViewController {
        colors.followSystemSettings()
        return NSHostingController(rootView: MacColorsSettingsView(colors: colors))
    }
}

struct MacColorsSettingsView: View {
    @ObservedObject var colors: MacColors
    var height: CGFloat = 500
    @State var advanced = false
    @State private var forAll = Color(nsColor: RGB("#30B0C7")!.nsColor)

    /// Ready-made colors for what can have any color.
    private static let ready: [(name: String, hex: String)] = [
        ("Red", "#FF3B30"), ("Orange", "#FF9500"), ("Yellow", "#FFCC00"), ("Green", "#34C759"), ("Mint", "#00C7BE"),
        ("Teal", "#30B0C7"), ("Blue", "#007AFF"), ("Indigo", "#5856D6"), ("Purple", "#AF52DE"), ("Pink", "#FF2D55"),
        ("Brown", "#A2845E"), ("Gray", "#8E8E93"),
    ]

    var body: some View {
        Form {
            Section {
                HStack {
                    ColorPicker("One color for everything", selection: Binding(
                        get: { forAll },
                        set: { color in
                            forAll = color
                            if let rgb = RGB(NSColor(color)) { colors.chooseForAll(rgb, soon: true) }
                        }), supportsOpacity: false)
                    Button("Use macOS's Own") { colors.chooseForAll(nil) }
                        .disabled(!colors.hasOwnColor)
                }
            } footer: {
                SectionNote("The colors stay when MacMod's isn't open. Turn this tool off to get back the ones you had before.")
            }

            Section {
                header(.accent)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 2) {
                        macDot(.accent)
                        ForEach(Accent.standard) { dot(.accent, $0.name, $0.rgb, isChosen: colors.accent == $0) }
                    }
                    HStack(spacing: 2) {
                        ForEach(Accent.hardware) { dot(.accent, $0.name, $0.rgb, isChosen: colors.accent == $0) }
                        own(.accent)
                    }
                }
                if let note = accentNote { SectionNote(note) }
            } footer: {
                SectionNote("Buttons, switches, menus and selected items. macOS can't show just any color here, so your own color becomes the closest of these \(Accent.all.count).")
            }

            Section {
                header(.folder)
                if colors.isAvailable(.folder) { anyColor(.folder) }
            } footer: {
                SectionNote(colors.isAvailable(.folder)
                            ? "Any color works. Folders with a tag or an icon of their own keep that. If your app icons are tinted, they get this color too."
                            : "Colored folders need macOS 26 or later.")
            }

            Section {
                header(.highlight)
                anyColor(.highlight)
            } footer: {
                SectionNote("Any color works. macOS makes it lighter, or darker in dark mode, so you can still read the text. Some apps use their own color.")
            }

            Section {
                HStack {
                    Text("MacMod's")
                    Spacer()
                    macModsSample
                }
                HStack(spacing: 2) {
                    dot("Your Mac's accent color", Self.rainbow, symbol: "apple.logo", isChosen: colors.macMods == ModColor.mac) {
                        colors.chooseForMacMods(ModColor.mac)
                    }
                    ForEach(ModColor.ready, id: \.name) { ready in
                        dot(ready.name.capitalized, AnyShapeStyle(Color(nsColor: ready.color)), isChosen: colors.macMods == ready.name) {
                            colors.chooseForMacMods(ready.name)
                        }
                    }
                    ownForMacMods
                }
            } footer: {
                SectionNote("What's selected in MacMod's itself. macOS draws the menu, switches and buttons and only has 8 colors for those, so they get the closest one.")
            }

            Section {
                DisclosureGroup("Advanced", isExpanded: $advanced) {
                    if colors.hasOwnButtons { AccessibilityNotice(reason: "Needed to find the window buttons") }
                    HStack(spacing: 14) {
                        Text("Window buttons").fixedSize()
                        Spacer()
                        ForEach(WindowButton.allCases) { button in
                            HStack(spacing: 4) {
                                Text(button.title).foregroundStyle(.secondary).fixedSize()
                                ownPicker(Binding(
                                    get: { Color(nsColor: colors.color(button)?.nsColor ?? Self.usual(button)) },
                                    set: { color in
                                        guard let rgb = RGB(NSColor(color)), rgb.isClose(to: colors.color(button) ?? RGB(Self.usual(button))!) == false else { return }
                                        colors.choose(rgb, for: button)
                                    }))
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Use macOS's Own Buttons") { for button in WindowButton.allCases { colors.choose(nil, for: button) } }
                            .disabled(!colors.hasOwnButtons)
                    }
                    SectionNote("The red, yellow and green buttons of the window you're working in, in any color, also with Graphite. macOS can't change them, so MacMod's draws over them: they only have your colors while it's open, and can lag a little while you drag a window.")
                    SectionNote("Toggles and sliders have no color of their own in macOS: they follow the accent color.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: height)
    }

    /// The accent color that's really used, when that isn't simply the chosen one.
    private var accentNote: String? {
        guard let chosen = colors.color(.accent), let accent = colors.accent else { return nil }
        var parts: [String] = []
        if chosen != accent.rgb { parts.append("The closest to your own color is \(accent.name).") }
        if !accent.isStandard {
            let now = Accent.closest(to: accent.rgb, in: Accent.standard)
            parts.append("Apps show \(accent.name) after you quit and reopen them, or log out and in. Until then they use \(now.name.lowercased()).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func usual(_ button: WindowButton) -> NSColor {
        switch button {
        case .close: return RGB("#FF5F57")!.nsColor
        case .minimize: return RGB("#FEBC2E")!.nsColor
        case .zoom: return RGB("#28C840")!.nsColor
        }
    }

    // MARK: MacMod's own color

    private var macModsColor: NSColor { ModColor.color(colors.macMods) ?? .controlAccentColor }

    private var macModsSample: some View {
        Text(colors.macMods == ModColor.mac ? "Your Mac's accent color" : colors.macMods.hasPrefix("#") ? "Your own color" : colors.macMods.capitalized)
            .foregroundStyle(Color(nsColor: ModColor.readable(on: macModsColor)))
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Color(nsColor: macModsColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.12)))
    }

    private var ownForMacMods: some View {
        ownPicker(Binding(get: { Color(nsColor: macModsColor) }, set: { color in
            guard let rgb = RGB(NSColor(color)), RGB(macModsColor)?.isClose(to: rgb) != true else { return }
            colors.chooseForMacMods(rgb.hex)
        }))
    }

    // MARK: Parts

    private static let rainbow = AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))

    private func header(_ kind: ColorKind) -> some View {
        HStack {
            Text(kind.title)
            Spacer()
            sample(kind)
        }
    }

    @ViewBuilder private func sample(_ kind: ColorKind) -> some View {
        if let color = colors.color(kind), colors.isAvailable(kind) {
            switch kind {
            case .accent:
                let accent = Accent.closest(to: color)
                Text(accent.name)
                    .foregroundStyle(Color(nsColor: ModColor.readable(on: accent.rgb.nsColor)))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: accent.rgb.nsColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            case .folder:
                Image(systemName: "folder.fill").font(.system(size: 22)).foregroundStyle(Color(nsColor: color.nsColor))
            case .highlight:
                Text("Selected text")
                    .foregroundStyle(.black)
                    .padding(.horizontal, 3)
                    .background(Color(nsColor: NSColor.white.blended(withFraction: 0.3, of: color.nsColor) ?? color.nsColor))
            }
        } else {
            Text("macOS's own").foregroundStyle(.secondary)
        }
    }

    private func anyColor(_ kind: ColorKind) -> some View {
        HStack(spacing: 2) {
            macDot(kind)
            ForEach(Self.ready, id: \.hex) { dot(kind, $0.name, RGB($0.hex)!, isChosen: colors.choice(kind) == $0.hex) }
            own(kind)
        }
    }

    private func own(_ kind: ColorKind) -> some View {
        ownPicker(Binding(
            get: { Color(nsColor: colors.color(kind)?.nsColor ?? .controlAccentColor) },
            set: { color in
                // The color panel, while it's open, also reports the ready-made color that was just clicked.
                guard let rgb = RGB(NSColor(color)), colors.color(kind)?.isClose(to: rgb) != true else { return }
                colors.choose(rgb, for: kind, soon: true)
            }))
    }

    private func ownPicker(_ color: Binding<Color>) -> some View {
        ColorPicker("Your own color", selection: color, supportsOpacity: false)
            .labelsHidden()
            .help("Your own color")
            .padding(.leading, 6)
    }

    private func macDot(_ kind: ColorKind) -> some View {
        dot("macOS's own", Self.rainbow, symbol: "apple.logo", isChosen: colors.color(kind) == nil) { colors.choose(nil, for: kind) }
    }

    private func dot(_ kind: ColorKind, _ name: String, _ color: RGB, isChosen: Bool) -> some View {
        dot(name, AnyShapeStyle(Color(nsColor: color.nsColor)), isChosen: isChosen) { colors.choose(color, for: kind) }
    }

    private func dot(_ name: String, _ fill: AnyShapeStyle, symbol: String? = nil, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            Circle().fill(fill)
                .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                .overlay {
                    if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
                }
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay { if isChosen { Circle().strokeBorder(.primary, lineWidth: 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
