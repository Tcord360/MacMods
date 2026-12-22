// Settings › General › Menu Bar Dropdown: drag modules into order and choose which ones show.

import SwiftUI

struct DropdownEditor: View {
    static let rowHeight: CGFloat = 34

    @ObservedObject var app: AppController

    private struct Drag {
        let id: String
        let startIndex: Int
        var distance: CGFloat
    }
    @State private var drag: Drag?
    /// Goes back to false when a drag ends in any way, also when macOS cancels it.
    @GestureState private var isDragging = false

    var body: some View {
        let order = app.dropdown.order
        VStack(spacing: 0) {
            ForEach(order, id: \.self) { id in
                row(id, index: order.firstIndex(of: id) ?? 0, count: order.count)
                    .animation(drag?.id == id ? nil : .easeOut(duration: 0.15), value: order)
            }
        }
        .onChange(of: isDragging) { _, dragging in
            if !dragging { drag = nil }
        }
    }

    private func row(_ id: String, index: Int, count: Int) -> some View {
        let tool = app.tool(id)
        let source = ModuleSource.source(id)
        let title = tool?.title ?? source?.name ?? id
        let shown = app.dropdown.isShown(id)
        let lifted = drag?.id == id

        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Image(systemName: tool?.symbol ?? source?.symbol ?? "puzzlepiece")
                .foregroundStyle(shown ? Color.accentColor : Color.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(shown ? .primary : .secondary)
            if let note = note(for: tool) {
                Text(note).font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            Toggle("Show \(title) in the dropdown", isOn: Binding(
                get: { app.dropdown.isShown(id) },
                set: { app.dropdown.setShown(id, $0) }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .background {
            if lifted {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                    .padding(.horizontal, -6)
            }
        }
        // The row has already moved to its new place in the list, so only the rest of the
        // distance is left to follow the pointer.
        .offset(y: lifted ? drag!.distance - CGFloat(index - drag!.startIndex) * Self.rowHeight : 0)
        .zIndex(lifted ? 1 : 0)
        .gesture(dragGesture(id))
        .contextMenu {
            Button("Move Up") { app.dropdown.move(id, to: index - 1) }.disabled(index == 0)
            Button("Move Down") { app.dropdown.move(id, to: index + 1) }.disabled(index == count - 1)
        }
        .accessibilityAction(named: "Move Up") { app.dropdown.move(id, to: index - 1) }
        .accessibilityAction(named: "Move Down") { app.dropdown.move(id, to: index + 1) }
    }

    private func note(for tool: MacModPlugin?) -> String? {
        guard let tool else { return "Not installed" }
        return app.isEnabled(tool) ? nil : "Turned off"
    }

    private func dragGesture(_ id: String) -> some Gesture {
        // Measured on screen: the row itself moves during the drag.
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                let order = app.dropdown.order
                guard let index = order.firstIndex(of: id) else { return }
                var current = drag?.id == id ? drag! : Drag(id: id, startIndex: index, distance: 0)
                let top = -CGFloat(current.startIndex) * Self.rowHeight
                let bottom = CGFloat(order.count - 1 - current.startIndex) * Self.rowHeight
                current.distance = min(max(value.translation.height, top), bottom)
                drag = current
                let target = current.startIndex + Int((current.distance / Self.rowHeight).rounded())
                if target != index { app.dropdown.move(id, to: target) }
            }
    }
}
