// Finder Cut & Paste as a MacMod's plug-in, and its Settings page.

import Cocoa
import SwiftUI

@MainActor
@objc(MMFinderCutTool)
final class FinderCutTool: NSObject, MacModPlugin {
    let toolID = "findercut"
    let title = "Finder Cut & Paste"
    let symbol = "scissors"
    let blurb = "Press ⌘X on files in Finder and ⌘V in another folder to move them."
    let canStopLive = true

    private let cut = FinderCut()

    func attach(host: MacModHost) { ModHost.host = host }
    func start() { cut.start() }
    func stop() { cut.stop() }

    var statusText: String { cut.statusText }
    var needsAttention: Bool { !EventTap.isAllowed }

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(cut.statusText))
        menu.addItem(.separator())
        let note = ModMenu.item("Show a Note After Cutting", target: self, action: #selector(toggleNote))
        note.state = cut.showNote ? .on : .off
        menu.addItem(note)
    }

    @objc private func toggleNote() { cut.showNote.toggle() }

    func makeSettingsController() -> NSViewController {
        NSHostingController(rootView: FinderCutSettingsView(cut: cut))
    }
}

struct FinderCutSettingsView: View {
    @ObservedObject var cut: FinderCut

    var body: some View {
        Form {
            Section {
                AccessibilityNotice(reason: "Needed to notice ⌘X and ⌘V in Finder")
                Toggle("Show a note after cutting", isOn: $cut.showNote)
            } footer: {
                SectionNote("Select files in Finder and press ⌘X, then go to another folder and press ⌘V to move them there. Nothing moves until you paste.")
            }
            Section("Good to know") {
                Text("Changed your mind? Press Escape, or copy something else. The files stay where they are.")
                Text("⌘Z in Finder puts moved files back.")
                Text("While you rename a file or type in the search field, ⌘X and ⌘V work on the text as usual.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 380)
    }
}
