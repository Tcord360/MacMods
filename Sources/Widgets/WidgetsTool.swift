// Desktop Widgets inside MacMod's: clear-glass widgets drawn just above the wallpaper.
// Formerly the stand-alone "MacWod" app (github.com/Tcord360/MacWod).

import AppKit
import SwiftUI

@MainActor
final class WidgetsTool: ModTool {
    static let id = "widgets"
    let title = "Desktop Widgets"
    let symbol = "square.grid.2x2"
    let blurb = "Clear-glass Calendar, Weather, Battery and Control Center widgets on your desktop."
    let canStopLive = false

    private let engine = WidgetsEngine()

    func start() { engine.start() }
    func stop() { engine.stop() }
    var statusText: String { engine.statusText }
    var needsAttention: Bool { false }
    func buildMenu(_ menu: NSMenu) { engine.buildMenu(menu) }
    func makeSettingsController() -> NSViewController { NSHostingController(rootView: engine.makeSettingsView()) }
    func settingsWindowWillClose() { engine.settingsWindowWillClose() }
}
