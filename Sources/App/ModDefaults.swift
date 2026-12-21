import Foundation

/// Where each tool keeps its settings.
///
/// Each tool reads and writes the preferences file of the stand-alone app it used to be,
/// so everything you set up there (shortcut, widget layout, paired phones' settings, …)
/// carries straight over into MacMod's. MacMod's own settings live in its standard domain.
enum ModDefaults {
    static let dock = UserDefaults(suiteName: "local.dockminimize") ?? .standard
    static let screenshot = UserDefaults(suiteName: "com.tcord360.macscr") ?? .standard
    static let widgets = UserDefaults(suiteName: "com.tcord360.macwod") ?? .standard
    static let photoSync = UserDefaults(suiteName: "com.photosync.mac") ?? .standard

    /// Bundle identifiers of the stand-alone apps that MacMod's replaces.
    static let oldApps: [(bundleID: String, name: String)] = [
        ("local.dockminimize", "Dock Minimize"),
        ("com.tcord360.macscr", "macscr"),
        ("com.tcord360.macwod", "MacWod"),
        ("com.photosync.mac", "PhotoSync"),
    ]
}
