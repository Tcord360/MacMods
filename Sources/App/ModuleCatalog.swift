import Foundation

/// The tools MacMod's knows about: where each plug-in comes from, in menu order.
/// Each tool's plug-in is built and released by that app's own repository (its "macmod" release).
struct ModuleSource {
    let toolID: String
    let name: String
    let symbol: String
    /// GitHub owner/repo that publishes the plug-in.
    let repo: String
    /// Bundle identifier of the stand-alone app this tool replaces.
    let oldAppID: String
    let oldAppName: String

    var releaseBase: String { "https://github.com/\(repo)/releases/download/macmod/" }

    static let all: [ModuleSource] = [
        ModuleSource(toolID: "dock", name: "Dock Minimize", symbol: "dock.arrow.down.rectangle",
                     repo: "Tcord360/MacMin", oldAppID: "local.dockminimize", oldAppName: "Dock Minimize"),
        ModuleSource(toolID: "screenshot", name: "Screenshots", symbol: "camera.viewfinder",
                     repo: "Tcord360/macscr", oldAppID: "com.tcord360.macscr", oldAppName: "macscr"),
        ModuleSource(toolID: "widgets", name: "Desktop Widgets", symbol: "square.grid.2x2",
                     repo: "Tcord360/MacWod", oldAppID: "com.tcord360.macwod", oldAppName: "MacWod"),
        ModuleSource(toolID: "photosync", name: "DropDroid", symbol: "arrow.triangle.2.circlepath.camera",
                     repo: "Tcord360/PhotoSync", oldAppID: "com.photosync.mac", oldAppName: "PhotoSync"),
        // No stand-alone app came before this one; its plug-in's own defaults domain stands in.
        ModuleSource(toolID: "wifi", name: "Wi-Fi Switcher", symbol: "wifi",
                     repo: "Tcord360/MacWifi", oldAppID: "com.tcord360.macmods.wifi", oldAppName: "Wi-Fi Switcher"),
        ModuleSource(toolID: "keepawake", name: "Keep Awake", symbol: "cup.and.saucer",
                     repo: "Tcord360/MacAwake", oldAppID: "com.tcord360.macmods.keepawake", oldAppName: "Keep Awake"),
        ModuleSource(toolID: "audio", name: "Audio Switcher", symbol: "speaker.wave.2",
                     repo: "Tcord360/MacAudio", oldAppID: "com.tcord360.macmods.audio", oldAppName: "Audio Switcher"),
        ModuleSource(toolID: "cloud", name: "Cloud Drives", symbol: "externaldrive.badge.icloud",
                     repo: "Tcord360/MacCloud", oldAppID: "com.tcord360.macmods.cloud", oldAppName: "Cloud Drives"),
        ModuleSource(toolID: "clipboard", name: "Clipboard Sync", symbol: "doc.on.clipboard",
                     repo: "Tcord360/MacClip", oldAppID: "com.tcord360.macmods.clipboard", oldAppName: "Clipboard Sync"),
    ]

    static func source(_ id: String) -> ModuleSource? { all.first { $0.toolID == id } }
}

extension Notification.Name {
    /// Posted when a tool is turned on or off.
    static let macModsToolsChanged = Notification.Name("MacModsToolsChanged")
}
