// The glass panel with a tile for every window.

import AppKit
import SwiftUI

@MainActor
final class SwitcherPanel {
    private unowned let switcher: WindowSwitcher
    private var panel: OverlayPanel?
    private(set) var columns = 1

    init(switcher: WindowSwitcher) { self.switcher = switcher }

    var isVisible: Bool { panel != nil }

    /// Shows the panel, or fits it to the current windows if it's already up.
    func show() {
        let count = switcher.items.count
        guard count > 0, let screen = panel?.screen ?? OverlayPanel.currentScreen else { return }
        let area = screen.visibleFrame.insetBy(dx: 40, dy: 40)
        let layout = TileLayout(count: count, area: area.size)
        columns = layout.columns

        let view = SwitcherView(switcher: switcher, layout: layout, openedAt: NSEvent.mouseLocation)
        let host = ClickThroughHost(rootView: view)
        let size = host.fittingSize
        let panel = self.panel ?? OverlayPanel()
        panel.contentView = host
        panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// Takes clicks although its panel never becomes the key window.
private final class ClickThroughHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The biggest tiles that fit all windows on the screen.
struct TileLayout: Equatable {
    static let gap: CGFloat = 8
    static let padding: CGFloat = 16
    static let captionHeight: CGFloat = 40

    let columns: Int
    let tileWidth: CGFloat
    var pictureHeight: CGFloat { (tileWidth * 0.6).rounded() }

    init(count: Int, area: CGSize) {
        var width: CGFloat = 220
        var columns = 1
        while true {
            columns = min(count, max(1, Int((area.width - 2 * Self.padding + Self.gap) / (width + Self.gap))))
            let rows = CGFloat((count + columns - 1) / columns)
            let height = rows * (width * 0.6 + Self.captionHeight + Self.gap) + 2 * Self.padding
            if height <= area.height || width < 100 { break }
            width *= 0.9
        }
        self.columns = columns
        tileWidth = width.rounded(.down)
    }
}

struct SwitcherView: View {
    @ObservedObject var switcher: WindowSwitcher
    let layout: TileLayout
    /// Where the pointer was when the panel came up. It only selects once it has moved.
    let openedAt: NSPoint

    var body: some View {
        let grid = Array(repeating: GridItem(.fixed(layout.tileWidth), spacing: TileLayout.gap), count: layout.columns)
        LazyVGrid(columns: grid, spacing: TileLayout.gap) {
            ForEach(Array(switcher.items.enumerated()), id: \.element.id) { index, item in
                WindowTile(item: item, preview: preview(of: item), selected: index == switcher.selection, layout: layout)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active = phase else { return }
                        let now = NSEvent.mouseLocation
                        if hypot(now.x - openedAt.x, now.y - openedAt.y) > 4 { switcher.select(item.id) }
                    }
                    .onTapGesture {
                        switcher.select(item.id)
                        switcher.switchToSelection()
                    }
            }
        }
        .padding(TileLayout.padding)
        .modifier(GlassCard(radius: 26))
        .fixedSize()
    }

    private func preview(of item: SwitchItem) -> NSImage? {
        guard switcher.showPreviews, let number = item.windowID else { return nil }
        return switcher.previews[number]
    }
}

private struct WindowTile: View {
    let item: SwitchItem
    let preview: NSImage?
    let selected: Bool
    let layout: TileLayout

    var body: some View {
        let color = Color(nsColor: ModColor.selection)
        VStack(spacing: 6) {
            ZStack {
                if let preview {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                } else {
                    icon(layout.pictureHeight * 0.6)
                }
            }
            .frame(width: layout.tileWidth - 20, height: layout.pictureHeight - 12)
            .opacity(item.kind == .minimized ? 0.6 : 1)

            HStack(spacing: 6) {
                if preview != nil { icon(18) }
                Text(item.title.isEmpty ? item.appName : item.title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.kind == .minimized {
                    Image(systemName: "minus.circle").foregroundStyle(.secondary)
                }
            }
            .frame(height: 20)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .frame(width: layout.tileWidth, height: layout.pictureHeight + TileLayout.captionHeight, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(selected ? color.opacity(0.28) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(selected ? color : .clear, lineWidth: 2))
        .accessibilityElement()
        .accessibilityLabel(item.title.isEmpty ? item.appName : "\(item.title), \(item.appName)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func icon(_ size: CGFloat) -> some View {
        Image(nsImage: item.app.icon ?? NSImage()).resizable().frame(width: size, height: size)
    }
}
