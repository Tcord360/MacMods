// Dock Minimize inside MacMod's: click the active app's Dock icon to minimize its windows.
// Formerly the stand-alone "Dock Minimize" app (github.com/Tcord360/MacMin).

import Cocoa
import SwiftUI
import ApplicationServices

@MainActor
final class DockTool: ModTool {
    static let id = "dock"
    let title = "Dock Minimize"
    let symbol = "dock.arrow.down.rectangle"
    let blurb = "Click the Dock icon of the app you're using to minimize it."
    let canStopLive = true

    private let minimizer = DockMinimizer()
    private let state = DockState()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        Prefs.register()
        state.onPermissionChanged = { [weak self] granted in
            MainActor.assumeIsolated { if granted { self?.startWatching() } }
        }
        state.startMonitoring()
        minimizer.onDiagnostic = { [weak self] message in
            MainActor.assumeIsolated { self?.state.lastClick = message }
        }
        if AXIsProcessTrusted() {
            startWatching()
        } else {
            AppController.shared.openSettings(tool: Self.id)
        }
    }

    func stop() {
        guard started else { return }
        started = false
        minimizer.stop()
        state.stopMonitoring()
        state.onPermissionChanged = nil
        state.isWatching = false
    }

    private func startWatching() {
        state.isWatching = minimizer.start()
    }

    var statusText: String {
        if !AXIsProcessTrusted() { return "Needs Accessibility permission" }
        if !minimizer.isRunning { return "Not running" }
        return ModDefaults.dock.bool(forKey: Prefs.enabled) ? "Active" : "Paused"
    }

    var needsAttention: Bool { !AXIsProcessTrusted() }

    func buildMenu(_ menu: NSMenu) {
        state.refresh()
        menu.addItem(ModMenu.disabled(statusText))
        menu.addItem(.separator())
        let enabled = ModMenu.item("Minimize on Dock Click", target: self, action: #selector(toggleEnabled))
        enabled.state = ModDefaults.dock.bool(forKey: Prefs.enabled) ? .on : .off
        menu.addItem(enabled)
    }

    @objc private func toggleEnabled() {
        let d = ModDefaults.dock
        d.set(!d.bool(forKey: Prefs.enabled), forKey: Prefs.enabled)
    }

    func makeSettingsController() -> NSViewController {
        state.refresh()
        return NSHostingController(rootView: DockSettingsView(state: state, restart: { MainActor.assumeIsolated { AppController.shared.restart() } }))
    }
}
