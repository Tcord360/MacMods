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
            SectionNote("Hold \(edges.settings.shapes.key.label), draw the shape anywhere on the trackpad with one finger, and let go. You can draw it in either direction, and a circle or square can start anywhere. The pointer stays where it is while you draw.")
        }
        .sheet(isPresented: $draws) { ShapeRecorder(edges: edges, save: add) }
    }

    private func add(_ shape: DrawnShape) { edges.settings.shapes.shapes.append(shape) }
}

/// A shape as a line. Not a Canvas, because that needs a graphics chip, which virtual Macs don't have.
struct ShapePicture: View {
    let points: [CGPoint]
    @Environment(\.selectionColor) private var selectionColor

    var body: some View {
        GeometryReader { space in
            let size = min(space.size.width, space.size.height), width = max(2, size / 14)
            ShapeLine(points: points, inset: width)
                .stroke(selectionColor, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct ShapeLine: Shape {
    let points: [CGPoint]
    let inset: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        let scale = (min(rect.width, rect.height) - 2 * inset) / max(box.width, box.height, 0.001)
        path.addLines(points.map { CGPoint(x: rect.midX + ($0.x - box.midX) * scale, y: rect.midY + ($0.y - box.midY) * scale) })
        return path
    }
}

/// The line while it's being drawn, at its place on the trackpad.
private struct SketchLine: Shape {
    let points: [CGPoint]
    let pad: CGSize

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let scale = min(rect.width / pad.width, rect.height / pad.height)
        let left = rect.midX - pad.width * scale / 2, top = rect.midY - pad.height * scale / 2
        path.addLines(points.map { CGPoint(x: left + $0.x * scale, y: top + $0.y * scale) })
        return path
    }
}

/// The shape that was drawn last, or the line that's being drawn now.
private struct DrawingBoard: View {
    @ObservedObject var sketch: LiveDrawing
    let drawn: [CGPoint]
    @Environment(\.selectionColor) private var selectionColor

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.5))
            if !sketch.points.isEmpty {
                SketchLine(points: sketch.points, pad: sketch.pad)
                    .stroke(selectionColor, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    .padding(8)
            } else if drawn.isEmpty {
                Text("Nothing drawn yet").foregroundStyle(.secondary)
            } else {
                ShapePicture(points: drawn).padding(16)
            }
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
            DrawingBoard(sketch: edges.sketch, drawn: edges.drawn).frame(height: 200)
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
