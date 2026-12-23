// The part of the Settings page about drawing shapes.

import SwiftUI

struct ShapeSection: View {
    @ObservedObject var edges: TrackpadEdges
    @State private var draws = false

    var body: some View {
        Section {
            Picker("Draw while you hold", selection: $edges.settings.shapes.key) {
                ForEach(DrawKey.allCases) { Text($0.label).tag($0) }
            }
            ForEach($edges.settings.shapes.shapes) { $shape in
                HStack(alignment: .top, spacing: 10) {
                    ShapePicture(points: shape.points).frame(width: 26, height: 26)
                    VStack {
                        TapSettings(title: shape.name, tap: $shape.action, test: { edges.perform(shape.action) },
                                    remove: { edges.settings.shapes.shapes.removeAll { $0.id == shape.id } })
                    }
                }
            }
        } header: {
            HStack {
                Text("Draw a shape")
                Spacer()
                Menu("Add") {
                    ForEach(ShapePreset.allCases) { preset in
                        Button(preset.label) { add(DrawnShape(name: preset.label, preset: preset)) }
                            .disabled(edges.settings.shapes.shapes.contains { $0.preset == preset })
                    }
                    Divider()
                    Button("Draw your own…") { draws = true }
                }
                .fixedSize()
                .disabled(edges.settings.shapes.shapes.count >= ShapeSettings.maxShapes)
            }
        } footer: {
            SectionNote("Hold \(edges.settings.shapes.key.label), draw the shape anywhere on the trackpad with one finger, and let go. You can draw it in either direction, and a circle or square can start anywhere. The pointer goes back to where it was.")
        }
        .sheet(isPresented: $draws) { ShapeRecorder(edges: edges, save: add) }
    }

    private func add(_ shape: DrawnShape) { edges.settings.shapes.shapes.append(shape) }
}

/// A shape as a line.
struct ShapePicture: View {
    let points: [CGPoint]

    var body: some View {
        Canvas { context, size in
            guard let first = points.first else { return }
            let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            let width = max(2, min(size.width, size.height) / 14)
            let scale = (min(size.width, size.height) - 2 * width) / max(box.width, box.height, 0.001)
            let line = points.map { CGPoint(x: size.width / 2 + ($0.x - box.midX) * scale, y: size.height / 2 + ($0.y - box.midY) * scale) }
            var path = Path()
            path.addLines(line)
            context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }
}

struct ShapeRecorder: View {
    @ObservedObject var edges: TrackpadEdges
    let save: (DrawnShape) -> Void

    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    /// The shape there already is that this one looks too much like.
    private var twin: String? {
        let drawing = ShapeMatcher.normalized(edges.drawn)
        let known = edges.settings.shapes.shapes + ShapePreset.allCases.map { DrawnShape(name: $0.label, preset: $0) }
        return known.first { ShapeMatcher.distance(drawing, $0.points) < ShapeMatcher.tolerance * 0.7 }?.name
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("Hold \(edges.settings.shapes.key.label) and draw your shape on the trackpad").font(.headline)
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.5))
                if edges.drawn.isEmpty { Text("Nothing drawn yet").foregroundStyle(.secondary) } else { ShapePicture(points: edges.drawn).padding(16) }
            }
            .frame(height: 200)
            if !edges.drawn.isEmpty, let twin {
                Label("This looks a lot like \(twin), so they can get mixed up.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            TextField("Name", text: $name, prompt: Text("Name"))
            HStack {
                if !edges.drawn.isEmpty { Text("Draw again to replace it.").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(DrawnShape(name: name.isEmpty ? "My shape" : name, drawn: ShapeMatcher.normalized(edges.drawn)))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(edges.drawn.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { edges.recordsShape = true }
        .onDisappear { edges.recordsShape = false }
    }
}
