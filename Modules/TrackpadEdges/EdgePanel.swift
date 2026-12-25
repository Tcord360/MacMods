// The window for the module's own popups, and their Liquid Glass.

import AppKit
import SwiftUI

/// macOS draws glass flat and frosted in windows of an app that isn't in front, and MacMod's never is
/// while you use the trackpad. These two names of Apple's make it draw the glass as in the app in
/// front. If a macOS update drops them, only that changes.
final class EdgePanel: NSPanel {
    init(_ content: some View) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // it would show through the glass
        level = .popUpMenu
        // Stationary windows stay in sight in Mission Control; transient ones are hidden there.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        contentView = NSHostingView(rootView: content)
    }

    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// At the bottom of the screen the pointer is on, in the middle.
    func showAtBottom() {
        guard let screen = OverlayPanel.currentScreen?.visibleFrame, let view = contentView else { return }
        let size = view.fittingSize
        setFrame(CGRect(x: screen.midX - size.width / 2, y: screen.minY + 28, width: size.width, height: size.height), display: true)
        orderFrontRegardless()
    }
}

extension View {
    /// Clear Liquid Glass, dimmed a little so that white stays readable on a white page. Frosted glass
    /// blurs what's behind it, for popups with lines of text.
    @ViewBuilder func edgeGlass(_ radius: CGFloat, isFrosted: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            foregroundStyle(.white)
                .background(shape.fill(.black.opacity(0.3)))
                .glassEffect(isFrosted ? .regular.tint(.black.opacity(0.35)) : .clear, in: shape)
                .environment(\.colorScheme, .dark)
                .environment(\.controlActiveState, .key)
                .padding(12)   // room for the glass's edge
        } else {
            background(.regularMaterial, in: shape).overlay(shape.strokeBorder(.white.opacity(0.12))).padding(12)
        }
    }
}
