// The Settings window: General, Modules and one page per tool, picked from a bar of icons along
// the top. With many tools the bar is wider than the window; scroll it sideways with the trackpad
// (or the mouse wheel) instead of an overflow menu.

import Cocoa
import SwiftUI
import Combine

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let root: SettingsRootController
    private weak var controller: AppController?

    init(controller: AppController) {
        self.controller = controller
        var pages: [SettingsPage] = []

        let general = NSHostingController(rootView: GeneralSettingsView(app: controller, updater: controller.updater).selectionTint())
        pages.append(SettingsPage(id: "general", title: "General", symbol: "gearshape", controller: general))
        let modules = NSHostingController(rootView: ModulesSettingsView(app: controller).selectionTint())
        pages.append(SettingsPage(id: "modules", title: "Modules", symbol: "square.stack.3d.up", controller: modules))
        for tool in controller.tools {
            pages.append(SettingsPage(id: tool.toolID, title: tool.title, symbol: tool.symbol,
                                      controller: ToolPaneController(tool: tool, app: controller)))
        }
        root = SettingsRootController(pages: pages)

        window = NSWindow(contentViewController: root)
        window.title = "MacMod's"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        super.init()
        window.delegate = self
    }

    func show(page id: String?) {
        root.select(id ?? "general", animated: false)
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

struct SettingsPage {
    let id: String
    let title: String
    let symbol: String
    let controller: NSViewController
}

/// The icon bar along the top and the selected page below it. The window takes each page's size.
@MainActor
final class SettingsRootController: NSViewController {
    static let barHeight: CGFloat = 62
    let pages: [SettingsPage]
    private(set) var selectedID = ""
    private var buttons: [String: SettingsTabButton] = [:]
    private let content = NSView()
    private let barScroll = HorizontalScrollView()
    private var current: NSViewController?

    init(pages: [SettingsPage]) {
        self.pages = pages
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 600))

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for page in pages {
            let b = SettingsTabButton(title: page.title, symbol: page.symbol) { [weak self] in
                self?.select(page.id, animated: true)
            }
            buttons[page.id] = b
            stack.addArrangedSubview(b)
        }

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        barScroll.documentView = doc
        barScroll.drawsBackground = false
        barScroll.hasHorizontalScroller = false
        barScroll.hasVerticalScroller = false
        barScroll.verticalScrollElasticity = .none
        barScroll.horizontalScrollElasticity = .allowed
        barScroll.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(barScroll)
        root.addSubview(divider)
        root.addSubview(content)
        let clip = barScroll.contentView
        NSLayoutConstraint.activate([
            barScroll.topAnchor.constraint(equalTo: root.topAnchor),
            barScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            barScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            barScroll.heightAnchor.constraint(equalToConstant: Self.barHeight),

            doc.topAnchor.constraint(equalTo: clip.topAnchor),
            doc.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
            doc.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            // At least as wide as the window, so a short bar sits centered.
            doc.widthAnchor.constraint(greaterThanOrEqualTo: clip.widthAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: doc.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor),

            divider.topAnchor.constraint(equalTo: barScroll.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            content.topAnchor.constraint(equalTo: divider.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
    }

    func select(_ id: String, animated: Bool) {
        loadViewIfNeeded()
        guard let page = pages.first(where: { $0.id == id }) ?? pages.first else { return }
        if page.id != selectedID {
            selectedID = page.id
            current?.view.removeFromSuperview()
            current?.removeFromParent()
            addChild(page.controller)
            let v = page.controller.view
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: content.topAnchor),
                v.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ])
            current = page.controller
            for (bid, b) in buttons { b.isSelected = bid == page.id }
            view.window?.title = page.title
        }
        fitWindow(animated: animated && (view.window?.isVisible ?? false))
        if let b = buttons[page.id] { barScroll.contentView.scrollToVisible(b.frame.insetBy(dx: -12, dy: 0)) }
    }

    func fitWindow(animated: Bool) {
        guard let window = view.window, let child = current else { return }
        var size = child.preferredContentSize
        if size.width < 10 || size.height < 10 { size = child.view.fittingSize }
        if size.width < 10 || size.height < 10 { size = NSSize(width: 540, height: 560) }
        size.height += Self.barHeight + 1
        let newFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        var frame = window.frame
        frame.origin.y += frame.height - newFrameSize.height   // keep the top edge in place
        frame.size = newFrameSize
        window.setFrame(frame, display: true, animate: animated)
    }
}

/// Scrolls only sideways. A plain mouse wheel (up/down) scrolls it sideways too.
final class HorizontalScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), !event.hasPreciseScrollingDeltas,
           let cg = event.cgEvent?.copy() {
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: cg.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
            cg.setDoubleValueField(.scrollWheelEventDeltaAxis2, value: cg.getDoubleValueField(.scrollWheelEventDeltaAxis1))
            cg.setDoubleValueField(.scrollWheelEventDeltaAxis1, value: 0)
            if let converted = NSEvent(cgEvent: cg) { super.scrollWheel(with: converted); return }
        }
        super.scrollWheel(with: event)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One icon-over-label tab in the top bar.
final class SettingsTabButton: NSView {
    private let action: () -> Void
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var colorChange: AnyCancellable?
    var isSelected = false { didSet { updateLook() } }

    init(title: String, symbol: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        toolTip = title
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)

        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        icon.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        label.stringValue = title
        label.font = .systemFont(ofSize: 11)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        for v in [icon, label] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 80),
            heightAnchor.constraint(equalToConstant: 52),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            icon.heightAnchor.constraint(equalToConstant: 22),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 3),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
        ])
        updateLook()
        // The new choice is only there after this.
        colorChange = SelectionColors.shared.$choice.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.updateLook() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func accessibilityPerformPress() -> Bool { action(); return true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLook()
    }

    private func updateLook() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isSelected ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : NSColor.clear.cgColor
        }
        icon.contentTintColor = isSelected ? NSColor(SelectionColors.shared.onPage) : .secondaryLabelColor
        label.textColor = isSelected ? .labelColor : .secondaryLabelColor
        setAccessibilityValue(isSelected)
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
                (self.parent as? SettingsRootController)?.fitWindow(animated: true)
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
            let off = NSHostingController(rootView: ToolOffView(tool: tool, app: app).selectionTint())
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
            Button { app.setEnabled(tool, true) } label: { Text("Turn On \(tool.title)").readableOnSelection() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(40)
        .frame(width: 520, height: 360)
    }
}
