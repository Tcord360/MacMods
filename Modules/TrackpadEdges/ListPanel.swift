// A popup with a list to slide through: what you copied, or your logins. The first one is at the
// bottom, so sliding up goes up in the list.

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
        /// Nil while the finger is out of the area.
        @Published var chosen: Int?
    }

    private let model = Model()
    private var panel: EdgePanel?

    func show(_ items: [ListItem], chosen: Int) {
        model.items = items
        model.chosen = chosen
        let panel = panel ?? EdgePanel(ListPanelView(model: model))
        self.panel = panel
        panel.showAtBottom()
    }

    func choose(_ index: Int?) { model.chosen = index }
    func hide() { panel?.orderOut(nil) }
}

private struct ListPanelView: View {
    @ObservedObject var model: ListPanel.Model

    var body: some View { ListPopup(items: model.items, chosen: model.chosen) }
}

/// The popup itself, which Settings shows as well.
struct ListPopup: View {
    let items: [ListItem]
    let chosen: Int?

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(items.enumerated().reversed()), id: \.element.id) { index, item in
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
                    Text(item.title).font(.callout).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                    Spacer(minLength: 0)
                    if !item.detail.isEmpty {
                        Text(item.detail).font(.caption).lineLimit(1).truncationMode(.middle).opacity(0.75)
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
        .edgeGlass(18)
        .fixedSize()
        .opacity(chosen == nil ? 0.45 : 1)
    }
}
