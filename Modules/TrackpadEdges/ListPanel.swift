// The popup with your logins, to slide through.

import AppKit
import SwiftUI

struct ListItem: Identifiable {
    let id: UUID
    let title: String
    var detail = ""
    let symbol: String
}

@MainActor
final class ListPanel {
    fileprivate final class Model: ObservableObject {
        @Published var items: [ListItem] = []
        @Published var color = Color.accentColor
        /// Nil while the finger is out of the area.
        @Published var chosen: Int?
    }

    private let model = Model()
    private var panel: EdgePanel?

    func show(_ items: [ListItem], color: Color) {
        model.color = color
        model.items = items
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

    var body: some View { ListPopup(items: model.items, chosen: model.chosen).environment(\.selectionColor, model.color) }
}

/// The popup itself, which Settings shows as well.
struct ListPopup: View {
    let items: [ListItem]
    let chosen: Int?
    @Environment(\.selectionColor) private var selectionColor

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isChosen = chosen == index
                HStack(spacing: 9) {
                    Image(systemName: item.symbol).frame(width: 26, height: 22)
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
                .foregroundStyle(isChosen ? AnyShapeStyle(selectionColor.readable) : AnyShapeStyle(.primary))
                .background(isChosen ? selectionColor : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .frame(width: 320)
        .padding(9)
        .edgeGlass(18)
        .fixedSize()
        .opacity(chosen == nil ? 0.45 : 1)
    }
}
