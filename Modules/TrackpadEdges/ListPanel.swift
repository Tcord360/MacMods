// A popup with a list to slide through: what you copied, with the newest at the bottom, or your
// logins in their own order.

import AppKit
import SwiftUI

struct ListItem: Identifiable {
    let id: UUID
    let title: String
    var detail = ""
    let symbol: String
    var image: NSImage?
}

@MainActor
final class ListPanel {
    fileprivate final class Model: ObservableObject {
        @Published var items: [ListItem] = []
        @Published var goesUp = false
        /// Nil while the finger is out of the area.
        @Published var chosen: Int?
    }

    private let model = Model()
    private var panel: EdgePanel?

    /// `goesUp`: the first one is at the bottom.
    func show(_ items: [ListItem], goesUp: Bool) {
        model.items = items
        model.goesUp = goesUp
        model.chosen = 0
        let panel = panel ?? EdgePanel(ListPanelView(model: model))
        self.panel = panel
        panel.showAtBottom()
    }

    func choose(_ index: Int?) { model.chosen = index }
    func hide() { panel?.orderOut(nil) }
}

private struct ListPanelView: View {
    @ObservedObject var model: ListPanel.Model

    var body: some View { ListPopup(items: model.items, goesUp: model.goesUp, chosen: model.chosen) }
}

/// The popup itself, which Settings shows as well.
struct ListPopup: View {
    let items: [ListItem]
    let goesUp: Bool
    let chosen: Int?

    var body: some View {
        let rows = Array(items.enumerated())
        VStack(spacing: 2) {
            ForEach(goesUp ? rows.reversed() : rows, id: \.element.id) { index, item in
                let isChosen = chosen == index
                HStack(spacing: 9) {
                    Group {
                        if let image = item.image {
                            Image(nsImage: image).resizable().scaledToFit()
                        } else {
                            Image(systemName: item.symbol)
                        }
                    }
                    .frame(width: 26, height: 22)
                    Text(item.title).font(.callout).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if !item.detail.isEmpty {
                        Text(item.detail).font(.caption).lineLimit(1).truncationMode(.middle).opacity(0.75)
                            // A long name makes room for it, because it tells two accounts apart.
                            .frame(maxWidth: 160, alignment: .trailing)
                            .fixedSize(horizontal: item.detail.count < 24, vertical: false)
                            .layoutPriority(1)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isChosen ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .frame(width: 320)
        .padding(9)
        .edgeGlass(18, isFrosted: true)
        .fixedSize()
        .opacity(chosen == nil ? 0.45 : 1)
    }
}
