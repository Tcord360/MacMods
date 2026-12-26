// Menu Bar Hider as a MacMod's plug-in, and its Settings page.

import Cocoa
import Combine
import SwiftUI

@MainActor
@objc(MMMenuBarHiderTool)
final class MenuBarHiderTool: NSObject, MacModPlugin {
    let toolID = "menubar"
    let title = "Menu Bar Hider"
    let symbol = "eye.slash"
    let blurb = "Hides the menu bar icons you don't want to see, also of apps without a setting for it."
    let canStopLive = true

    private let hider = MenuBarHider()

    func attach(host: MacModHost) { ModHost.host = host }
    func start() { hider.start() }
    func stop() { hider.stop() }

    var statusText: String { hider.statusText }
    var needsAttention: Bool { hider.needsAttention }

    func buildMenu(_ menu: NSMenu) {
        hider.refresh()
        menu.addItem(ModMenu.disabled(hider.statusText))
        menu.addItem(.separator())
        if !hider.hidden.isEmpty {
            let show = ModMenu.item("Show Hidden Icons", target: self, action: #selector(toggleReveal))
            show.state = hider.isRevealing ? .on : .off
            menu.addItem(show)
        }
        menu.addItem(ModMenu.item("Choose Icons to Hide…", target: self, action: #selector(choose)))
    }

    @objc private func toggleReveal() { hider.toggleReveal() }
    @objc private func choose() { ModHost.openSettings(toolID) }

    func makeSettingsController() -> NSViewController {
        hider.refresh()
        return NSHostingController(rootView: MenuBarHiderSettingsView(hider: hider))
    }
}

struct MenuBarHiderSettingsView: View {
    @ObservedObject var hider: MenuBarHider
    /// Apps come and go, and System Settings has the same switches.
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            if !MenuBarHider.isSupported {
                Section { Text("Hiding menu bar icons needs macOS 26 or later.") }
            } else if !hider.hasAccess {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Allow access to the menu bar list")
                            Text("In the window that opens, click Allow").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Allow…") { hider.askForAccess() }
                    }
                }
            } else {
                Section {
                    if hider.apps.isEmpty {
                        Text("No apps with a menu bar icon yet.").foregroundStyle(.secondary)
                    }
                    ForEach(hider.apps) { app in row(app) }
                } header: {
                    Text("Hide from the menu bar")
                } footer: {
                    SectionNote("A hidden app keeps running. Open it from Applications or Spotlight, or choose Show Hidden Icons in MacMod's menu to get its icon back for a while. An app with several icons hides all of them.")
                }
                Section("Good to know") {
                    Text("These are the switches in System Settings › Menu Bar, so hidden icons stay hidden when MacMod's isn't open. Turning this tool off brings them back.")
                    Text("An app shows up here after it has had an icon in the menu bar. macOS's own icons, like the clock and Control Center, aren't in this list.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 520)
        .onAppear { hider.refresh() }
        .onReceive(tick) { _ in hider.refresh() }
    }

    private func row(_ app: MenuBarApp) -> some View {
        Toggle(isOn: Binding(get: { hider.hidden.contains(app.id) || !app.shown },
                             set: { hider.setHidden(app.id, $0) })) {
            HStack(spacing: 8) {
                if let path = app.path {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 20, height: 20)
                } else {
                    Image(systemName: "app.dashed").frame(width: 20, height: 20)
                }
                Text(app.name)
            }
        }
        .help(app.id)
    }
}
