// The color of what's selected in all of MacMod's. It's chosen on the page of the Mac Colors tool.
//
// macOS lets every app have its own accent color, but only one of the eight in System Settings. MacMod's
// takes the closest one, which colors its menu, switches, buttons and the pages of the tools. What
// MacMod's draws itself gets the exact color (see ModColor).

import SwiftUI

/// The accent colors of macOS, as it saves them.
enum MacAccent: Int, CaseIterable {
    case graphite = -1, red, orange, yellow, green, blue, purple, pink

    var label: String { self == .graphite ? "gray" : "\(self)" }

    /// The color of selected text that goes with it.
    var highlight: String {
        switch self {
        case .graphite: return "0.847059 0.847059 0.862745 Graphite"
        case .red: return "1.000000 0.733333 0.721569 Red"
        case .orange: return "1.000000 0.874510 0.701961 Orange"
        case .yellow: return "1.000000 0.937255 0.690196 Yellow"
        case .green: return "0.752941 0.964706 0.678431 Green"
        case .blue: return "0.698039 0.843137 1.000000 Blue"
        case .purple: return "0.968627 0.831373 1.000000 Purple"
        case .pink: return "1.000000 0.749020 0.823529 Pink"
        }
    }

    /// The closest one to a color, by its hue. Teal goes to green and indigo to purple, not to blue.
    init(closestTo color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB), rgb.saturationComponent >= 0.2, rgb.brightnessComponent >= 0.15 else {
            self = .graphite
            return
        }
        switch rgb.hueComponent * 360 {
        case ..<12: self = .red
        case ..<43: self = .orange
        case ..<68: self = .yellow
        case ..<195: self = .green
        case ..<230: self = .blue
        case ..<305: self = .purple
        case ..<340: self = .pink
        default: self = .red
        }
    }
}

@MainActor
final class SelectionColors: NSObject, ObservableObject {
    static let shared = SelectionColors()

    private let defaults: UserDefaults

    /// As ModColor saves it.
    @Published var choice: String {
        didSet {
            guard choice != oldValue else { return }
            defaults.set(choice, forKey: ModColor.key)
            apply()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        choice = defaults.string(forKey: ModColor.key) ?? ModColor.mac
        super.init()
        // Mac Colors saves the choice there.
        defaults.addObserver(self, forKeyPath: ModColor.key, options: [], context: nil)
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        // Right away on the main thread, where the choice is made, so that MacMod's has its color before Mac Colors goes on.
        guard Thread.isMainThread else { return DispatchQueue.main.async { MainActor.assumeIsolated { self.read() } } }
        MainActor.assumeIsolated { read() }
    }

    private func read() {
        let saved = defaults.string(forKey: ModColor.key) ?? ModColor.mac
        if saved != choice { choice = saved }
    }

    /// The accent color for what macOS draws. Nil leaves the Mac's own.
    var accent: MacAccent? {
        switch choice {
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "blue": return .blue
        case "purple": return .purple
        case "pink": return .pink
        case "gray": return .graphite
        default: return ModColor.color(choice).map(MacAccent.init(closestTo:))
        }
    }

    /// Whether macOS has this very color, so that everything is the same.
    var isExact: Bool { accent == nil || choice == "gray" || choice == accent?.label }

    /// The color for MacMod's own pages when macOS doesn't have it. Nil when it does, and for a color
    /// that's too light or too dark to see on a page.
    var tint: Color? {
        guard !isExact, let color = ModColor.color(choice), (0.03...0.75).contains(ModColor.luminance(color)) else { return nil }
        return Color(nsColor: color)
    }

    /// The color of a selection on MacMod's own pages.
    var onPage: Color { tint ?? .accentColor }

    /// Gives MacMod's its accent color. Its windows and menus follow right away.
    func apply() {
        let wanted = accent
        guard savedAccent != wanted?.rawValue else { return }
        if let wanted {
            defaults.set(wanted.rawValue, forKey: "AppleAccentColor")
            defaults.set(wanted.highlight, forKey: "AppleHighlightColor")
        } else {
            for key in ["AppleAccentColor", "AppleHighlightColor"] { defaults.removeObject(forKey: key) }
        }
        // What System Settings sends as well. Other apps read their own color again, which hasn't changed.
        for name in ["AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged"] {
            DistributedNotificationCenter.default().postNotificationName(.init(name), object: nil, userInfo: nil, deliverImmediately: true)
        }
    }

    /// The one in MacMod's own settings, not the Mac's, which `defaults` falls back to.
    private var savedAccent: Int? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return defaults.persistentDomain(forName: id)?["AppleAccentColor"] as? Int
    }
}

/// Colors a page of MacMod's own.
private struct SelectionTint: ViewModifier {
    @ObservedObject private var colors = SelectionColors.shared

    func body(content: Content) -> some View {
        content.tint(colors.tint)
    }
}

/// Dark text on a prominent button when white can't be read on its color.
private struct ReadableOnSelection: ViewModifier {
    @ObservedObject private var colors = SelectionColors.shared
    @Environment(\.controlActiveState) private var active

    func body(content: Content) -> some View {
        // A button in a window that isn't in front has no color.
        if active != .inactive, colors.choice != ModColor.mac, ModColor.readable(on: NSColor(colors.onPage)) == .black {
            content.foregroundStyle(.black)
        } else {
            content
        }
    }
}

extension View {
    func selectionTint() -> some View { modifier(SelectionTint()) }
    func readableOnSelection() -> some View { modifier(ReadableOnSelection()) }
}
