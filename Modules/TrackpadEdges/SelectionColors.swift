// The color of what's selected, in the popups and on the Settings page.

import AppKit
import SwiftUI

/// Saved as one word: "mac" for the Mac's accent color, "macmods" for the one that's chosen for all
/// of MacMod's, "area" for the color of the area, the name of one of the ready-made ones, or your
/// own as #RRGGBB.
struct SelectionColor: Codable, Equatable, Hashable {
    var name: String

    init(_ name: String) { self.name = name }
    init(from decoder: Decoder) throws { name = try decoder.singleValueContainer().decode(String.self) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }

    static let mac = SelectionColor("mac")
    static let shared = SelectionColor("macmods")
    /// Where MacMod's keeps the one for everything, in its own settings.
    static let sharedKey = "selectionColor"
    static let area = SelectionColor("area")

    static let ready: [(name: String, color: Color)] = [
        ("red", .red), ("orange", .orange), ("yellow", .yellow), ("green", .green), ("teal", .teal),
        ("indigo", .indigo), ("purple", .purple), ("pink", .pink), ("gray", .gray), ("white", .white),
    ]

    var label: String {
        switch self {
        case .mac: return "Your Mac's accent color"
        case .shared: return "Same as all of MacMod's"
        case .area: return "The color of the area"
        default: return name.hasPrefix("#") ? "Your own color" : name.capitalized
        }
    }

    /// `area`: the color of the area it's for.
    func color(_ area: Color?) -> Color {
        if self == .area, let area { return area }
        if self == .shared || self == .area {
            let all = SelectionColor(UserDefaults.standard.string(forKey: Self.sharedKey) ?? Self.mac.name)
            return all == .shared || all == .area ? .accentColor : all.color(nil)
        }
        if let ready = Self.ready.first(where: { $0.name == name }) { return ready.color }
        guard name.hasPrefix("#"), let value = UInt32(name.dropFirst(), radix: 16) else { return .accentColor }
        func part(_ shift: UInt32) -> Double { Double((value >> shift) & 255) / 255 }
        return Color(.sRGB, red: part(16), green: part(8), blue: part(0))
    }

    /// Your own color.
    static func own(_ color: Color) -> SelectionColor {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return .mac }
        func part(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return SelectionColor(String(format: "#%02X%02X%02X", part(rgb.redComponent), part(rgb.greenComponent), part(rgb.blueComponent)))
    }
}

extension Color {
    /// White or black, whichever can be read on this color. White gets the benefit of the doubt.
    var readable: Color {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return .white }
        func linear(_ part: CGFloat) -> Double {
            let part = Double(part)
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        let light: Double = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        // Below this, white has a contrast of at least 3 to 1.
        return light <= 0.3 ? .white : .black
    }
}

private struct SelectionColorKey: EnvironmentKey {
    static let defaultValue = Color.accentColor
}

extension EnvironmentValues {
    var selectionColor: Color {
        get { self[SelectionColorKey.self] }
        set { self[SelectionColorKey.self] = newValue }
    }
}

extension EdgeSettings {
    /// What's selected in the popup of a slide, or on the Settings page of an area.
    func selectionColor(_ slide: SlideAction?, at place: Place?) -> Color {
        (slide?.color ?? color).color(place.flatMap { self[$0].isOff ? nil : colors[$0] })
    }
}

/// The colors to choose from, as a row of dots.
struct ColorRow: View {
    let title: String
    @Binding var choice: SelectionColor
    /// The color of the area that's open in Settings.
    let area: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text(choice.label).foregroundStyle(.secondary)
            }
            HStack(spacing: 9) {
                dot(.shared, AnyShapeStyle(SelectionColor.shared.color(nil)), symbol: "wrench.and.screwdriver.fill", on: SelectionColor.shared.color(nil).readable)
                dot(.area, AnyShapeStyle(AngularGradient(colors: [.blue, .green, .yellow, .orange, .pink, .blue], center: .center)), symbol: "rectangle.inset.filled")
                Divider().frame(height: 18)
                ForEach(SelectionColor.ready, id: \.name) { dot(SelectionColor($0.name), AnyShapeStyle($0.color)) }
                Divider().frame(height: 18)
                ColorPicker("Your own color", selection: Binding { choice.color(area) } set: { choice = .own($0) }, supportsOpacity: false)
                    .labelsHidden()
                    .help("Your own color")
            }
        }
    }

    private func dot(_ color: SelectionColor, _ fill: AnyShapeStyle, symbol: String? = nil, on symbolColor: Color = .white) -> some View {
        Button { choice = color } label: {
            Circle().fill(fill)
                .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                .overlay { if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(symbolColor) } }
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay { if choice == color { Circle().strokeBorder(.primary, lineWidth: 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(color.label)
        .accessibilityLabel(color.label)
        .accessibilityAddTraits(choice == color ? .isSelected : [])
    }
}
