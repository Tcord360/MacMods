// A short list with a handle on each row to drag it to another place.

import AppKit
import SwiftUI

struct ReorderList<Item: Identifiable, Row: View>: View where Item.ID == UUID {
    let items: [Item]
    let selected: UUID?
    let name: (Item) -> String
    let select: (UUID) -> Void
    let move: (UUID, Int) -> Void
    let remove: (UUID) -> Void
    @ViewBuilder let row: (Item) -> Row

    @Environment(\.selectionColor) private var selectionColor
    /// The item that's being dragged, where it started and how far the pointer has gone.
    @State private var dragged: (id: UUID, from: Int, by: Double)?

    private let rowHeight = 34.0

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                line(item, index)
                    .offset(y: offset(item.id, index))
                    .zIndex(dragged?.id == item.id ? 1 : 0)
            }
        }
    }

    private func line(_ item: Item, _ index: Int) -> some View {
        let isSelected = selected == item.id
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 26, height: rowHeight)
                .contentShape(Rectangle())
                .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
                // Global, because the row itself moves along.
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag(item.id, by: $0.translation.height) }
                    .onEnded { _ in withAnimation(.snappy(duration: 0.15)) { dragged = nil } })
                .help("Drag to change the order")
            row(item)
            Spacer(minLength: 0)
            Button { remove(item.id) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(name(item))")
        }
        .padding(.trailing, 8)
        .frame(height: rowHeight)
        .background(isSelected ? AnyShapeStyle(selectionColor.opacity(0.22)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { select(item.id) }
        .contextMenu {
            Button("Move Up") { move(item.id, index - 1) }.disabled(index == 0)
            Button("Move Down") { move(item.id, index + 1) }.disabled(index == items.count - 1)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func offset(_ id: UUID, _ index: Int) -> Double {
        guard let dragged, dragged.id == id else { return 0 }
        // Its place in the list already changed; the rest is how far it is from there.
        let top = Double(dragged.from) * rowHeight + dragged.by
        return min(Double(items.count - 1) * rowHeight, max(0, top)) - Double(index) * rowHeight
    }

    private func drag(_ id: UUID, by distance: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let from = dragged?.id == id ? dragged?.from ?? index : index
        dragged = (id, from, distance)
        let to = min(items.count - 1, max(0, from + Int((distance / rowHeight).rounded())))
        guard to != index else { return }
        move(id, to)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

extension View {
    /// Something colorful behind the preview of a popup, so you can see its glass.
    func popupPreview() -> some View {
        frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(LinearGradient(colors: [.indigo.opacity(0.55), .teal.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
