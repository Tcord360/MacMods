// The window for the module's own popups, and their Liquid Glass.

import AppKit
import SwiftUI

/// macOS draws glass flat and frosted in windows of an app that isn't in front, and MacMod's never is
/// while you use the trackpad. These two names of Apple's make it draw the glass as in the app in
/// front. If a macOS update drops them, only that changes.
final class EdgePanel: NSPanel {
    /// How big the content is now.
    private let measure: () -> CGSize

    init(_ content: some View) {
        // In a view of its own, because the one in the window only follows a change a moment later.
        measure = { NSHostingView(rootView: content).fittingSize }
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // it would show through the glass
        // Above games and video players that put their own windows high up.
        level = .screenSaver
        // Stationary windows stay in sight in Mission Control; transient ones are hidden there.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        let view = NSHostingView(rootView: content)
        // Otherwise it makes the window grow by itself, down past the bottom of the screen.
        view.sizingOptions = []
        contentView = view
    }

    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// At the bottom of the screen the pointer is on, in the middle.
    func showAtBottom() {
        guard let screen = OverlayPanel.currentScreen?.visibleFrame else { return }
        let size = measure()
        setFrame(CGRect(x: screen.midX - size.width / 2, y: screen.minY + 28, width: size.width, height: size.height), display: true)
        orderFrontRegardless()
    }
}

extension View {
    /// Clear Liquid Glass, dimmed so that white stays readable with something light behind it.
    @ViewBuilder func edgeGlass(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .background(shape.fill(.black.opacity(0.45)))
                .glassEffect(.clear, in: shape)
                .environment(\.colorScheme, .dark)
                .environment(\.controlActiveState, .key)
                .padding(12)   // room for the glass's edge
        } else {
            background(.regularMaterial, in: shape).overlay(shape.strokeBorder(.white.opacity(0.12))).padding(12)
        }
    }
}
