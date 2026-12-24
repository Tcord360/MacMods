// The settings of an option slider: a preview of its popup, the options in their order, and what
// the selected one does.

import AppKit
import SwiftUI

struct OptionSettings: View {
    @Binding var slide: SlideAction
    @State private var selection: UUID?
    /// The option that's being dragged, where it started and how far the pointer has gone.
    @State private var dragged: (id: UUID, from: Int, by: Double)?

    private static let rowHeight = 34.0
    private static let previewWidth = 450.0

    private var selected: Int? { slide.options.firstIndex { $0.id == selection } ?? slide.options.indices.first }

    var body: some View {
        preview
        list
        if let selected {
            TapSettings(title: "Option \(selected + 1)", tap: option(slide.options[selected]))
        }
        Toggle("Show the names in the popup", isOn: $slide.hasNames)
        Toggle("Cancel at the right end", isOn: $slide.hasCancel)
    }

    // MARK: Preview

    private var preview: some View {
        let items = slide.menuItems
        let size = MenuPopup.size(items.count, hasCancel: slide.hasCancel, hasNames: slide.hasNames)
        // A long one scrolls, so it can still be read.
        let scale = max(0.66, min(1, Self.previewWidth / size.width))
        let popup = MenuPopup(options: items, hasCancel: slide.hasCancel, hasNames: slide.hasNames, chosen: selected.flatMap { at in items.firstIndex { $0.id == slide.options[at].id } }) {
            selection = $0
        }
        .scaleEffect(scale)
        .frame(width: size.width * scale, height: size.height * scale)
        return ZStack {
            if items.isEmpty {
                Text("Add an option to see the popup").foregroundStyle(.secondary).frame(height: 80)
            } else if size.width * scale > Self.previewWidth {
                ScrollView(.horizontal) { popup.padding(.horizontal, 12) }
            } else {
                popup
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(LinearGradient(colors: [.indigo.opacity(0.55), .teal.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .help("This is the popup at the bottom of the screen. Click an option to change it.")
    }

    // MARK: Options

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(slide.options.enumerated()), id: \.element.id) { index, option in
                row(option, index)
                    .offset(y: offset(option, index))
                    .zIndex(dragged?.id == option.id ? 1 : 0)
            }
            Menu {
                group("Open and run", TapKind.open)
                group("Media", TapKind.media)
                group("Mac", TapKind.system)
            } label: {
                Label("Add Option", systemImage: "plus")
            }
            .fixedSize()
            .disabled(slide.options.count >= SlideAction.maxOptions)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
    }

    private func group(_ title: String, _ kinds: [TapKind]) -> some View {
        Section(title) {
            ForEach(kinds) { kind in
                Button {
                    let new = TapAction(kind: kind)
                    slide.options.append(new)
                    selection = new.id
                } label: {
                    Label(kind.label, systemImage: kind.symbol)
                }
            }
        }
    }

    private func row(_ option: TapAction, _ index: Int) -> some View {
        let isSelected = selected == index
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 26, height: Self.rowHeight)
                .contentShape(Rectangle())
                .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
                // Global, because the row itself moves along.
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag(option.id, by: $0.translation.height) }
                    .onEnded { _ in withAnimation(.snappy(duration: 0.15)) { dragged = nil } })
                .help("Drag to change the order")
            OptionIcon(option: option, size: 14).frame(width: 26, height: 20)
            Text(option.title).lineLimit(1)
            Spacer(minLength: 0)
            Button { slide.options.removeAll { $0.id == option.id } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(option.title)")
        }
        .padding(.trailing, 8)
        .frame(height: Self.rowHeight)
        .background(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.22)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { selection = option.id }
        .contextMenu {
            Button("Move Up") { slide.move(option.id, to: index - 1) }.disabled(index == 0)
            Button("Move Down") { slide.move(option.id, to: index + 1) }.disabled(index == slide.options.count - 1)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func offset(_ option: TapAction, _ index: Int) -> Double {
        guard let dragged, dragged.id == option.id else { return 0 }
        // Its place in the list already changed; the rest is how far it is from there.
        let top = Double(dragged.from) * Self.rowHeight + dragged.by
        return min(Double(slide.options.count - 1) * Self.rowHeight, max(0, top)) - Double(index) * Self.rowHeight
    }

    private func drag(_ id: UUID, by distance: Double) {
        guard let index = slide.options.firstIndex(where: { $0.id == id }) else { return }
        let from = dragged?.id == id ? dragged?.from ?? index : index
        dragged = (id, from, distance)
        selection = id
        let to = min(slide.options.count - 1, max(0, from + Int((distance / Self.rowHeight).rounded())))
        guard to != index else { return }
        slide.move(id, to: to)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// By its id, because its place can change while it's being edited.
    private func option(_ option: TapAction) -> Binding<TapAction> {
        Binding { slide.options.first { $0.id == option.id } ?? option } set: { new in
            if let index = slide.options.firstIndex(where: { $0.id == option.id }) { slide.options[index] = new }
        }
    }
}
