// The menu that an area can open at the bottom of the screen. The finger on the trackpad chooses
// from it, so it doesn't react to the pointer.

import AppKit
import SwiftUI

@MainActor
final class MenuPanel {
    fileprivate final class Model: ObservableObject {
        @Published var options: [TapAction] = []
        @Published var hasCancel = false
        /// Nil while the finger is out of the area. One past the last option is Cancel.
        @Published var chosen: Int?
    }

    private let model = Model()
    private var panel: EdgePanel?

    func show(_ options: [TapAction], hasCancel: Bool, chosen: Int) {
        model.options = options
        model.hasCancel = hasCancel
        model.chosen = chosen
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
        MenuPopup(options: model.options, hasCancel: model.hasCancel, chosen: model.chosen)
    }
}

/// The popup itself, which Settings shows as well.
struct MenuPopup: View {
    let options: [TapAction]
    let hasCancel: Bool
    let chosen: Int?
    /// In Settings, for a click on an option.
    var select: ((UUID) -> Void)?

    private static let itemWidth = 84.0, spacing = 6.0, padding = 14.0, dividerWidth = 1.0

    static func size(_ count: Int, hasCancel: Bool) -> CGSize {
        let items = Double(count + (hasCancel ? 1 : 0))
        let width = items * itemWidth + max(0, items - 1) * spacing + (hasCancel ? dividerWidth + spacing : 0)
        return CGSize(width: width + 2 * padding, height: 138)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: Self.spacing) {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    item(option.title, isChosen: chosen == index) { OptionIcon(option: option) }
                        .contentShape(Rectangle())
                        .onTapGesture { select?(option.id) }
                }
                if hasCancel {
                    Divider().frame(width: Self.dividerWidth, height: 50)
                    item("Cancel", isChosen: chosen == options.count) { Image(systemName: "xmark").font(.system(size: 22, weight: .medium)) }
                }
            }
            Text(chosen == nil || chosen == options.count ? "Let go to cancel" : "Let go to choose")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(Self.padding)
        .edgeGlass(26)
        .fixedSize()
        .animation(.snappy(duration: 0.15), value: chosen)
    }

    private func item(_ title: String, isChosen: Bool, @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 6) {
            icon().frame(width: 36, height: 36)
            Text(title).font(.caption).lineLimit(2).multilineTextAlignment(.center).frame(height: 28, alignment: .top)
        }
        .frame(width: Self.itemWidth)
        .padding(.vertical, 8)
        .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(isChosen ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct OptionIcon: View {
    let option: TapAction
    var size = 22.0

    var body: some View {
        if [.app, .file].contains(option.kind), !option.target.isEmpty {
            Image(nsImage: NSWorkspace.shared.icon(forFile: option.target)).resizable()
        } else {
            Image(systemName: option.kind.symbol).font(.system(size: size, weight: .medium))
        }
    }
}
