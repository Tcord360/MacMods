// The popup with the last things you copied, side by side, to slide through and paste.

import AppKit
import SwiftUI

@MainActor
final class ClipPanel {
    fileprivate final class Model: ObservableObject {
        @Published var clips: [Clip] = []
        @Published var reversed = false
        @Published var color = Color.accentColor
        @Published var width = ClipPopup.widest
        /// Nil while the finger is out of the area.
        @Published var chosen: Int?
    }

    private let model = Model()
    private var panel: EdgePanel?
    var frame: CGRect? { panel?.frame }

    /// The newest is on the left, or on the right if it's `reversed`.
    func show(_ clips: [Clip], reversed: Bool, color: Color) {
        model.color = color
        model.clips = clips
        model.reversed = reversed
        model.width = ClipPopup.width(clips.count, in: Double(OverlayPanel.currentScreen?.visibleFrame.width ?? 1280))
        model.chosen = 0
        let panel = panel ?? EdgePanel(ClipPanelView(model: model))
        self.panel = panel
        panel.showAtBottom()
    }

    func choose(_ index: Int?) { model.chosen = index }
    func hide() { panel?.orderOut(nil) }
}

private struct ClipPanelView: View {
    @ObservedObject var model: ClipPanel.Model

    var body: some View {
        ClipPopup(clips: model.clips, reversed: model.reversed, width: model.width, chosen: model.chosen)
            .environment(\.selectionColor, model.color)
    }
}

struct ClipPopup: View {
    let clips: [Clip]
    let reversed: Bool
    /// Of each of them.
    let width: Double
    let chosen: Int?
    @Environment(\.selectionColor) private var selectionColor

    nonisolated static let widest = 100.0
    private static let spacing = 4.0, padding = 8.0, height = 72.0

    /// Narrower if they wouldn't all fit on the screen.
    static func width(_ count: Int, in screen: Double) -> Double {
        min(widest, (screen - 60 - 2 * padding) / Double(max(1, count)) - spacing)
    }

    var body: some View {
        let all = Array(clips.enumerated())
        HStack(spacing: Self.spacing) {
            ForEach(reversed ? all.reversed() : all, id: \.element.id) { index, clip in
                let isChosen = chosen == index
                // Dark enough to read them on a white page.
                content(clip)
                    .frame(width: width, height: Self.height)
                    .background(isChosen ? selectionColor : .black.opacity(0.35), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .foregroundStyle(isChosen ? AnyShapeStyle(selectionColor.readable) : AnyShapeStyle(.primary))
                    .accessibilityElement()
                    .accessibilityLabel(clip.title)
            }
        }
        // Out of the area, so letting go does nothing.
        .opacity(chosen == nil ? 0.45 : 1)
        .padding(Self.padding)
        .edgeGlass(18)
        .fixedSize()
    }

    @ViewBuilder private func content(_ clip: Clip) -> some View {
        if clip.symbol == "photo", let image = clip.image {
            Image(nsImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .padding(7)
        } else if clip.symbol == "text.alignleft" {
            Text(clip.title).font(.system(size: 11)).lineLimit(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(8)
        } else {
            VStack(spacing: 4) {
                Group {
                    if let image = clip.image {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: clip.symbol).font(.system(size: 20))
                    }
                }
                .frame(height: 30)
                Text(clip.title).font(.system(size: 10)).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
            }
            .padding(6)
        }
    }
}
