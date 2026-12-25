// The MacMod's app: one menu bar icon, one Settings window, and the tools inside.

import Cocoa
import SwiftUI
import Combine
import ServiceManagement

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject, MacModHost {
    static let shared = AppController()

    /// The loaded tool plug-ins, in the order MacMod's comes with.
    private(set) var tools: [MacModPlugin] = []
    private var modules: [String: LoadedModule] = [:]
    let updater = AppUpdater()

    private var statusItem: NSStatusItem?
    var statusButton: NSStatusBarButton? { statusItem?.button }
    private var running: Set<String> = []
    /// Tools switched off this session that only fully stop after a restart.
    @Published private(set) var pendingRestart: Set<String> = []
    private var settings: SettingsWindowController?
    private var updateTimer: Timer?
    /// A tool's notification was clicked, which macOS also passes on as opening the app.
    static let notificationClicked = Notification.Name("MacModNotificationClicked")
    private var lastNotificationClick = Date.distantPast

    private let defaults = UserDefaults.standard
    /// Order, groups and visibility of the modules in the menu bar dropdown.
    @Published var dropdown = DropdownLayout(standard: ModuleSource.all.map(\.toolID), defaults: .standard) {
        didSet { if dropdown != oldValue { dropdown.save(to: defaults) } }
    }
    private static let showIconKey = "showMenuBarIcon"
    private static func enabledKey(_ id: String) -> String { "tool.\(id).enabled" }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        if handOffToOtherInstance() { return }
        var registered: [String: Any] = [Self.showIconKey: true]
        for source in ModuleSource.all { registered[Self.enabledKey(source.toolID)] = true }
        defaults.register(defaults: registered)

        // Before the tools start: the app can be launched by a click on a notification.
        NotificationCenter.default.addObserver(self, selector: #selector(noteNotificationClick), name: Self.notificationClicked, object: nil)
        modules = ModuleLoader.loadAll(host: self)
        tools = ModuleSource.all.compactMap { modules[$0.toolID]?.plugin }
        updater.installedModule = { [weak self] id in
            guard let m = self?.modules[id] else { return nil }
            return (m.build, m.version)
        }

        SelectionColors.shared.apply()
        setUpMainMenu()
        updateStatusItem()
        quitOldStandaloneApps()

        for tool in tools where isEnabled(tool) { startTool(tool) }

        Task { await updater.check() }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.updater.check() }
        }

        let missing = ModuleSource.all.filter { modules[$0.toolID] == nil }
        if !missing.isEmpty { NSLog("MacMod's: not installed: \(missing.map { $0.name })") }

        if !defaults.bool(forKey: "didWelcome") {
            defaults.set(true, forKey: "didWelcome")
            openSettings(tool: nil)
        } else if !showMenuBarIcon {
            openSettingsUnlessNotificationClicked()
        }
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) shows Settings. That's also how
    /// you get back in when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsUnlessNotificationClicked()
        return false
    }

    @objc private func noteNotificationClick() { lastNotificationClick = Date() }

    /// macOS sends the click and the request to open in no fixed order, so this waits a moment for the other.
    private func openSettingsUnlessNotificationClicked() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, Date().timeIntervalSince(self.lastNotificationClick) > 1.5 else { return }
            self.openSettings(tool: nil)
        }
    }

    // MARK: Tools on and off

    /// The tools that aren't installed (no plug-in found), for Settings.
    var missingTools: [ModuleSource] { ModuleSource.all.filter { modules[$0.toolID] == nil } }

    func module(_ id: String) -> LoadedModule? { modules[id] }

    func isEnabled(_ tool: MacModPlugin) -> Bool { defaults.bool(forKey: Self.enabledKey(tool.toolID)) }
    func isRunning(_ tool: MacModPlugin) -> Bool { running.contains(tool.toolID) }

    func tool(_ id: String) -> MacModPlugin? { tools.first { $0.toolID == id } }

    private func startTool(_ tool: MacModPlugin) {
        guard !running.contains(tool.toolID) else { return }
        running.insert(tool.toolID)
        pendingRestart.remove(tool.toolID)
        tool.start()
    }

    func setEnabled(_ tool: MacModPlugin, _ on: Bool) {
        defaults.set(on, forKey: Self.enabledKey(tool.toolID))
        if on {
            startTool(tool)
        } else if running.contains(tool.toolID) {
            running.remove(tool.toolID)
            tool.stop()
            if !tool.canStopLive {
                pendingRestart.insert(tool.toolID)
                askToRestart(for: tool)
            }
        }
        NotificationCenter.default.post(name: .macModsToolsChanged, object: tool.toolID)
    }

    private func askToRestart(for tool: MacModPlugin) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Restart MacMod's to finish turning off \(tool.title)?"
        alert.informativeText = "\(tool.title) is paused now and stops completely after a restart. Your other tools come back on by themselves."
        alert.addButton(withTitle: "Restart Now")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { restart() }
    }

    // MARK: Menu bar icon

    var showMenuBarIcon: Bool {
        get { defaults.bool(forKey: Self.showIconKey) }
        set {
            defaults.set(newValue, forKey: Self.showIconKey)
            updateStatusItem()
        }
    }

    private func updateStatusItem() {
        if showMenuBarIcon {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.autosaveName = "MacModsMenuIcon"
            item.button?.image = NSImage(systemSymbolName: "wrench.and.screwdriver", accessibilityDescription: "MacMod's")
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// The window that had focus when the menu bar menu opened. macOS takes focus away from it
    /// while the menu is up and doesn't always give it back, so the menu returns it on close.
    private var keyWindowBeforeMenu: NSWindow?

    /// The focused window when MacMod's last lost focus, and when. Clicking the menu bar icon can
    /// take focus away just before the menu opens.
    private var lastKeyWindow: (window: NSWindow, at: Date)?

    func applicationWillResignActive(_ notification: Notification) {
        lastKeyWindow = NSApp.keyWindow.map { ($0, Date()) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        if NSApp.isActive {
            keyWindowBeforeMenu = NSApp.keyWindow
        } else if let last = lastKeyWindow, Date().timeIntervalSince(last.at) < 1, last.window.isVisible {
            keyWindowBeforeMenu = last.window
        } else {
            keyWindowBeforeMenu = nil
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === statusItem?.menu, let window = keyWindowBeforeMenu else { return }
        keyWindowBeforeMenu = nil
        // After the chosen item (if any) has run: if it didn't bring up another window, put the
        // focus back where it was.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard window.isVisible, !window.isMiniaturized else { return }
                if let key = NSApp.keyWindow, key !== window { return }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        fillMenu(menu)
    }

    /// Fills the dropdown with the modules, in the order, groups and selection from Settings › General.
    func fillMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false

        menu.addItem(ModMenu.disabled("MacMod's \(updater.currentVersion)"))
        menu.addItem(.separator())

        let items = dropdown.visibleItems
        for item in items {
            switch item {
            case .module(let id):
                if let item = menuItem(forModule: id) { menu.addItem(item) }
            case .group(let group):
                menu.addItem(menuItem(for: group))
            }
        }

        if !items.isEmpty { menu.addItem(.separator()) }
        switch updater.state {
        case .available:
            let n = updater.items.count
            let item = ModMenu.item(n == 1 ? "Update \(updater.items[0].title) and Restart…" : "Install \(n) Updates and Restart…",
                                    target: self, action: #selector(confirmUpdate))
            item.toolTip = updater.summary
            menu.addItem(item)
        case .checking:
            menu.addItem(ModMenu.disabled("Checking for Updates…"))
        case .working(let message):
            menu.addItem(ModMenu.disabled(message))
        default:
            menu.addItem(ModMenu.item("Check for Updates…", target: self, action: #selector(checkForUpdates)))
        }
        menu.addItem(ModMenu.item("Settings…", target: self, action: #selector(openGeneralSettings), key: ","))
        menu.addItem(ModMenu.item("Quit MacMod's", target: NSApp, action: #selector(NSApplication.terminate(_:)), key: "q"))
    }

    /// A group's name, with its modules in a submenu.
    private func menuItem(for group: DropdownLayout.Group) -> NSMenuItem {
        let item = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        let sub = NSMenu(title: group.title)
        sub.autoenablesItems = false
        for id in group.modules {
            if let module = menuItem(forModule: id) { sub.addItem(module) }
        }
        if group.modules.compactMap({ tool($0) }).contains(where: { isRunning($0) && $0.needsAttention }) {
            item.badge = NSMenuItemBadge(string: "!")
        }
        item.submenu = sub
        return item
    }

    private func menuItem(forModule id: String) -> NSMenuItem? {
        if let tool = tool(id) { return menuItem(for: tool) }
        guard let source = ModuleSource.source(id) else { return nil }
        let item = ModMenu.item("\(source.name) (not installed)", target: self, action: #selector(openModulesSettings))
        item.image = NSImage(systemSymbolName: source.symbol, accessibilityDescription: source.name)
        return item
    }

    private func menuItem(for tool: MacModPlugin) -> NSMenuItem {
        let item = NSMenuItem(title: tool.title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title)
        let sub = NSMenu(title: tool.title)
        sub.autoenablesItems = false
        if isRunning(tool) {
            tool.buildMenu(sub)
            if tool.needsAttention { item.badge = NSMenuItemBadge(string: "!") }
            sub.addItem(.separator())
            let settingsItem = ModMenu.item("\(tool.title) Settings…", target: self, action: #selector(openToolSettings(_:)))
            settingsItem.representedObject = tool.toolID
            sub.addItem(settingsItem)
            let off = ModMenu.item("Turn Off \(tool.title)", target: self, action: #selector(toggleTool(_:)))
            off.representedObject = tool.toolID
            sub.addItem(off)
        } else {
            sub.addItem(ModMenu.disabled(pendingRestart.contains(tool.toolID) ? "Off after restart" : "Off"))
            sub.addItem(.separator())
            let on = ModMenu.item("Turn On \(tool.title)", target: self, action: #selector(toggleTool(_:)))
            on.representedObject = tool.toolID
            sub.addItem(on)
            item.attributedTitle = NSAttributedString(string: tool.title, attributes: [
                .foregroundColor: NSColor.secondaryLabelColor,
                .font: NSFont.menuFont(ofSize: 0),
            ])
        }
        item.submenu = sub
        return item
    }

    /// The updates in the menu are known already, so ask right away. Update checks again before it
    /// installs, so a release that came out since then is included.
    @objc private func confirmUpdate() { showUpdateAlert() }

    private func showUpdateAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = updater.items.count == 1 ? "Install this update?" : "Install these \(updater.items.count) updates?"
        alert.informativeText = updater.summary + "\n\nMacMod's restarts afterwards. Your settings are kept."
        alert.addButton(withTitle: "Update and Restart")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "What's New…")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task {
                await updater.updateNow()
                fromRunLoop { self.showCheckResult() }   // only gets here when it didn't restart
            }
        case .alertThirdButtonReturn:
            // The updates are listed in Settings; open the first one's popup there.
            openSettings(tool: nil)
            DispatchQueue.main.async { self.updater.showing = self.updater.items.first?.id }
        default:
            break
        }
    }

    /// Checks MacMod's and every tool, and reports the result in a small alert.
    @objc private func checkForUpdates() {
        Task {
            await updater.check()
            fromRunLoop { if case .available = self.updater.state { self.showUpdateAlert() } else { self.showCheckResult() } }
        }
    }

    /// An alert opened from a Task holds up the main queue until it's closed, and with it every tool.
    private func fromRunLoop(_ show: @escaping @MainActor () -> Void) {
        RunLoop.main.perform { MainActor.assumeIsolated { show() } }
    }

    private func showCheckResult() {
        switch updater.state {
        case .upToDate:
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Everything is up to date"
            var lines = ["MacMod's \(updater.currentVersion)"]
            for tool in tools {
                if let m = modules[tool.toolID] { lines.append("\(tool.title) \(m.version)") }
            }
            if !updater.checkProblems.isEmpty { lines.append("\nCouldn't check: " + updater.checkProblems.joined(separator: "; ")) }
            alert.informativeText = lines.joined(separator: "\n")
            alert.runModal()
        case .failed(let message):
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = updater.needsRestart ? "Couldn't update everything" : "Couldn't update"
            alert.informativeText = message
            if updater.needsRestart {
                alert.addButton(withTitle: "Restart Now")
                alert.addButton(withTitle: "Later")
            }
            if alert.runModal() == .alertFirstButtonReturn, updater.needsRestart { restart() }
        default:
            break
        }
    }

    @objc private func toggleTool(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let tool = tool(id) else { return }
        setEnabled(tool, !isRunning(tool))
    }

    @objc private func openToolSettings(_ sender: NSMenuItem) {
        openSettings(tool: sender.representedObject as? String)
    }

    @objc private func openModulesSettings() { openSettings(tool: "modules") }

    @objc private func openGeneralSettings() {
        openSettings(tool: nil)
    }

    // MARK: Settings window

    /// Opens Settings on a tool's page, or on General when `tool` is nil.
    func openSettings(toolID: String?) { openSettings(tool: toolID) }

    func openSettings(tool id: String?) {
        if settings == nil {
            settings = SettingsWindowController(controller: self)
        }
        settings?.show(page: id)
    }

    func settingsWindowWillClose() {
        tools.forEach { $0.settingsWindowWillClose?() }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    var launchAtLoginNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            let alert = NSAlert()
            alert.messageText = on ? "Couldn't turn on Open at Login" : "Couldn't turn off Open at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nTip: move MacMod's to your Applications folder first."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    // MARK: Main menu (invisible, but makes ⌘W, ⌘Q and copy/paste work in Settings)

    private func setUpMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openGeneralSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit MacMod's", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu

        NSApp.mainMenu = main
    }

    // MARK: Old stand-alone apps and other copies

    /// The stand-alone apps would clash with MacMod's (same shortcut, same Dock clicks,
    /// same photo receiver), so offer to quit any that are running.
    private func quitOldStandaloneApps() {
        let runningOld = ModuleSource.all.compactMap { old -> (NSRunningApplication, String)? in
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: old.oldAppID).first else { return nil }
            return (app, old.oldAppName)
        }
        guard !runningOld.isEmpty else { return }
        let names = runningOld.map { $0.1 }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "\(ListFormatter.localizedString(byJoining: names)) \(names.count == 1 ? "is" : "are") now part of MacMod's"
        alert.informativeText = "Running both would clash (the same shortcut, the same Dock clicks, the same photo receiver). Quit the old \(names.count == 1 ? "app" : "apps")? Your settings were carried over.\n\nAfterwards you can delete \(names.count == 1 ? "it" : "them") from Applications, and remove \(names.count == 1 ? "it" : "them") from System Settings › General › Login Items."
        alert.addButton(withTitle: "Quit \(names.count == 1 ? names[0] : "Them")")
        alert.addButton(withTitle: "Keep Running")
        if alert.runModal() == .alertFirstButtonReturn {
            runningOld.forEach { $0.0.terminate() }
        }
    }

    /// If another copy of MacMod's is already running, the newest build keeps running.
    /// Returns true if this copy is quitting.
    private func handOffToOtherInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != getpid() }
        guard let other = others.first else { return false }

        func build(of url: URL?) -> Int {
            guard let url = url,
                  let value = Bundle(url: url)?.infoDictionary?["CFBundleVersion"] as? String else { return 0 }
            return Int(value) ?? 0
        }
        if build(of: other.bundleURL) < build(of: Bundle.main.bundleURL) {
            others.forEach { $0.terminate() }
            return false
        }
        if let url = other.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        } else {
            NSApp.terminate(nil)
        }
        return true
    }

    /// Quits and opens MacMod's again. The new copy is opened only once this one has fully quit:
    /// opening it while this one is still shutting down just brings this one forward, and then
    /// nothing is left running.
    func restart() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let script = """
        i=0; while kill -0 "$1" 2>/dev/null && [ $i -lt 150 ]; do sleep 0.2; i=$((i+1)); done
        /usr/bin/open "$0"
        """
        process.arguments = ["-c", script, Bundle.main.bundlePath, String(getpid())]
        try? process.run()
        NSApp.terminate(nil)
    }
}
