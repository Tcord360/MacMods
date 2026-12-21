// PhotoSync inside MacMod's: receives photos from the PhotoSync Android app over Wi-Fi
// and adds them to Photos. Formerly the stand-alone PhotoSync Mac app
// (github.com/Tcord360/PhotoSync). The Android app talks to MacMod's exactly as it did
// to PhotoSync: same network protocol, same pairing, same saved phones.

import AppKit
import SwiftUI

@MainActor
final class PhotoSyncTool: ModTool {
    static let id = "photosync"
    /// The running tool, for the panel's buttons.
    static weak var current: PhotoSyncTool?

    let title = "PhotoSync"
    let symbol = "arrow.triangle.2.circlepath.camera"
    let blurb = "Receives photos from your Android phone over Wi-Fi and adds them to Photos."
    let canStopLive = false

    private var model: AppModel?
    private var popover: NSPopover?

    init() { Self.current = self }

    func start() {
        if model == nil { model = AppModel() }
    }

    /// The receiver can't be shut down cleanly while running; MacMod's restarts to turn it off.
    func stop() {
        closePanel()
    }

    var statusText: String {
        guard let model else { return "Off" }
        guard model.port != nil else { return model.serverStatus }
        if model.isImporting || model.counts.pending > 0 { return "Adding \(formatCount(model.counts.pending)) to Photos…" }
        if let ip = model.addresses.first { return "Ready · \(ip)" }
        return "Ready for phones"
    }

    var needsAttention: Bool {
        guard let model else { return false }
        return (model.photosDenied && model.importToPhotos) || model.counts.failed > 0
    }

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(statusText))
        if let model {
            let c = model.pairingCode
            let code = c.count == 6 ? "\(c.prefix(3)) \(c.suffix(3))" : c
            menu.addItem(ModMenu.disabled("Pairing code: \(code)"))
            menu.addItem(ModMenu.disabled("\(formatCount(model.counts.imported)) photos & videos received"))
        }
        menu.addItem(.separator())
        menu.addItem(ModMenu.item("Show PhotoSync Panel…", target: self, action: #selector(showPanel)))
        menu.addItem(ModMenu.item("Open Inbox Folder", target: self, action: #selector(openInbox)))
    }

    @objc private func openInbox() { model?.openInbox() }

    @objc private func showPanel() {
        guard let model else { return }
        // Wait for the menu to close, then hang the panel under the menu bar icon.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pop = self.popover ?? NSPopover()
                pop.behavior = .transient
                pop.animates = true
                pop.contentViewController = NSHostingController(rootView: MenuView().environmentObject(model))
                self.popover = pop
                NSApp.activate(ignoringOtherApps: true)
                if let button = AppController.shared.statusButton {
                    pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                } else {
                    // Menu bar icon hidden: show the panel in a small window instead.
                    let window = NSWindow(contentViewController: pop.contentViewController!)
                    window.title = "PhotoSync"
                    window.styleMask = [.titled, .closable]
                    window.isReleasedWhenClosed = false
                    window.center()
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    func closePanel() {
        popover?.performClose(nil)
    }

    func makeSettingsController() -> NSViewController {
        guard let model else { return NSViewController() }
        model.refresh(scanDisk: true)
        return NSHostingController(rootView: PhotoSyncSettingsView().environmentObject(model))
    }
}
