// The menu that an area can open at the bottom of the screen. The finger on the trackpad chooses
// from it, so it doesn't react to the pointer.

import AppKit
import SwiftUI

@MainActor
final class MenuPanel {
    fileprivate final class Model: ObservableObject {
        @Published var options: [TapAction] = []
        @Published var hasCancel = false
        @Published var hasNames = false
        @Published var color = Color.accentColor
        /// Nil while the finger is out of the area. One past the last option is Cancel.
        @Published var chosen: Int?
    }

    private let model = Model()
    private var panel: EdgePanel?

    func show(_ options: [TapAction], _ action: SlideAction, chosen: Int, color: Color) {
        model.options = options
        model.hasCancel = action.hasCancel
        model.hasNames = action.hasNames
        model.chosen = chosen
        model.color = color
        let panel = panel ?? EdgePanel(MenuView(model: model))
        self.panel = panel
        panel.showAtBottom()
    }

    func choose(_ index: Int?) { model.chosen = index }
    func hide() { panel?.orderOut(nil) }
}

private struct MenuView: View {
    @ObservedObject var model: MenuPanel.Model

    var body: some View {
        MenuPopup(options: model.options, hasCancel: model.hasCancel, hasNames: model.hasNames, chosen: model.chosen)
            .environment(\.selectionColor, model.color)
    }
}

/// The popup itself, which Settings shows as well.
struct MenuPopup: View {
    let options: [TapAction]
    let hasCancel: Bool
    let hasNames: Bool
    let chosen: Int?
    /// In Settings, for a click on an option.
    var select: ((UUID) -> Void)?
    @Environment(\.selectionColor) private var selectionColor

    private static let spacing = 3.0, padding = 7.0, dividerWidth = 1.0
    private var itemSize: CGSize { Self.itemSize(hasNames) }
    private static func itemSize(_ hasNames: Bool) -> CGSize { hasNames ? CGSize(width: 68, height: 62) : CGSize(width: 42, height: 42) }

    static func size(_ count: Int, hasCancel: Bool, hasNames: Bool) -> CGSize {
        let items = Double(count + (hasCancel ? 1 : 0))
        let width = items * itemSize(hasNames).width + max(0, items - 1) * spacing + (hasCancel ? dividerWidth + spacing : 0)
        return CGSize(width: width + 2 * padding, height: itemSize(hasNames).height + 2 * padding)
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                item(option.title, isChosen: chosen == index) { OptionIcon(option: option, size: 17) }
                    .contentShape(Rectangle())
                    .onTapGesture { select?(option.id) }
            }
            if hasCancel {
                Divider().frame(width: Self.dividerWidth, height: itemSize.height - 14)
                item("Cancel", isChosen: chosen == options.count) { Image(systemName: "xmark").font(.system(size: 17, weight: .medium)) }
            }
        }
        // Out of the area, so letting go does nothing.
        .opacity(chosen == nil ? 0.45 : 1)
        .padding(Self.padding)
        .edgeGlass(18)
        .fixedSize()
        .animation(.snappy(duration: 0.15), value: chosen)
    }

    private func item(_ title: String, isChosen: Bool, @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 3) {
            icon().frame(width: 28, height: 28)
            if hasNames {
                Text(title).font(.system(size: 9.5)).lineLimit(2).multilineTextAlignment(.center).frame(height: 24, alignment: .top)
            }
        }
        .frame(width: itemSize.width, height: itemSize.height)
        .accessibilityElement()
        .accessibilityLabel(title)
        .foregroundStyle(isChosen ? AnyShapeStyle(selectionColor.readable) : AnyShapeStyle(.primary))
        .background(isChosen ? selectionColor : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct OptionIcon: View {
    let option: TapAction
    var size = 22.0

    var body: some View {
        if [.app, .file].contains(option.kind), !option.target.isEmpty {
            Image(nsImage: NSWorkspace.shared.icon(forFile: option.target)).resizable().scaledToFit()
        } else {
            Image(systemName: option.kind.symbol).font(.system(size: size, weight: .medium))
        }
    }
}
