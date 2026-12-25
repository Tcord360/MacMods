// The three colors as macOS saves them for all apps, and telling the apps that they changed.
//
// - Highlighted text takes any color. macOS mixes it with white (or black) so that text stays readable.
// - Folders take any color on macOS 26 and later: the "Folder color" of System Settings › Appearance.
// - The accent color can't be just any color: apps have the colors built in. There are 8 in System
//   Settings, and 9 more that came with colored iMacs and the MacBook Neo, which any Mac can show.

import AppKit

enum ColorKind: String, CaseIterable, Identifiable {
    case accent, folder, highlight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accent: return "Accent"
        case .folder: return "Folders"
        case .highlight: return "Highlighted text"
        }
    }

    /// The global settings that macOS keeps it in.
    var keys: [String] {
        switch self {
        case .accent: return ["AppleAccentColor", "AppleAquaColorVariant", "NSColorSimulateHardwareAccent", "NSColorSimulatedHardwareEnclosureNumber"]
        case .folder: return ["AppleIconAppearanceTintColor", "AppleIconAppearanceCustomTintColor"]
        case .highlight: return ["AppleHighlightColor"]
        }
    }
}

/// A color as red, green and blue from 0 to 1, saved as #RRGGBB.
struct RGB: Equatable {
    var red, green, blue: Double

    init?(_ hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        red = Double((value >> 16) & 255) / 255
        green = Double((value >> 8) & 255) / 255
        blue = Double(value & 255) / 255
    }

    init?(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func part(_ value: CGFloat) -> Double { min(1, max(0, Double(value))) }
        red = part(rgb.redComponent)
        green = part(rgb.greenComponent)
        blue = part(rgb.blueComponent)
    }

    var hex: String {
        func part(_ value: Double) -> Int { Int((value * 255).rounded()) }
        return String(format: "#%02X%02X%02X", part(red), part(green), part(blue))
    }

    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    /// As macOS writes it in its settings.
    var numbers: String { String(format: "%.6f %.6f %.6f", red, green, blue) }

    func isClose(to other: RGB) -> Bool {
        abs(red - other.red) < 0.015 && abs(green - other.green) < 0.015 && abs(blue - other.blue) < 0.015
    }

    /// The color in OKLab, where distances are about what the eye sees.
    var lab: (l: Double, a: Double, b: Double) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let r = linear(red), g = linear(green), b = linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }
}

/// An accent color that macOS has built in.
struct Accent: Equatable, Identifiable {
    enum Source: Equatable {
        /// One of the 8 in System Settings, by its number there.
        case standard(Int)
        /// The color of a Mac that came in colors, by the number of its case.
        case hardware(Int)
    }

    let name: String
    let hex: String
    let source: Source

    var id: String { hex }
    var rgb: RGB { RGB(hex)! }
    var isStandard: Bool { if case .standard = source { return true } else { return false } }

    static let standard: [Accent] = [
        Accent(name: "Red", hex: "#E0383E", source: .standard(0)),
        Accent(name: "Orange", hex: "#F7821B", source: .standard(1)),
        Accent(name: "Yellow", hex: "#FFC726", source: .standard(2)),
        Accent(name: "Green", hex: "#62BA46", source: .standard(3)),
        Accent(name: "Blue", hex: "#007AFF", source: .standard(4)),
        Accent(name: "Purple", hex: "#953D96", source: .standard(5)),
        Accent(name: "Pink", hex: "#F74F9E", source: .standard(6)),
        Accent(name: "Graphite", hex: "#989898", source: .standard(-1)),
    ]

    private static let iMac: [Accent] = [
        Accent(name: "Gold", hex: "#E3A024", source: .hardware(3)),
        Accent(name: "Teal", hex: "#2E676B", source: .hardware(4)),
        Accent(name: "Slate", hex: "#3D637D", source: .hardware(5)),
        Accent(name: "Crimson", hex: "#CC3338", source: .hardware(6)),
        Accent(name: "Navy", hex: "#484D7C", source: .hardware(7)),
        Accent(name: "Rust", hex: "#BD542D", source: .hardware(8)),
    ]

    private static let macBookNeo: [Accent] = [
        Accent(name: "Lavender", hex: "#98A8D9", source: .hardware(15)),
        Accent(name: "Citrus", hex: "#B5D65A", source: .hardware(16)),
        Accent(name: "Blush", hex: "#FF7F99", source: .hardware(17)),
    ]

    /// The ones that this macOS knows.
    static let hardware: [Accent] = {
        let hasNeo = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 26, minorVersion: 3, patchVersion: 1))
        return iMac + (hasNeo ? macBookNeo : [])
    }()

    static var all: [Accent] { standard + hardware }

    /// The closest one to a color. Its hue counts the most, then how colorful it is.
    static func closest(to color: RGB, in accents: [Accent] = all) -> Accent {
        let lab = color.lab
        let chroma = hypot(lab.a, lab.b)
        if chroma < 0.03 { return standard.last! }
        func distance(_ accent: Accent) -> Double {
            let other = accent.rgb.lab
            let hue = 2 * sin((atan2(lab.b, lab.a) - atan2(other.b, other.a)) / 2)
            return pow(0.3 * (lab.l - other.l), 2) + pow(0.6 * (chroma - hypot(other.a, other.b)), 2) + pow(0.15 * hue, 2)
        }
        return accents.min { distance($0) < distance($1) }!
    }

    /// What macOS saves for it. A key that's missing here has to be missing there too.
    var settings: [String: Any] {
        switch source {
        case .standard(let number): return ["AppleAccentColor": number, "AppleAquaColorVariant": number == -1 ? 6 : 1]
        case .hardware(let number): return ["AppleAquaColorVariant": 1, "NSColorSimulateHardwareAccent": true, "NSColorSimulatedHardwareEnclosureNumber": number]
        }
    }
}

/// The settings that all apps share. Read past MacMod's own, which can have an accent color of its own.
enum GlobalSettings {
    static func read(_ keys: [String]) -> [String: Any] {
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        var values: [String: Any] = [:]
        for key in keys {
            values[key] = CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        return values
    }

    /// Removes the keys that have no value.
    static func write(_ values: [String: Any], keys: [String]) {
        for key in keys {
            CFPreferencesSetValue(key as CFString, values[key] as CFPropertyList?, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

@MainActor
enum SystemColors {
    /// What System Settings sends after changing the accent or highlight color. Open apps follow right away.
    static func tellApps() {
        for name in ["AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged"] {
            DistributedNotificationCenter.default().postNotificationName(.init(name), object: nil, userInfo: nil, deliverImmediately: true)
        }
    }

    /// How System Settings reads and saves the color of folders. There's no public way, and no way at
    /// all before macOS 26.
    private static let folderStyle: NSObject.Type? = {
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        guard let style = NSClassFromString("SLSIconAppearanceConfiguration") as? NSObject.Type,
              style.responds(to: fetch), style.instancesRespond(to: save) else { return nil }
        return style
    }()
    private static let fetch = NSSelectorFromString("fetchCurrentIconAppearanceConfiguration")
    private static let save = NSSelectorFromString("save")

    static var canColorFolders: Bool { folderStyle != nil }

    /// Has macOS read the folder color from its settings and draw the folders again.
    static func redrawFolders() {
        guard let style = folderStyle?.perform(fetch)?.takeUnretainedValue() as? NSObject else { return }
        _ = style.perform(save)
    }
}
