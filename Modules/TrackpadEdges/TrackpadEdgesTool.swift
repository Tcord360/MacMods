// Trackpad Edges as a MacMod's plug-in, and its Settings page.

import Cocoa
import SwiftUI

@MainActor
@objc(MMTrackpadEdgesTool)
final class TrackpadEdgesTool: NSObject, MacModPlugin {
    let toolID = "trackpad"
    let title = "Trackpad Edges"
    let symbol = "rectangle.inset.filled"
    let blurb = "Makes the edges and corners of the trackpad sliders and buttons, for volume, brightness, apps, shortcuts and more."
    let canStopLive = true

    var edges = TrackpadEdges()

    func attach(host: MacModHost) { ModHost.host = host }
    func start() { edges.start() }
    func stop() { edges.stop() }

    var statusText: String { edges.statusText }
    var needsAttention: Bool { !EventTap.isAllowed }

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(statusText))
        menu.addItem(.separator())
        for (edge, area) in Edge.allCases.flatMap({ edge in edges.settings[edge].areas.map { (edge, $0) } }) where area.slide.kind != .none {
            menu.addItem(ModMenu.disabled("\(edge.label): \(area.slide.kind.label)"))
        }
    }

    func makeSettingsController() -> NSViewController {
        NSHostingController(rootView: TrackpadSettingsView(edges: edges))
    }

    func settingsWindowWillClose() { edges.isEditing = false }
}

struct TrackpadSettingsView: View {
    @ObservedObject var edges: TrackpadEdges
    @State var selection = Place.edge(.top, 0)
    var height = 720.0
    /// Only to follow it when it changes.
    @AppStorage(SelectionColor.sharedKey) private var sharedColor = SelectionColor.mac.name

    private var pad: CGSize { edges.padSize }

    var body: some View {
        // The trackpad stays in sight while the settings of an area scroll.
        VStack(spacing: 0) {
            PadEditor(edges: edges, selection: $selection).padding(.top, 16)
            VStack(alignment: .leading, spacing: 6) {
                depth
                Toggle("Only when my finger lands on the very edge of the trackpad", isOn: $edges.settings.onlyAtBorder)
                    .help("Your finger has to be partly over the metal border when it lands. After that it can move further in.")
            }
            .frame(width: PadEditor.width, alignment: .leading)
            .padding(.vertical, 6)
            form
        }
        .frame(width: 540, height: height)
        .tint(color)
        .environment(\.selectionColor, color)
        .onAppear {
            edges.isEditing = true
            // Otherwise the first number field takes the keyboard.
            DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
        .onDisappear { edges.isEditing = false }
    }

    private var color: Color {
        _ = sharedColor
        return edges.settings.selectionColor(nil, at: selection)
    }

    private var form: some View {
        Form {
            if !EventTap.isAllowed {
                Section {
                    AccessibilityNotice(reason: "Needed to press keys, and to keep clicks in an area from reaching the app")
                }
            }

            AreaSettings(edges: edges, place: selection, area: area) { selection = $0 }

            if case .edge(let edge, let index) = selection {
                Section {
                    sizes(edge, index)
                } header: {
                    Text("Size")
                } footer: {
                    SectionNote("An edge can have up to 8 areas at the top and bottom and 4 on the sides. With Snap to grid on, their lines go in steps of half a centimeter; hold ⌘ to place one exactly.")
                }
            }

            ShapeSection(edges: edges)

            Section {
                Toggle("Use the color of the area for what's selected", isOn: Binding { edges.settings.color == .area } set: { edges.settings.color = $0 ? .area : .shared })
                Toggle("Color the bars in the popups too", isOn: $edges.settings.colorsBars)
            } header: {
                Text("Color")
            } footer: {
                SectionNote("The areas have their colors in the picture above. Otherwise it's the same color as in all of MacMod's. An area with a popup to choose from can also have a color of its own.")
            }

            Section("Feel") {
                Toggle("Clicks in the trackpad", isOn: $edges.settings.haptics.isOn)
                if edges.settings.haptics.isOn {
                    Picker("Strength", selection: $edges.settings.haptics.strength) {
                        ForEach(HapticSettings.Strength.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: edges.settings.haptics.strength) { edges.tryHaptics() }
                    Toggle("When you tap", isOn: $edges.settings.haptics.onTaps)
                    Toggle("While you slide", isOn: $edges.settings.haptics.onSlides)
                    if edges.settings.haptics.onSlides {
                        SizeRow(title: "Distance between clicks when scrolling", range: 2...15, millimeters: $edges.settings.haptics.spacing)
                    }
                }
            }

            Section {
                Toggle("Stop when your finger leaves the edge area", isOn: $edges.settings.stopsOutside)
                Toggle("Show a popup at the bottom of the screen", isOn: $edges.settings.showsOnScreen)
                Toggle("Hide the play bar and skip popups in the app that's playing", isOn: $edges.settings.hidesForPlayer)
                    .disabled(!edges.settings.showsOnScreen)
                Toggle("Use macOS's own popup for volume and brightness", isOn: $edges.settings.usesNativePopups)
                Button("Go Back to the Standard Layout") {
                    edges.settings = EdgeSettings()
                    selection = .edge(.top, 0)
                }
            } header: {
                Text("General")
            } footer: {
                SectionNote("macOS decides where its own popup shows. An area only reacts to one finger that lands in it, never to one that moves into it or while you're dragging something. A slide with a list to choose from always cancels when your finger leaves the area. Pointing, scrolling and resting a second finger on the trackpad keep working as usual.")
            }
        }
        .formStyle(.grouped)
    }

    private var area: Binding<EdgeArea> {
        Binding { edges.settings[selection] } set: { edges.settings[selection] = $0 }
    }

    // MARK: Sizes

    /// Right below the trackpad, so you see the areas grow.
    @ViewBuilder private var depth: some View {
        if case .edge(let edge, _) = selection {
            SizeRow(title: edges.settings.sameDepth ? "How far in from the edges" : "How far in from the \(edge.rawValue)", range: EdgeSettings.depths,
                    millimeters: Binding { edges.settings[edge].depth } set: { edges.settings.setDepth($0, for: edge) })
        } else {
            SizeRow(title: "Size of the corners", range: EdgeSettings.cornerSizes, millimeters: $edges.settings.cornerSize)
        }
    }

    @ViewBuilder private func sizes(_ edge: Edge, _ index: Int) -> some View {
        Toggle("Every edge as far in as this one", isOn: Binding { edges.settings.sameDepth } set: {
            edges.settings.sameDepth = $0
            if $0 { edges.settings.setDepth(edges.settings[edge].depth, for: edge) }
        })
        if edges.settings[edge].areas.count > 1 {
            let own = edges.settings[edge].range(index)
            SizeRow(title: "Length of this area", range: edges.settings.lengths(index, of: edge, pad),
                    millimeters: Binding { (own.upperBound - own.lowerBound) * edges.settings.span(edge, pad).length }
                        set: { edges.settings.setLength($0, of: index, on: edge, pad) })
        }
    }
}

/// A size as a slider and as a number in centimeters.
private struct SizeRow: View {
    let title: String
    let range: ClosedRange<Double>
    @Binding var millimeters: Double

    private var centimeters: Binding<Double> {
        Binding { (millimeters * 10).rounded() / 100 } set: { millimeters = min(range.upperBound, max(range.lowerBound, $0 * 10)) }
    }

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $millimeters, in: range).frame(width: 150).labelsHidden()
                TextField(title, value: centimeters, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 50)
                Text("cm").foregroundStyle(.secondary)
            }
        }
    }
}
