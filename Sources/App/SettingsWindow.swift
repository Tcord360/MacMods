// The Settings window: a General page plus one page per tool, switched from the toolbar.

import Cocoa
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let tabs = SettingsTabController()
    private weak var controller: AppController?

    init(controller: AppController) {
        self.controller = controller
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = false

        let general = NSHostingController(rootView: GeneralSettingsView(app: controller, updater: controller.updater))
        general.title = "General"
        let generalItem = NSTabViewItem(viewController: general)
        generalItem.label = "General"
        generalItem.identifier = "general"
        generalItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "General")
        tabs.addTabViewItem(generalItem)

        for tool in controller.tools {
            let pane = ToolPaneController(tool: tool, app: controller)
            let item = NSTabViewItem(viewController: pane)
            item.label = tool.title
            item.identifier = tool.toolID
            item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title)
            tabs.addTabViewItem(item)
        }

        window = NSWindow(contentViewController: tabs)
        window.title = "MacMod's"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init()
        window.delegate = self
    }

    func show(page id: String?) {
        let index = tabs.tabViewItems.firstIndex { ($0.identifier as? String) == (id ?? "general") } ?? 0
        tabs.selectedTabViewItemIndex = index
        tabs.fitWindow(animated: false)
        if !window.isVisible { window.center() }
        // A menu bar-only app's windows drop behind other apps' windows whenever focus moves
        // (opening any menu bar icon's menu does that). While Settings is open, MacMod's acts as a
        // normal app (with a Dock icon), so its window stays put like any other app's.
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        controller?.settingsWindowWillClose()
    }
}

/// Resizes the window to each page's size when you switch pages.
final class SettingsTabController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        view.window?.title = tabViewItem?.label ?? "MacMod's"
        fitWindow(animated: view.window?.isVisible ?? false)
    }

    func fitWindow(animated: Bool) {
        guard let window = view.window,
              let child = tabViewItems[safe: selectedTabViewItemIndex]?.viewController else { return }
        var size = child.preferredContentSize
        if size.width < 10 || size.height < 10 { size = child.view.fittingSize }
        if size.width < 10 || size.height < 10 { size = NSSize(width: 540, height: 560) }
        let contentRect = window.contentRect(forFrameRect: window.frame)
        let newFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        var frame = window.frame
        frame.origin.y += frame.height - newFrameSize.height   // keep the top edge in place
        frame.size = newFrameSize
        _ = contentRect
        window.setFrame(frame, display: true, animate: animated)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// A tool's page: its own settings while it's on, a short "turned off" note while it's off.
@MainActor
final class ToolPaneController: NSViewController {
    private let tool: MacModPlugin
    private unowned let app: AppController
    private var child: NSViewController?
    private var observer: NSObjectProtocol?

    init(tool: MacModPlugin, app: AppController) {
        self.tool = tool
        self.app = app
        super.init(nibName: nil, bundle: nil)
        title = tool.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 560))
        observer = NotificationCenter.default.addObserver(forName: .macModsToolsChanged, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? String) == self.tool.toolID else { return }
                self.reload()
                (self.parent as? SettingsTabController)?.fitWindow(animated: true)
            }
        }
        reload()
    }

    private func reload() {
        child?.view.removeFromSuperview()
        child?.removeFromParent()

        let next: NSViewController
        if app.isRunning(tool) {
            next = tool.makeSettingsController()
        } else {
            let off = NSHostingController(rootView: ToolOffView(tool: tool, app: app))
            next = off
        }
        addChild(next)
        let v = next.view
        var size = next.preferredContentSize
        if size.width < 10 || size.height < 10 { size = v.fittingSize }
        if size.width < 10 || size.height < 10 { size = NSSize(width: 540, height: 560) }
        size.width = max(size.width, 480)
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        preferredContentSize = size
        child = next
    }
}

/// Shown on a tool's page while the tool is off.
struct ToolOffView: View {
    let tool: MacModPlugin
    let app: AppController

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: tool.symbol)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("\(tool.title) is off").font(.title2.bold())
            Text(tool.blurb)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if app.pendingRestart.contains(tool.toolID) {
                Text("It stops completely after MacMod's restarts.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Turn On \(tool.title)") { app.setEnabled(tool, true) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(40)
        .frame(width: 520, height: 360)
    }
}
