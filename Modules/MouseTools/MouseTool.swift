// Mouse Tools as a MacMod's plug-in, and its Settings page.

import Cocoa
import SwiftUI

@MainActor
@objc(MMMouseTool)
final class MouseTool: NSObject, MacModPlugin {
    let toolID = "mouse"
    let title = "Mouse Tools"
    let symbol = "computermouse"
    let blurb = "Gives the mouse wheel its own scroll direction and makes the side buttons go back and forward."
    let canStopLive = true

    let mouse = MouseTools()

    func attach(host: MacModHost) { ModHost.host = host }
    func start() { mouse.start() }
    func stop() { mouse.stop() }

    var statusText: String { mouse.statusText }
    var needsAttention: Bool { !EventTap.isAllowed }

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(mouse.statusText))
        menu.addItem(.separator())
        let reverse = ModMenu.item("Wheel Scrolls Opposite to the Trackpad", target: self, action: #selector(toggleReverse))
        reverse.state = mouse.settings.reverseWheel ? .on : .off
        menu.addItem(reverse)
        let even = ModMenu.item("Even Scroll Steps", target: self, action: #selector(toggleEven))
        even.state = mouse.settings.evenSteps ? .on : .off
        menu.addItem(even)
    }

    @objc private func toggleReverse() { mouse.settings.reverseWheel.toggle() }
    @objc private func toggleEven() { mouse.settings.evenSteps.toggle() }

    func makeSettingsController() -> NSViewController {
        NSHostingController(rootView: MouseSettingsView(mouse: mouse))
    }
}

struct MouseSettingsView: View {
    @ObservedObject var mouse: MouseTools

    var body: some View {
        Form {
            Section {
                AccessibilityNotice(reason: "Needed to change what the wheel and buttons do")
            }

            Section {
                Picker("Scroll direction", selection: $mouse.settings.reverseWheel) {
                    Text("Same as the trackpad").tag(false)
                    Text("Opposite to the trackpad").tag(true)
                }
                Toggle("Even scroll steps", isOn: $mouse.settings.evenSteps)
                if mouse.settings.evenSteps {
                    Stepper("Lines per notch: \(mouse.settings.linesPerNotch)", value: $mouse.settings.linesPerNotch, in: 1...12)
                }
            } header: {
                Text("Mouse wheel")
            } footer: {
                SectionNote("Even steps scroll the same distance for every notch, instead of further the faster you turn. The trackpad and the Magic Mouse keep scrolling as they do now.")
            }

            Section {
                buttonPicker("Back side button", $mouse.settings.button4)
                buttonPicker("Front side button", $mouse.settings.button5)
            } header: {
                Text("Side buttons")
            } footer: {
                SectionNote("Back and Forward press ⌘[ and ⌘], which browsers, Finder and many other apps understand. Buttons that your mouse's own software already uses may not get here.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 500)
    }

    private func buttonPicker(_ title: String, _ choice: Binding<SideButtonAction>) -> some View {
        Picker(title, selection: choice) {
            ForEach(SideButtonAction.allCases) { Text($0.label).tag($0) }
        }
    }
}
