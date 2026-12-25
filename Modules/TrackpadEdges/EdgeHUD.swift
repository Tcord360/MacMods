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
        /// A row of places, like desktops, and which one you're at.
        @Published var dots: (count: Int, chosen: Int)?
        /// Only the icon and the title.
        @Published var isSmall = false
        /// Of the bar and the dots, if it's not just white.
        @Published var color: Color?
    }

    private let model = Model()
    private var panel: EdgePanel?
    private var hiding: DispatchWorkItem?
    var color: Color? {
        get { model.color }
        set { if model.color != newValue { model.color = newValue } }
    }
    /// What the size of the popup depends on.
    private var shape = ""

    func show(_ symbol: String, _ title: String, _ value: Double? = nil, steps: Int = 16, dots: (count: Int, chosen: Int)? = nil, isSmall: Bool = false) {
        model.symbol = symbol
        model.title = title
        model.value = value
        model.steps = steps
        model.dots = dots
        model.isSmall = isSmall
        let panel = panel ?? EdgePanel(HUDView(model: model))
        self.panel = panel
        panel.alphaValue = 1
        // During a slide only the numbers change. Measuring for every step would keep the Mac busy.
        let new = "\(isSmall) \(value != nil) \(dots?.count ?? 0) \(isSmall || title.count > 22 ? title : "")"
        if !panel.isVisible || new != shape { panel.showAtBottom() }
        shape = new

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
        if model.isSmall {
            HStack(spacing: 7) {
                Image(systemName: model.symbol).font(.system(size: 13, weight: .medium))
                Text(model.title).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .edgeGlass(17)
            .fixedSize()
        } else {
            full
        }
    }

    private var full: some View {
        HStack(spacing: 14) {
            Image(systemName: model.symbol).font(.system(size: 20, weight: .medium)).frame(width: 28)
            VStack(alignment: .leading, spacing: 8) {
                Text(model.title).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(2)
                if let value = model.value { StepBar(value: value, steps: model.steps, color: model.color) }
                if let dots = model.dots {
                    HStack(spacing: 5) {
                        ForEach(0..<dots.count, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(index == dots.chosen ? AnyShapeStyle(model.color ?? .primary) : AnyShapeStyle(.primary.opacity(0.22)))
                                .frame(maxWidth: 26)
                                .frame(height: 15)
                        }
                    }
                }
            }
        }
        .frame(width: 270, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
        .edgeGlass(26)
        .fixedSize()
    }
}

/// A level as one thin bar with fine lines between its steps, like macOS's own. The trackpad clicks each time one fills up or empties.
struct StepBar: View {
    let value: Double
    let steps: Int
    var color: Color?

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<steps, id: \.self) { step in
                let part = min(1, max(0, value * Double(steps) - Double(step)))
                Rectangle()
                    .fill(.primary.opacity(0.25))
                    .overlay(alignment: .leading) {
                        GeometryReader { Rectangle().fill(color ?? .primary).frame(width: $0.size.width * part) }
                    }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}
