// Settings › General › Menu Bar Dropdown: drag modules into order and into groups, and choose which
// ones show.

import SwiftUI

struct DropdownEditor: View {
    static let rowHeight: CGFloat = 32
    private static let indent: CGFloat = 24

    @ObservedObject var app: AppController
    @ObservedObject private var colors = SelectionColors.shared

    private struct Drag {
        let row: DropdownLayout.Row
        let startIndex: Int
        var distance: CGFloat
    }
    @State private var drag: Drag?
    /// Goes back to false when a drag ends in any way, also when macOS cancels it.
    @GestureState private var isDragging = false
    /// The group whose name is being typed.
    @FocusState private var editedGroup: String?

    var body: some View {
        let rows = app.dropdown.rows
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows, id: \.self) { row in
                line(row, in: rows)
                    .animation(isLifted(row) ? nil : .easeOut(duration: 0.15), value: rows)
            }
            Button {
                addGroup()
            } label: {
                Label("Add Group", systemImage: "folder.badge.plus")
            }
            .controlSize(.small)
            .frame(height: Self.rowHeight)
        }
        .onChange(of: isDragging) { _, dragging in
            if !dragging { drag = nil }
        }
    }

    // MARK: Lines

    private func line(_ row: DropdownLayout.Row, in rows: [DropdownLayout.Row]) -> some View {
        let lifted = isLifted(row)
        return content(row)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
            .background {
                if lifted {
                    Rectangle()
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                        .padding(.horizontal, -6)
                }
            }
            // The line has already moved to its new place in the list, so only the rest of the
            // distance is left to follow the pointer.
            .offset(y: lifted ? remainingDistance(in: rows) : 0)
            .zIndex(lifted ? 1 : 0)
            .gesture(dragGesture(row))
    }

    @ViewBuilder private func content(_ row: DropdownLayout.Row) -> some View {
        switch row {
        case .module(let id): moduleLine(id)
        case .groupStart(let id): groupLine(id)
        case .groupEnd(let id): groupEndLine(id)
        }
    }

    private var handle: some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func moduleLine(_ id: String) -> some View {
        let tool = app.tool(id)
        let source = ModuleSource.source(id)
        let title = tool?.title ?? source?.name ?? id
        let shown = app.dropdown.isShown(id)
        let group = app.dropdown.group(containing: id)

        return HStack(spacing: 10) {
            handle
            Image(systemName: tool?.symbol ?? source?.symbol ?? "puzzlepiece")
                .foregroundStyle(shown ? colors.onPage : Color.secondary)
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
        .padding(.leading, group == nil ? 0 : Self.indent)
        .contentShape(Rectangle())
        .contextMenu {
            Menu("Move to Group") {
                ForEach(app.dropdown.groups.filter { $0.id != group?.id }, id: \.id) { other in
                    Button(other.title) { app.dropdown.move(id, toGroup: other.id) }
                }
                Divider()
                Button("New Group") { addGroup(with: id) }
            }
            if let group {
                Button("Remove from “\(group.title)”") { app.dropdown.move(id, toGroup: nil) }
            }
            Divider()
            stepButtons(.module(id))
        }
        .accessibilityAction(named: "Move Up") { app.dropdown.step(.module(id), by: -1) }
        .accessibilityAction(named: "Move Down") { app.dropdown.step(.module(id), by: 1) }
    }

    private func groupLine(_ id: String) -> some View {
        let title = app.dropdown.group(id)?.title ?? ""
        return HStack(spacing: 10) {
            handle
            Image(systemName: "folder.fill")
                .foregroundStyle(colors.onPage)
                .frame(width: 22)
                .accessibilityHidden(true)
            TextField("Group name", text: Binding(
                get: { app.dropdown.group(id)?.name ?? "" },
                set: { app.dropdown.renameGroup(id, to: $0) }), prompt: Text("Group name"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(width: 200)
                .focused($editedGroup, equals: id)
                .onSubmit { editedGroup = nil }
            Spacer(minLength: 8)
            Button {
                app.dropdown.removeGroup(id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this group. Its modules stay in the dropdown.")
            .accessibilityLabel("Delete the group \(title)")
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Rename") { editedGroup = id }
            Button("Delete Group") { app.dropdown.removeGroup(id) }
            Divider()
            stepButtons(.groupStart(id))
        }
        .accessibilityAction(named: "Move Up") { app.dropdown.step(.groupStart(id), by: -1) }
        .accessibilityAction(named: "Move Down") { app.dropdown.step(.groupStart(id), by: 1) }
    }

    private func groupEndLine(_ id: String) -> some View {
        let group = app.dropdown.group(id)
        return Text(group?.modules.isEmpty == false ? "End of “\(group?.title ?? "")”" : "Drag modules here")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .padding(.leading, Self.indent)
    }

    @ViewBuilder private func stepButtons(_ row: DropdownLayout.Row) -> some View {
        Button("Move Up") { app.dropdown.step(row, by: -1) }.disabled(!app.dropdown.canStep(row, by: -1))
        Button("Move Down") { app.dropdown.step(row, by: 1) }.disabled(!app.dropdown.canStep(row, by: 1))
    }

    private func note(for tool: MacModPlugin?) -> String? {
        guard let tool else { return "Not installed" }
        return app.isEnabled(tool) ? nil : "Turned off"
    }

    private func addGroup(with module: String? = nil) {
        let id = app.dropdown.addGroup(named: "")
        if let module { app.dropdown.move(module, toGroup: id) }
        // Its name field is there from the next update on.
        DispatchQueue.main.async { editedGroup = id }
    }

    // MARK: Dragging

    /// Whether this line is being dragged, by itself or along with its group.
    private func isLifted(_ row: DropdownLayout.Row) -> Bool {
        guard let drag else { return false }
        if row == drag.row { return true }
        guard case .groupStart(let dragged) = drag.row else { return false }
        switch row {
        case .module(let id): return app.dropdown.group(containing: id)?.id == dragged
        case .groupEnd(let id): return id == dragged
        case .groupStart: return false
        }
    }

    private func remainingDistance(in rows: [DropdownLayout.Row]) -> CGFloat {
        guard let drag, let index = rows.firstIndex(of: drag.row) else { return 0 }
        return drag.distance - CGFloat(index - drag.startIndex) * Self.rowHeight
    }

    private func dragGesture(_ row: DropdownLayout.Row) -> some Gesture {
        // Measured in the window: the line itself moves during the drag.
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                if case .groupEnd = row { return }
                let rows = app.dropdown.rows
                guard let index = rows.firstIndex(of: row) else { return }
                var current = drag?.row == row ? drag! : Drag(row: row, startIndex: index, distance: 0)
                let last = rows.count - app.dropdown.rowCount(movingWith: row)
                let top = -CGFloat(current.startIndex) * Self.rowHeight
                let bottom = CGFloat(last - current.startIndex) * Self.rowHeight
                current.distance = min(max(value.translation.height, top), bottom)
                drag = current
                let target = current.startIndex + Int((current.distance / Self.rowHeight).rounded())
                if target != index { app.dropdown.move(row, to: target) }
            }
    }
}
