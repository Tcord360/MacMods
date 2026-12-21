// The MacMod's app: one menu bar icon, one Settings window, and the tools inside.

import Cocoa
import SwiftUI
import Combine
import ServiceManagement

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    static let shared = AppController()

    let tools: [ModTool] = [DockTool(), ScreenshotTool(), WidgetsTool(), PhotoSyncTool()]
    let updater = AppUpdater()

    private var statusItem: NSStatusItem?
    var statusButton: NSStatusBarButton? { statusItem?.button }
    private var running: Set<String> = []
    /// Tools switched off this session that only fully stop after a restart.
    @Published private(set) var pendingRestart: Set<String> = []
    private var settings: SettingsWindowController?
    private var updateTimer: Timer?

    private let defaults = UserDefaults.standard
    private static let showIconKey = "showMenuBarIcon"
    private static func enabledKey(_ id: String) -> String { "tool.\(id).enabled" }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        if handOffToOtherInstance() { return }
        var registered: [String: Any] = [Self.showIconKey: true]
        for tool in tools { registered[Self.enabledKey(tool.id)] = true }
        defaults.register(defaults: registered)

        setUpMainMenu()
        updateStatusItem()
        quitOldStandaloneApps()

        for tool in tools where isEnabled(tool) { startTool(tool) }

        Task { await updater.check() }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { Task { await self?.updater.check() } }
        }

        if !defaults.bool(forKey: "didWelcome") {
            defaults.set(true, forKey: "didWelcome")
            openSettings(tool: nil)
        } else if !showMenuBarIcon {
            openSettings(tool: nil)
        }
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) shows Settings. That's also how
    /// you get back in when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings(tool: nil)
        return true
    }

    // MARK: Tools on and off

    func isEnabled(_ tool: ModTool) -> Bool { defaults.bool(forKey: Self.enabledKey(tool.id)) }
    func isRunning(_ tool: ModTool) -> Bool { running.contains(tool.id) }

    func tool(_ id: String) -> ModTool? { tools.first { $0.id == id } }

    private func startTool(_ tool: ModTool) {
        guard !running.contains(tool.id) else { return }
        running.insert(tool.id)
        pendingRestart.remove(tool.id)
        tool.start()
    }

    func setEnabled(_ tool: ModTool, _ on: Bool) {
        defaults.set(on, forKey: Self.enabledKey(tool.id))
        if on {
            startTool(tool)
        } else if running.contains(tool.id) {
            running.remove(tool.id)
            tool.stop()
            if !tool.canStopLive {
                pendingRestart.insert(tool.id)
                askToRestart(for: tool)
            }
        }
        NotificationCenter.default.post(name: .macModsToolsChanged, object: tool.id)
    }

    private func askToRestart(for tool: ModTool) {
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        menu.removeAllItems()
        menu.autoenablesItems = false

        menu.addItem(ModMenu.disabled("MacMod's \(updater.currentVersion)"))
        menu.addItem(.separator())

        for tool in tools {
            let item = NSMenuItem(title: tool.title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title)
            let sub = NSMenu(title: tool.title)
            sub.autoenablesItems = false
            if isRunning(tool) {
                tool.buildMenu(sub)
                if tool.needsAttention { item.badge = NSMenuItemBadge(string: "!") }
                sub.addItem(.separator())
                let settingsItem = ModMenu.item("\(tool.title) Settings…", target: self, action: #selector(openToolSettings(_:)))
                settingsItem.representedObject = tool.id
                sub.addItem(settingsItem)
                let off = ModMenu.item("Turn Off \(tool.title)", target: self, action: #selector(toggleTool(_:)))
                off.representedObject = tool.id
                sub.addItem(off)
            } else {
                sub.addItem(ModMenu.disabled(pendingRestart.contains(tool.id) ? "Off after restart" : "Off"))
                sub.addItem(.separator())
                let on = ModMenu.item("Turn On \(tool.title)", target: self, action: #selector(toggleTool(_:)))
                on.representedObject = tool.id
                sub.addItem(on)
                item.attributedTitle = NSAttributedString(string: tool.title, attributes: [
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .font: NSFont.menuFont(ofSize: 0),
                ])
            }
            item.submenu = sub
            menu.addItem(item)
        }

        menu.addItem(.separator())
        switch updater.state {
        case .available(let remote):
            menu.addItem(ModMenu.item("Update to \(remote.version) and Restart", target: self, action: #selector(installUpdate)))
        case .checking:
            menu.addItem(ModMenu.disabled("Checking for Updates…"))
        case .downloading:
            menu.addItem(ModMenu.disabled("Downloading Update…"))
        case .installing:
            menu.addItem(ModMenu.disabled("Installing Update…"))
        default:
            menu.addItem(ModMenu.item("Check for Updates…", target: self, action: #selector(checkForUpdates)))
        }
        menu.addItem(ModMenu.item("Settings…", target: self, action: #selector(openGeneralSettings), key: ","))
        menu.addItem(ModMenu.item("Quit MacMod's", target: NSApp, action: #selector(NSApplication.terminate(_:)), key: "q"))
    }

    @objc private func installUpdate() {
        Task { await updater.install() }
    }

    /// Checks from the menu bar and reports the result in a small alert.
    @objc private func checkForUpdates() {
        Task {
            await updater.check()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            switch updater.state {
            case .available(let remote):
                alert.messageText = "MacMod's \(remote.version) is available"
                alert.informativeText = "You have \(updater.currentVersion). The update covers every tool. MacMod's restarts afterwards and keeps all your settings."
                alert.addButton(withTitle: "Update and Restart")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn { await updater.install() }
                return
            case .upToDate:
                alert.messageText = "MacMod's is up to date"
                alert.informativeText = "You have the latest version, \(updater.currentVersion)."
            case .failed(let message):
                alert.alertStyle = .warning
                alert.messageText = "Couldn't check for updates"
                alert.informativeText = message
            default:
                return
            }
            alert.runModal()
        }
    }

    @objc private func toggleTool(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let tool = tool(id) else { return }
        setEnabled(tool, !isRunning(tool))
    }

    @objc private func openToolSettings(_ sender: NSMenuItem) {
        openSettings(tool: sender.representedObject as? String)
    }

    @objc private func openGeneralSettings() {
        openSettings(tool: nil)
    }

    // MARK: Settings window

    /// Opens Settings on a tool's page, or on General when `tool` is nil.
    func openSettings(tool id: String?) {
        if settings == nil {
            settings = SettingsWindowController(controller: self)
        }
        settings?.show(page: id)
    }

    func settingsWindowWillClose() {
        tools.forEach { $0.settingsWindowWillClose() }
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
        let runningOld = ModDefaults.oldApps.compactMap { old -> (NSRunningApplication, String)? in
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: old.bundleID).first else { return nil }
            return (app, old.name)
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

    func restart() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }
}
