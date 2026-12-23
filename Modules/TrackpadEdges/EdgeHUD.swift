// The small panel at the top of the screen that shows what an area is doing.

import AppKit
import SwiftUI

@MainActor
final class EdgeHUD {
    fileprivate final class Model: ObservableObject {
        @Published var symbol = ""
        @Published var title = ""
        @Published var value: Double?
    }

    private let model = Model()
    private var panel: OverlayPanel?
    private var hiding: DispatchWorkItem?

    func show(_ symbol: String, _ title: String, _ value: Double?) {
        model.symbol = symbol
        model.title = title
        model.value = value
        let panel = panel ?? make()
        self.panel = panel
        if let screen = OverlayPanel.currentScreen?.visibleFrame {
            let size = panel.contentView?.fittingSize ?? .zero
            panel.setFrame(CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 12, width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        hiding?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }, completionHandler: {
                MainActor.assumeIsolated { if self?.hiding?.isCancelled == false, panel.alphaValue == 0 { panel.orderOut(nil) } }
            })
        }
        hiding = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: hide)
    }

    private func make() -> OverlayPanel {
        let panel = OverlayPanel()
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        return panel
    }
}

private struct HUDView: View {
    @ObservedObject var model: EdgeHUD.Model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.symbol).font(.system(size: 18, weight: .medium)).frame(width: 26)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.title).font(.callout.weight(.medium)).monospacedDigit().lineLimit(2)
                if let value = model.value {
                    Capsule().fill(.primary.opacity(0.15))
                        .overlay(alignment: .leading) {
                            GeometryReader { Capsule().fill(.primary).frame(width: $0.size.width * value) }
                        }
                        .clipShape(Capsule())
                        .frame(height: 6)
                }
            }
        }
        .frame(width: 230, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .modifier(GlassCard(radius: 20))
        .fixedSize()
    }
}
