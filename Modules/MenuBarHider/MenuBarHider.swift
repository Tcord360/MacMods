// Menu Bar Hider: which apps' icons stay out of the menu bar.

import AppKit

/// An app macOS has seen in the menu bar.
struct MenuBarApp: Identifiable, Equatable {
    let id: String   // bundle identifier
    let name: String
    let path: String?
    /// Whether its icon is in the menu bar now.
    let shown: Bool
}

@MainActor
final class MenuBarHider: ObservableObject {
    static let ownID = "com.tcord360.macmods"

    /// macOS only has the switch from macOS 26 on.
    static var isSupported: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    @Published private(set) var apps: [MenuBarApp] = []
    /// Whether the list could be read.
    @Published private(set) var hasAccess = false
    /// True while the hidden icons are back for a moment.
    @Published private(set) var isRevealing = false
    /// The apps hidden here. They're remembered while the tool is off and across restarts.
    @Published private(set) var hidden: Set<String>

    private let store: MenuBarStore
    private let defaults: UserDefaults
    private var isRunning = false

    init(store: MenuBarStore = ControlCenterStore(),
         defaults: UserDefaults = UserDefaults(suiteName: "com.tcord360.macmods.menubar") ?? .standard) {
        self.store = store
        self.defaults = defaults
        hidden = Set(defaults.stringArray(forKey: "hidden") ?? [])
    }

    /// Whether access was given before. Until then nothing reads the list, so that macOS doesn't
    /// ask about it out of nowhere.
    private var isConnected: Bool {
        get { defaults.bool(forKey: "connected") }
        set { defaults.set(newValue, forKey: "connected") }
    }

    func start() {
        isRunning = true
        isRevealing = false
        guard Self.isSupported, isConnected else { return }
        restoreAccess()
        set(false, hidden)
        refresh()
    }

    /// Turning the tool off brings the icons back.
    func stop() {
        isRunning = false
        isRevealing = false
        if isConnected { set(true, hidden) }
        refresh()
    }

    /// Reads the list again.
    func refresh() {
        guard isConnected, let list = store.read() else {
            hasAccess = false
            apps = []
            return
        }
        hasAccess = true
        let allowed = TrackedList.apps(in: list)
        // Switched on again in System Settings: that wins.
        if isRunning, !isRevealing {
            let back = hidden.filter { allowed[$0] == true }
            if !back.isEmpty { remember(hidden.subtracting(back)) }
        }
        let found = allowed.compactMap { id, shown -> MenuBarApp? in
            guard id != Self.ownID else { return nil }
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            // Leftovers of apps that are gone, unless they're switched off.
            if url == nil, shown, !hidden.contains(id) { return nil }
            let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
            return MenuBarApp(id: id, name: name.replacingOccurrences(of: ".app", with: ""), path: url?.path, shown: shown)
        }.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
        if found != apps { apps = found }
    }

    func setHidden(_ id: String, _ hide: Bool) {
        guard id != Self.ownID else { return }
        if hide {
            remember(hidden.union([id]))
            if !isRevealing, !set(false, [id]) { remember(hidden.subtracting([id])) }
        } else if set(true, [id]) {
            remember(hidden.subtracting([id]))
        }
        refresh()
    }

    /// Shows the hidden icons, or hides them again.
    func toggleReveal() {
        guard !hidden.isEmpty, set(isRevealing ? false : true, hidden) else { return }
        isRevealing.toggle()
        refresh()
    }

    @discardableResult
    private func set(_ allowed: Bool, _ ids: Set<String>) -> Bool {
        guard let list = store.read() else { return false }
        let result = TrackedList.setting(allowed, for: ids, in: list)
        return result.changed.isEmpty || store.write(result.list)
    }

    private func remember(_ ids: Set<String>) {
        hidden = ids
        defaults.set(ids.sorted(), forKey: "hidden")
    }

    // MARK: Access

    /// The list belongs to Control Center, so macOS wants you to hand it over once.
    func askForAccess() {
        restoreAccess()
        if store.read() == nil {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSOpenPanel()
            panel.message = "To hide icons, MacMod's needs this one file, where macOS keeps the menu bar switches. It's already selected: click Allow."
            panel.prompt = "Allow"
            panel.canChooseDirectories = false
            panel.showsHiddenFiles = true
            panel.directoryURL = ControlCenterStore.file
            guard panel.runModal() == .OK, let url = panel.url,
                  url.lastPathComponent == ControlCenterStore.file.lastPathComponent else { return }
            if let bookmark = try? url.bookmarkData(options: .withSecurityScope) {
                defaults.set(bookmark, forKey: "bookmark")
            }
        }
        connect()
    }

    /// Starts using the list, if it can be read.
    func connect() {
        guard store.read() != nil else { return }
        isConnected = true
        if isRunning, !isRevealing { set(false, hidden) }
        refresh()
    }

    private func restoreAccess() {
        guard let data = defaults.data(forKey: "bookmark") else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                 bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
            defaults.set(fresh, forKey: "bookmark")
        }
    }

    var statusText: String {
        if !Self.isSupported { return "Needs macOS 26" }
        if !isConnected { return "Needs access" }
        if isRevealing { return "Showing hidden icons" }
        switch hidden.count {
        case 0: return "Nothing hidden"
        case 1: return "1 app hidden"
        default: return "\(hidden.count) apps hidden"
        }
    }

    var needsAttention: Bool { Self.isSupported && !isConnected }
}
