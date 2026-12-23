// The picture of the trackpad in Settings, at its real proportions. Click an area to choose what it
// does, drag the boundaries between areas, and drag a new area onto an edge.

import AppKit
import SwiftUI

struct PadEditor: View {
    @ObservedObject var edges: TrackpadEdges
    @Binding var selection: Place

    private struct Spot {
        var edge: Edge
        var index: Int
        var range: ClosedRange<Double>
    }

    /// Where the pointer is with a new area.
    @State private var newArea: CGPoint?
    /// The boundary that's being dragged, while it's on a round spot.
    @State private var snapped: CGRect?

    private static let width = 452.0
    private var pad: CGSize { edges.padSize }
    private var scale: Double { Self.width / pad.width }
    private var height: Double { pad.height * scale }

    var body: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quaternary.opacity(0.5))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator))
                ZStack(alignment: .topLeading) {
                    ForEach(Corner.allCases) { zone(.corner($0)) }
                    ForEach(Edge.allCases) { edge in
                        ForEach(Array(edges.settings[edge].areas.enumerated()), id: \.element.id) { index, _ in zone(.edge(edge, index)) }
                    }
                }
                ForEach(Edge.allCases) { edge in
                    ForEach(edges.settings[edge].cuts.indices, id: \.self) { handle(edge, $0) }
                }
                if let snapped { place(RoundedRectangle(cornerRadius: 1).fill(.yellow), snapped) }
                if let spot = newArea.flatMap(spot(at:)) {
                    place(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.6)), scaled(edges.settings.rect(spot.edge, spot.range, pad)))
                }
                TouchDots(touches: edges.touches, settings: edges.settings, pad: pad, scale: scale)
                    .allowsHitTesting(false)
            }
            .frame(width: Self.width, height: height)

            HStack(spacing: 10) {
                chip
                    .opacity(newArea == nil ? 1 : 0.4)
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("editor"))
                        .onChanged { newArea = $0.location }
                        .onEnded { drop(at: $0.location) })
                    .help("Drag this onto an edge to give it one more area")
                Text("Drag it onto an edge, then drag the lines between areas to resize them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(width: Self.width)
        }
        .overlay(alignment: .topLeading) {
            if let newArea { chip.position(newArea).allowsHitTesting(false) }
        }
        .coordinateSpace(name: "editor")
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private var chip: some View {
        Label("New area", systemImage: "plus.rectangle.on.rectangle")
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.18), in: Capsule())
            .contentShape(Capsule())
            .fixedSize()
    }

    private func scaled(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    }

    private func place(_ view: some View, _ rect: CGRect) -> some View {
        view.frame(width: max(1, rect.width), height: max(1, rect.height)).position(x: rect.midX, y: rect.midY)
    }

    // MARK: Areas

    private func zone(_ at: Place) -> some View {
        let area = edges.settings[at]
        let rect = scaled(edges.settings.rect(at, pad)).insetBy(dx: 1, dy: 1)
        let isSelected = selection == at
        let shape = outline(at)
        return place(
            shape.fill(area.color.opacity(area.isOff ? 0.12 : isSelected ? 0.55 : 0.35))
                .overlay { AreaIcons(area: area, size: rect.size) }
                .overlay { shape.strokeBorder(isSelected ? Color.accentColor : area.color.opacity(0.5), lineWidth: isSelected ? 2.5 : 1) }
                .contentShape(Rectangle())
                .onTapGesture { selection = at }
                .accessibilityElement()
                .accessibilityLabel(edges.settings.label(at))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selection = at }
                .help(edges.settings.label(at)),
            rect)
    }

    /// An area in a corner follows the round corner of the trackpad.
    private func outline(_ at: Place) -> UnevenRoundedRectangle {
        func radius(_ corner: Corner) -> Double { at == .corner(corner) ? 13 : 5 }
        return UnevenRoundedRectangle(topLeadingRadius: radius(.topLeft), bottomLeadingRadius: radius(.bottomLeft),
                                      bottomTrailingRadius: radius(.bottomRight), topTrailingRadius: radius(.topRight), style: .continuous)
    }

    // MARK: Boundaries

    private func line(_ edge: Edge, _ fraction: Double) -> CGRect {
        let rect = scaled(edges.settings.rect(edge, fraction...fraction, pad))
        return edge.isHorizontal ? rect.insetBy(dx: -1.5, dy: 0) : rect.insetBy(dx: 0, dy: -1.5)
    }

    private func handle(_ edge: Edge, _ index: Int) -> some View {
        let rect = line(edge, edges.settings[edge].cuts[index])
        let grip = edge.isHorizontal ? rect.insetBy(dx: -5, dy: 0) : rect.insetBy(dx: 0, dy: -5)
        return place(
            Color.clear.contentShape(Rectangle())
                .overlay {
                    Capsule().fill(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1.5)
                        .frame(width: edge.isHorizontal ? 5 : rect.width * 0.7, height: edge.isHorizontal ? rect.height * 0.7 : 5)
                }
                .onHover { inside in
                    if inside { (edge.isHorizontal ? NSCursor.resizeLeftRight : .resizeUpDown).push() } else { NSCursor.pop() }
                }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("editor"))
                    .onChanged { drag(edge, index, to: $0.location) }
                    .onEnded { _ in snapped = nil })
                .help("Drag to resize. Hold ⌘ to place it exactly."),
            grip)
    }

    private func drag(_ edge: Edge, _ index: Int, to point: CGPoint) {
        guard edges.settings[edge].cuts.indices.contains(index) else { return }
        let fraction = edges.settings.position(CGPoint(x: point.x / scale, y: point.y / scale), on: edge, pad).fraction
        let result = edges.settings.cut(index, of: edge, draggedTo: fraction, pad, freely: NSEvent.modifierFlags.contains(.command))
        if result.at != edges.settings[edge].cuts[index] {
            edges.settings[edge].cuts[index] = result.at
            if result.snapped { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
        snapped = result.snapped ? line(edge, result.at) : nil
    }

    // MARK: New areas

    private func spot(at point: CGPoint) -> Spot? {
        let at = CGPoint(x: point.x / scale, y: point.y / scale)
        let near = Edge.allCases
            .map { ($0, edges.settings.position(at, on: $0, pad)) }
            .filter { abs($0.1.distance) < max(15, edges.settings[$0.0].depth) && (0...1).contains($0.1.fraction) }
            .min { abs($0.1.distance) < abs($1.1.distance) }
        guard let (edge, position) = near,
              let spot = edges.settings[edge].insertion(at: position.fraction, max: edge.maxAreas,
                                                        minLength: EdgeSettings.minLength / edges.settings.span(edge, pad).length) else { return nil }
        return Spot(edge: edge, index: spot.index, range: spot.range)
    }

    private func drop(at point: CGPoint) {
        defer { newArea = nil }
        guard let spot = spot(at: point) else { return }
        edges.settings[spot.edge].insert(EdgeArea(), (spot.index, spot.range))
        selection = .edge(spot.edge, spot.index)
    }
}

/// What an area does, as small icons that fit in it.
private struct AreaIcons: View {
    let area: EdgeArea
    let size: CGSize

    var body: some View {
        let symbols = ([area.slide.kind == .none ? nil : area.slide.kind.symbol] + area.activeTaps.map(\.kind.symbol)).compactMap { $0 }
        let long = max(size.width, size.height)
        let icon = min(15, max(7, min(size.width, size.height) * 0.5))
        let isWide = size.width >= size.height
        // Symbols can be a good deal wider than they're high.
        let room = max(1, Int((long - 4) / (icon * (isWide ? 1.7 : 1.2) + 5)))
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 5))
        layout {
            ForEach(Array(symbols.prefix(room).enumerated()), id: \.offset) { Image(systemName: $0.element) }
        }
        .font(.system(size: icon, weight: .medium))
        .foregroundStyle(.primary)
    }
}

/// The fingers on the trackpad right now, and the area they're in.
private struct TouchDots: View {
    @ObservedObject var touches: LiveTouches
    let settings: EdgeSettings
    let pad: CGSize
    let scale: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(touches.contacts, id: \.id) { contact in
                Circle().fill(.primary.opacity(0.35))
                    .overlay(Circle().strokeBorder(settings.place(at: contact.at, pad) == nil ? Color.secondary : .accentColor, lineWidth: 2))
                    .frame(width: 22, height: 22)
                    .position(x: contact.at.x * scale, y: contact.at.y * scale)
            }
        }
    }
}

extension EdgeArea {
    /// Sliders, buttons and areas that are both each have their own color.
    var color: Color {
        if isOff { return .secondary }
        if slide.kind == .none { return .orange }
        return activeTaps.isEmpty ? .blue : .purple
    }
}

extension EdgeSettings {
    func label(_ place: Place) -> String {
        switch place {
        case .corner(let corner): return corner.label
        case .edge(let edge, let index):
            let count = self[edge].areas.count
            return count == 1 ? edge.label : "\(edge.label), area \(index + 1) of \(count)"
        }
    }
}
