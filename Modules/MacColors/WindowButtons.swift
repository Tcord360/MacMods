// Your own colors for the red, yellow and green window buttons.
//
// macOS has no setting for them and every app draws its own, so this draws dots over them. Only the
// window you're working in has colored buttons, so that's the only one that needs it. Clicks go
// through to the real buttons.

import AppKit

enum WindowButton: String, CaseIterable, Identifiable {
    case close, minimize, zoom

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var attribute: String {
        switch self {
        case .close: return kAXCloseButtonAttribute
        case .minimize: return kAXMinimizeButtonAttribute
        case .zoom: return "AXFullScreenButton"
        }
    }
}

@MainActor
final class WindowButtons {
    /// The buttons to color. The others are left alone.
    var colors: [WindowButton: NSColor] = [:] { didSet { if colors != oldValue { view.colors = colors; schedule(0) } } }

    struct Dot: Equatable {
        let button: WindowButton
        var frame: NSRect
    }

    private let view = ButtonDots()
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle]
        panel.contentView = view
        return panel
    }()
    private var timer: Timer?
    private var isRunning = false
    private var lastChange = Date.distantPast

    var isShowing: Bool { isRunning && panel.isVisible }

    func start() {
        isRunning = true
        schedule(0)
    }

    func stop() {
        isRunning = false
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }

    /// Looks often while a window may be moving, and now and then the rest of the time.
    private func schedule(_ delay: TimeInterval) {
        timer?.invalidate()
        timer = nil
        guard isRunning else { return }
        guard !colors.isEmpty else { panel.orderOut(nil); return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.look()
                let busy = NSEvent.pressedMouseButtons != 0 || Date().timeIntervalSince(self.lastChange) < 0.5
                self.schedule(busy ? 1.0 / 60 : 0.1)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func look() {
        guard AXIsProcessTrusted(), let found = frontWindow(), !found.dots.isEmpty else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        let area = found.dots.dropFirst().reduce(found.dots[0].frame) { $0.union($1.frame) }.insetBy(dx: -2, dy: -2)
        let dots = found.dots.map { Dot(button: $0.button, frame: $0.frame.offsetBy(dx: -area.minX, dy: -area.minY)) }
        let hover = area.contains(NSEvent.mouseLocation)
        if panel.frame != area || view.dots != dots {
            lastChange = Date()
            panel.setFrame(area, display: false)
            view.dots = dots
            view.needsDisplay = true
        }
        if view.hover != hover {
            view.hover = hover
            view.needsDisplay = true
        }
        // Right above that window, so that whatever covers it covers the dots too.
        panel.order(.above, relativeTo: found.number)
    }

    // MARK: The window

    private func frontWindow() -> (number: Int, dots: [Dot])? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        // Asking about our own windows through Accessibility would wait for ourselves.
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { return ownWindow() }
        let element = AX.app(app.processIdentifier, timeout: 0.1)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            guard let window: AXUIElement = AX.value(element, attribute),
                  AX.value(window, "AXFullScreen") != true,
                  AX.value(window, kAXCloseButtonAttribute) as AXUIElement? != nil || AX.value(window, kAXMinimizeButtonAttribute) as AXUIElement? != nil,
                  let number = windowNumber(window) else { continue }
            let dots = WindowButton.allCases.compactMap { button -> Dot? in
                guard colors[button] != nil else { return nil }
                var found: AXUIElement? = AX.value(window, button.attribute)
                // A window that can't go full screen only has a zoom button.
                if found == nil, button == .zoom { found = AX.value(window, kAXZoomButtonAttribute) }
                guard let found, AX.value(found, kAXEnabledAttribute) != false, let frame = frame(of: found) else { return nil }
                return Dot(button: button, frame: frame)
            }
            return (number, dots)
        }
        return nil
    }

    private func ownWindow() -> (number: Int, dots: [Dot])? {
        guard let window = NSApp.keyWindow, window !== panel, window.styleMask.contains(.titled), !window.styleMask.contains(.fullScreen) else { return nil }
        let kinds: [WindowButton: NSWindow.ButtonType] = [.close: .closeButton, .minimize: .miniaturizeButton, .zoom: .zoomButton]
        let dots = WindowButton.allCases.compactMap { kind -> Dot? in
            guard colors[kind] != nil, let button = window.standardWindowButton(kinds[kind]!), button.isEnabled, !button.isHidden else { return nil }
            return Dot(button: kind, frame: window.convertToScreen(button.convert(button.bounds, to: nil)))
        }
        return (window.windowNumber, dots)
    }

    private func frame(of element: AXUIElement) -> NSRect? {
        guard let position: AXValue = AX.value(element, kAXPositionAttribute), let size: AXValue = AX.value(element, kAXSizeAttribute),
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(position, .cgPoint, &origin)
        AXValueGetValue(size, .cgSize, &extent)
        // Accessibility counts from the top of the main screen, windows from the bottom.
        return NSRect(x: origin.x, y: top - origin.y - extent.height, width: extent.width, height: extent.height)
    }

    private func windowNumber(_ window: AXUIElement) -> Int? {
        typealias Get = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        var number: CGWindowID = 0
        guard unsafeBitCast(symbol, to: Get.self)(window, &number) == .success else { return nil }
        return Int(number)
    }
}

/// The dots, with the marks of macOS while the pointer is on them.
final class ButtonDots: NSView {
    var colors: [WindowButton: NSColor] = [:] { didSet { needsDisplay = true } }
    var dots: [WindowButtons.Dot] = []
    var hover = false

    /// How wide a button is drawn inside the room that Accessibility reports for it.
    static func diameter(in frame: NSRect) -> CGFloat {
        // The room is 16 points on macOS 15 for a button of 12.
        if #available(macOS 26.0, *) { return min(frame.width, frame.height) - 1.5 }
        return min(12, min(frame.width, frame.height) - 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        for dot in dots {
            guard let color = colors[dot.button] else { continue }
            let size = Self.diameter(in: dot.frame)
            let circle = NSRect(x: dot.frame.midX - size / 2, y: dot.frame.midY - size / 2, width: size, height: size)
            color.setFill()
            NSBezierPath(ovalIn: circle).fill()
            (color.blended(withFraction: 0.18, of: .black) ?? color).setStroke()
            let edge = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25))
            edge.lineWidth = 0.5
            edge.stroke()
            if hover { mark(dot.button, in: circle, on: color) }
        }
    }

    private func mark(_ button: WindowButton, in circle: NSRect, on color: NSColor) {
        (color.blended(withFraction: 0.6, of: ModColor.luminance(color) > 0.08 ? .black : .white) ?? .black).setStroke()
        let box = circle.insetBy(dx: circle.width * 0.29, dy: circle.width * 0.29)
        let path = NSBezierPath()
        path.lineWidth = 1.3
        path.lineCapStyle = .round
        switch button {
        case .close:
            path.move(to: NSPoint(x: box.minX, y: box.minY))
            path.line(to: NSPoint(x: box.maxX, y: box.maxY))
            path.move(to: NSPoint(x: box.minX, y: box.maxY))
            path.line(to: NSPoint(x: box.maxX, y: box.minY))
        case .minimize, .zoom:
            path.move(to: NSPoint(x: box.minX - 0.5, y: box.midY))
            path.line(to: NSPoint(x: box.maxX + 0.5, y: box.midY))
            if button == .zoom {
                path.move(to: NSPoint(x: box.midX, y: box.minY - 0.5))
                path.line(to: NSPoint(x: box.midX, y: box.maxY + 0.5))
            }
        }
        path.stroke()
    }
}
