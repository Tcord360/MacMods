// The popup at the bottom of the screen that shows what an area is doing.

import AppKit
import SwiftUI

@MainActor
final class EdgeHUD {
    fileprivate final class Model: ObservableObject {
        @Published var symbol = ""
        @Published var title = ""
        @Published var value: Double?
        @Published var steps = 16
    }

    private let model = Model()
    private var panel: EdgePanel?
    private var hiding: DispatchWorkItem?

    func show(_ symbol: String, _ title: String, _ value: Double?, steps: Int) {
        model.symbol = symbol
        model.title = title
        model.value = value
        model.steps = steps
        let panel = panel ?? EdgePanel(HUDView(model: model))
        self.panel = panel
        panel.alphaValue = 1
        panel.showAtBottom()

        hiding?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }, completionHandler: {
                MainActor.assumeIsolated { if self?.hiding?.isCancelled == false, panel.alphaValue == 0 { panel.orderOut(nil) } }
            })
        }
        hiding = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: hide)
    }

    func hide() {
        hiding?.cancel()
        panel?.orderOut(nil)
    }
}

private struct HUDView: View {
    @ObservedObject var model: EdgeHUD.Model

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: model.symbol).font(.system(size: 20, weight: .medium)).frame(width: 28)
            VStack(alignment: .leading, spacing: 8) {
                Text(model.title).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(2)
                if let value = model.value { StepBar(value: value, steps: model.steps) }
            }
        }
        .frame(width: 270, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
        .edgeGlass(26)
        .fixedSize()
    }
}

/// A level in small steps. The trackpad clicks each time one fills up or empties.
struct StepBar: View {
    let value: Double
    let steps: Int

    var body: some View {
        HStack(spacing: steps > 20 ? 2 : 3) {
            ForEach(0..<steps, id: \.self) { step in
                let part = min(1, max(0, value * Double(steps) - Double(step)))
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(.primary.opacity(0.22))
                    .overlay(alignment: .leading) {
                        GeometryReader { Rectangle().fill(.primary).frame(width: $0.size.width * part) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            }
        }
        .frame(height: 9)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}
