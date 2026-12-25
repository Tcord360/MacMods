// The settings of an option slider: a preview of its popup, the options in their order, and what
// the selected one does.

import AppKit
import SwiftUI

struct OptionSettings: View {
    @Binding var slide: SlideAction
    @State private var selection: UUID?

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
        .popupPreview()
        .help("This is the popup at the bottom of the screen. Click an option to change it.")
    }

    // MARK: Options

    private var list: some View {
        VStack(spacing: 0) {
            ReorderList(items: slide.options, selected: selected.map { slide.options[$0].id }, name: \.title) {
                selection = $0
            } move: { id, index in
                selection = id
                slide.move(id, to: index)
            } remove: { id in
                slide.options.removeAll { $0.id == id }
            } row: { option in
                OptionIcon(option: option, size: 14).frame(width: 26, height: 20)
                Text(option.title).lineLimit(1)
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

    /// By its id, because its place can change while it's being edited.
    private func option(_ option: TapAction) -> Binding<TapAction> {
        Binding { slide.options.first { $0.id == option.id } ?? option } set: { new in
            if let index = slide.options.firstIndex(where: { $0.id == option.id }) { slide.options[index] = new }
        }
    }
}
