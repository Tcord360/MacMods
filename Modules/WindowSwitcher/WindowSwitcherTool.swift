// Window Switcher as a MacMod's plug-in, and its Settings page.

import Cocoa
import SwiftUI

@MainActor
@objc(MMWindowSwitcherTool)
final class WindowSwitcherTool: NSObject, MacModPlugin {
    let toolID = "windowswitcher"
    let title = "Window Switcher"
    let symbol = "macwindow.on.rectangle"
    let blurb = "Hold ⌥ and press Tab to switch between all open windows, with previews."
    let canStopLive = true

    let switcher = WindowSwitcher()

    func attach(host: MacModHost) { ModHost.host = host }
    func start() { switcher.start() }
    func stop() { switcher.stop() }

    var statusText: String { switcher.statusText }
    var needsAttention: Bool { !EventTap.isAllowed }

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(EventTap.isAllowed ? "Hold ⌥ and press Tab" : switcher.statusText))
        menu.addItem(.separator())
        let previews = ModMenu.item("Show Previews", target: self, action: #selector(togglePreviews))
        previews.state = switcher.showPreviews ? .on : .off
        menu.addItem(previews)
        let minimized = ModMenu.item("Include Minimized Windows", target: self, action: #selector(toggleMinimized))
        minimized.state = switcher.showMinimized ? .on : .off
        menu.addItem(minimized)
    }

    @objc private func togglePreviews() { switcher.showPreviews.toggle() }
    @objc private func toggleMinimized() { switcher.showMinimized.toggle() }

    func makeSettingsController() -> NSViewController {
        NSHostingController(rootView: WindowSwitcherSettingsView(switcher: switcher))
    }
}

struct WindowSwitcherSettingsView: View {
    @ObservedObject var switcher: WindowSwitcher
    @State private var canCapture = CGPreflightScreenCaptureAccess()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                AccessibilityNotice(reason: "Needed to notice ⌥Tab and bring windows forward")
            } footer: {
                SectionNote("Hold ⌥ and press Tab to go through your windows, and let go of ⌥ to switch. A quick ⌥Tab goes back to the window you used before.")
            }

            Section("Show") {
                Toggle("Previews of the windows", isOn: $switcher.showPreviews)
                if switcher.showPreviews {
                    if !canCapture {
                        HStack {
                            Text("Previews need Screen Recording. Until then you see app icons.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Allow…") {
                                let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                                NSWorkspace.shared.open(URL(string: url)!)
                            }
                        }
                    }
                }
                Toggle("Minimized windows", isOn: $switcher.showMinimized)
                Toggle("Apps without a window on this desktop", isOn: $switcher.showWindowless)
            }

            Section("Keys while it's open") {
                LabeledContent("Next and previous", value: "Tab and ⇧Tab, or the arrow keys")
                LabeledContent("Switch right away", value: "Return, or click a window")
                LabeledContent("Never mind", value: "Escape")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 500)
        .onReceive(timer) { _ in canCapture = CGPreflightScreenCaptureAccess() }
    }
}
