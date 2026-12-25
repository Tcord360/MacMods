// The picture of the trackpad in Settings, at its real proportions. Click an area to choose what it
// does. Everything in it can be dragged:
//  - the lines between areas, to resize them;
//  - the two ends of an edge, to pull out a new area;
//  - the inner side of an edge or corner, to make it deeper;
//  - the pieces below it, onto an edge.

import AppKit
import SwiftUI

struct PadEditor: View {
    @ObservedObject var edges: TrackpadEdges
    @Binding var selection: Place
    @Environment(\.colorScheme) private var scheme
    @Environment(\.selectionColor) private var selectionColor

    /// The pieces that can be dragged onto an edge.
    enum Piece: CaseIterable, Identifiable {
        case slider, options, button

        var id: Self { self }
        var label: String {
            switch self {
            case .slider: return "Slider"
            case .options: return "Option slider"
            case .button: return "Button"
            }
        }
        var symbol: String {
            switch self {
            case .slider: return "slider.horizontal.3"
            case .options: return SlideKind.menu.symbol
            case .button: return "hand.tap.fill"
            }
        }
        var help: String {
            switch self {
            case .slider: return "Slide in it for volume, brightness and more"
            case .options: return "Slide or hold, and choose from a popup with your own options"
            case .button: return "Tap or press it to open apps, run shortcuts and more"
            }
        }
        var area: EdgeArea {
            switch self {
            case .slider: return EdgeArea(slide: SlideAction(kind: .volume))
            case .options: return EdgeArea(slide: SlideAction(kind: .menu, options: SlideAction.firstOptions))
            case .button: return EdgeArea(taps: [TapAction(kind: .playPause)])
            }
        }
    }

    private struct Spot {
        var edge: Edge
        var index: Int
        var range: ClosedRange<Double>
        /// It takes the place of an area that does nothing yet.
        var fills: Bool
    }

    @State private var held: (piece: Piece, at: CGPoint)?
    /// The end of an edge that a new area is being pulled from, once it's there.
    @State private var growing: (edge: Edge, atStart: Bool)?
    /// The boundary that's being dragged, while it's on a round spot.
    @State private var snapped: CGRect?
    /// The edge that shows its grid.
    @State private var gridEdge: Edge?

    static let width = 400.0
    private var pad: CGSize { edges.padSize }
    private var scale: Double { Self.width / pad.width }
    private var height: Double { pad.height * scale }
    private var movesFreely: Bool { !edges.settings.snapsToGrid || NSEvent.modifierFlags.contains(.command) }

    var body: some View {
        VStack(spacing: 10) {
            trackpad
            HStack(spacing: 8) {
                ForEach(Piece.allCases) { piece in
                    chip(piece)
                        .opacity(held?.piece == piece ? 0.4 : 1)
                        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("editor"))
                            .onChanged { held = (piece, $0.location) }
                            .onEnded { drop(piece, at: $0.location) })
                        .help(piece.help + ". Drag it onto an edge.")
                }
            }
            HStack(spacing: 18) {
                Toggle("Snap to grid", isOn: $edges.settings.snapsToGrid)
                Toggle("Show my finger", isOn: $edges.settings.showsFinger)
            }
            .toggleStyle(.checkbox)
        }
        .overlay(alignment: .topLeading) {
            if let held { chip(held.piece).position(held.at).allowsHitTesting(false) }
        }
        .coordinateSpace(name: "editor")
        .frame(width: Self.width)
    }

    private var trackpad: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.quaternary.opacity(0.5))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator))
            Text("Drag a piece onto an edge.\nDrag lines, ends and inner sides to resize.\nPull an end inwards for a new area.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: Self.width, height: height)
            ForEach(Corner.allCases) { zone(.corner($0)) }
            ForEach(Edge.allCases) { edge in
                ForEach(Array(edges.settings[edge].areas.enumerated()), id: \.element.id) { index, _ in zone(.edge(edge, index)) }
            }
            ForEach(edges.settings.places.filter { edges.settings.isThin($0) }, id: \.self) { floatingIcons($0) }
            if let gridEdge, edges.settings.snapsToGrid { grid(gridEdge) }
            ForEach(Edge.allCases) { side($0) }
            ForEach(Corner.allCases) { inner($0) }
            ForEach(Edge.allCases) { edge in
                end(edge, atStart: true)
                end(edge, atStart: false)
                ForEach(edges.settings[edge].cuts.indices, id: \.self) { handle(edge, $0) }
            }
            if let snapped { place(RoundedRectangle(cornerRadius: 1).fill(.yellow), snapped).allowsHitTesting(false) }
            if let spot = held.flatMap({ spot(at: $0.at) }) {
                place(RoundedRectangle(cornerRadius: 5).fill(selectionColor.opacity(0.6)), scaled(edges.settings.rect(spot.edge, spot.range, pad)))
                    .allowsHitTesting(false)
            }
            if edges.settings.showsFinger {
                TouchDots(touches: edges.touches, settings: edges.settings, pad: pad, scale: scale).allowsHitTesting(false)
            }
        }
        .frame(width: Self.width, height: height)
    }

    private func chip(_ piece: Piece) -> some View {
        Label(piece.label, systemImage: piece.symbol)
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(piece.area.color.opacity(0.25), in: Capsule())
            .contentShape(Capsule())
            .fixedSize()
    }

    private func scaled(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    }

    private func onPad(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / scale, y: point.y / scale) }

    private func place(_ view: some View, _ rect: CGRect) -> some View {
        view.frame(width: max(1, rect.width), height: max(1, rect.height)).position(x: rect.midX, y: rect.midY)
    }

    private func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }

    // MARK: Areas

    private func zone(_ at: Place) -> some View {
        let area = edges.settings[at]
        let color = colors[at] ?? .secondary
        let rect = scaled(edges.settings.rect(at, pad)).insetBy(dx: 1, dy: 1)
        let isSelected = selection == at
        let shape = outline(at)
        return place(
            shape.fill(color.opacity(area.isOff ? 0.12 : isSelected ? 0.55 : 0.35))
                .overlay { if !edges.settings.isThin(at) { AreaIcons(area: area, size: rect.size) } }
                .overlay { shape.strokeBorder(isSelected ? Color.primary : color.opacity(0.6), lineWidth: isSelected ? 2 : 1) }
                .contentShape(Rectangle())
                .onTapGesture { selection = at }
                .contextMenu { menu(at) }
                .accessibilityElement()
                .accessibilityLabel(edges.settings.label(at))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selection = at }
                .help(edges.settings.label(at)),
            rect)
    }

    /// The icons of a thin area, next to it on the inside and in its color.
    private func floatingIcons(_ at: Place) -> some View {
        let spot = edges.settings.iconSpot(at, pad, scale: scale)
        return place(AreaIcons(area: edges.settings[at], size: spot.size, color: colors[at] ?? .secondary)
            // On a light window, the colors by themselves are too faint for something this small.
            .brightness(scheme == .light ? -0.3 : 0), spot).allowsHitTesting(false)
    }

    private var colors: [Place: Color] { edges.settings.colors }

    @ViewBuilder private func menu(_ at: Place) -> some View {
        if case .edge(let edge, let index) = at {
            Button("Divide in Two") {
                edges.settings[edge].divide(index)
                selection = .edge(edge, index + 1)
            }
            .disabled(!edges.settings.canDivide(edge, index, pad))
            Button("Remove Area") {
                selection = .edge(edge, max(0, index - 1))
                edges.settings[edge].remove(index)
            }
        }
        Button("Clear") { edges.settings[at] = at.isCorner ? EdgeArea(trigger: .press) : EdgeArea() }
    }

    /// An area in a corner follows the round corner of the trackpad.
    private func outline(_ at: Place) -> UnevenRoundedRectangle {
        func radius(_ corner: Corner) -> Double { at == .corner(corner) ? 13 : 5 }
        return UnevenRoundedRectangle(topLeadingRadius: radius(.topLeft), bottomLeadingRadius: radius(.bottomLeft),
                                      bottomTrailingRadius: radius(.bottomRight), topTrailingRadius: radius(.topRight), style: .continuous)
    }

    // MARK: Resizing

    private func line(_ edge: Edge, _ fraction: Double) -> CGRect {
        let rect = scaled(edges.settings.rect(edge, fraction...fraction, pad))
        return edge.isHorizontal ? rect.insetBy(dx: -1.5, dy: 0) : rect.insetBy(dx: 0, dy: -1.5)
    }

    private func grid(_ edge: Edge) -> some View {
        let length = edges.settings.span(edge, pad).length
        let lines = Array(stride(from: EdgeSettings.grid, to: length, by: EdgeSettings.grid))
        return ForEach(lines, id: \.self) { at in
            let rect = line(edge, at / length)
            place(Rectangle().fill(.primary.opacity(0.25)), edge.isHorizontal ? rect.insetBy(dx: 1, dy: 0) : rect.insetBy(dx: 0, dy: 1))
        }
        .allowsHitTesting(false)
    }

    /// Something to drag: `mark` is what you see, `area` is where you can grab it.
    private func grip(_ mark: some View, _ area: CGRect, _ cursor: NSCursor, _ help: String,
                      changed: @escaping (CGPoint) -> Void, ended: @escaping () -> Void = {}) -> some View {
        place(
            Color.clear.contentShape(Rectangle())
                .overlay { mark }
                .onHover { $0 ? cursor.push() : NSCursor.pop() }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("editor"))
                    .onChanged { changed(onPad($0.location)) }
                    .onEnded { _ in
                        snapped = nil
                        gridEdge = nil
                        ended()
                    })
                .help(help),
            area)
    }

    /// The lines between areas are white; the quieter handles go with light and dark mode.
    private func bar(_ width: Double, _ height: Double, isQuiet: Bool = false) -> some View {
        Capsule().fill(isQuiet ? AnyShapeStyle(.primary.opacity(0.55)) : AnyShapeStyle(.white))
            .shadow(color: .black.opacity(isQuiet ? 0 : 0.5), radius: 1.5)
            .frame(width: width, height: height)
    }

    private func handle(_ edge: Edge, _ index: Int) -> some View {
        let rect = line(edge, edges.settings[edge].cuts[index])
        let isHorizontal = edge.isHorizontal
        return grip(bar(isHorizontal ? 5 : rect.width * 0.7, isHorizontal ? rect.height * 0.7 : 5),
                    isHorizontal ? rect.insetBy(dx: -5, dy: 0) : rect.insetBy(dx: 0, dy: -5),
                    isHorizontal ? .resizeLeftRight : .resizeUpDown,
                    "Drag to resize. Hold ⌘ to place it exactly.") { move(edge, index, to: $0) }
    }

    private func move(_ edge: Edge, _ index: Int, to point: CGPoint) {
        guard edges.settings[edge].cuts.indices.contains(index) else { return }
        gridEdge = edge
        let fraction = edges.settings.position(point, on: edge, pad).fraction
        let result = edges.settings.cut(index, of: edge, draggedTo: fraction, pad, freely: movesFreely)
        if result.at != edges.settings[edge].cuts[index] {
            edges.settings[edge].cuts[index] = result.at
            if result.snapped { tick() }
        }
        snapped = result.snapped ? line(edge, result.at) : nil
    }

    /// The first or last end of an edge. Pulling it inwards makes a new area there.
    private func end(_ edge: Edge, atStart: Bool) -> some View {
        let rect = line(edge, atStart ? 0 : 1)
        let isHorizontal = edge.isHorizontal
        let inwards = atStart ? 5.0 : -5.0
        let canGrow = edges.settings.canDivide(edge, atStart ? 0 : edges.settings[edge].areas.count - 1, pad)
        return grip(bar(isHorizontal ? 4 : rect.width * 0.4, isHorizontal ? rect.height * 0.4 : 4, isQuiet: true).opacity(canGrow ? 1 : 0),
                    isHorizontal ? rect.insetBy(dx: -3, dy: 0).offsetBy(dx: inwards, dy: 0) : rect.insetBy(dx: 0, dy: -3).offsetBy(dx: 0, dy: inwards),
                    isHorizontal ? .resizeLeftRight : .resizeUpDown,
                    "Pull inwards for a new area") { grow(edge, atStart, to: $0) } ended: { growing = nil }
    }

    private func grow(_ edge: Edge, _ atStart: Bool, to point: CGPoint) {
        let shortest = EdgeSettings.minLength / edges.settings.span(edge, pad).length
        let fraction = edges.settings.position(point, on: edge, pad).fraction
        let length = atStart ? fraction : 1 - fraction
        if growing == nil {
            let index = atStart ? 0 : edges.settings[edge].areas.count - 1
            guard length >= shortest, edges.settings.canDivide(edge, index, pad) else { return }
            edges.settings[edge].grow(atStart: atStart, to: atStart ? shortest : 1 - shortest)
            growing = (edge, atStart)
            tick()
        } else if length < shortest / 2 {
            // Pushed back out again.
            edges.settings[edge].remove(atStart ? 0 : edges.settings[edge].areas.count - 1)
            growing = nil
            snapped = nil
            selection = .edge(edge, atStart ? 0 : edges.settings[edge].areas.count - 1)
            return
        }
        selection = .edge(edge, atStart ? 0 : edges.settings[edge].areas.count - 1)
        move(edge, atStart ? 0 : edges.settings[edge].cuts.count - 1, to: point)
    }

    /// The inner side of an edge.
    private func side(_ edge: Edge) -> some View {
        let rect = scaled(edges.settings.rect(edge, 0...1, pad))
        let area: CGRect = switch edge {
        case .top: CGRect(x: rect.minX, y: rect.maxY - 3, width: rect.width, height: 9)
        case .bottom: CGRect(x: rect.minX, y: rect.minY - 6, width: rect.width, height: 9)
        case .left: CGRect(x: rect.maxX - 3, y: rect.minY, width: 9, height: rect.height)
        case .right: CGRect(x: rect.minX - 6, y: rect.minY, width: 9, height: rect.height)
        }
        return grip(bar(edge.isHorizontal ? 34 : 3, edge.isHorizontal ? 3 : 34, isQuiet: true), area, edge.isHorizontal ? .resizeUpDown : .resizeLeftRight,
                    "Drag to change how far in it goes") { point in
            let depth = rounded(edges.settings.position(point, on: edge, pad).distance, EdgeSettings.depths)
            if depth != edges.settings[edge].depth { edges.settings.setDepth(depth, for: edge) }
        }
    }

    /// The inner point of a corner.
    private func inner(_ corner: Corner) -> some View {
        let rect = scaled(edges.settings.rect(.corner(corner), pad))
        let at = CGPoint(x: corner.isLeft ? rect.maxX : rect.minX, y: corner.isTop ? rect.maxY : rect.minY)
        return grip(bar(7, 7, isQuiet: true), CGRect(x: at.x - 7, y: at.y - 7, width: 14, height: 14), .crosshair, "Drag to change the size of the corners") { point in
            let across = corner.isLeft ? point.x : pad.width - point.x, down = corner.isTop ? point.y : pad.height - point.y
            let size = rounded(max(across, down), EdgeSettings.cornerSizes)
            if size != edges.settings.cornerSize { edges.settings.cornerSize = size }
        }
    }

    private func rounded(_ millimeters: Double, _ range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, movesFreely ? millimeters : millimeters.rounded()))
    }

    // MARK: Pieces

    private func spot(at point: CGPoint) -> Spot? {
        let at = onPad(point)
        let near = Edge.allCases
            .map { ($0, edges.settings.position(at, on: $0, pad)) }
            .filter { abs($0.1.distance) < max(15, edges.settings[$0.0].depth) && (0...1).contains($0.1.fraction) }
            .min { abs($0.1.distance) < abs($1.1.distance) }
        guard let (edge, position) = near else { return nil }
        let strip = edges.settings[edge], under = strip.index(at: position.fraction)
        if strip.areas[under].isOff { return Spot(edge: edge, index: under, range: strip.range(under), fills: true) }
        guard let spot = strip.insertion(at: position.fraction, max: edge.maxAreas,
                                         minLength: EdgeSettings.minLength / edges.settings.span(edge, pad).length) else { return nil }
        return Spot(edge: edge, index: spot.index, range: spot.range, fills: false)
    }

    private func drop(_ piece: Piece, at point: CGPoint) {
        defer { held = nil }
        guard let spot = spot(at: point) else { return }
        if spot.fills {
            edges.settings[spot.edge].areas[spot.index] = piece.area
        } else {
            edges.settings[spot.edge].insert(piece.area, (spot.index, spot.range))
        }
        selection = .edge(spot.edge, spot.index)
    }
}

/// What an area does, as small icons that fit in it.
struct AreaIcons: View {
    let area: EdgeArea
    let size: CGSize
    var color = Color.primary

    private static let spacing = 5.0

    private static func fit(_ area: EdgeArea, _ size: CGSize) -> (symbols: [String], icon: Double, isWide: Bool) {
        var symbols: [String] = area.slide.kind == .none ? [] : [area.slide.kind.symbol]
        symbols += area.activeTaps.map(\.kind.symbol)
        let long: Double = max(size.width, size.height), short: Double = min(size.width, size.height)
        let icon: Double = min(15, max(7, short * 0.5))
        let isWide = size.width >= size.height
        // Symbols can be a good deal wider than they're high.
        let each: Double = icon * (isWide ? 1.7 : 1.2) + spacing
        let room = max(1, Int((long - 4) / each))
        return (Array(symbols.prefix(room)), icon, isWide)
    }

    /// The part of `spot` that the icons take up in its middle, at most.
    static func box(_ area: EdgeArea, in spot: CGRect) -> CGRect {
        let (symbols, icon, isWide) = fit(area, spot.size)
        guard !symbols.isEmpty else { return .null }
        let count = Double(symbols.count), gaps = (count - 1) * spacing
        let width: Double = isWide ? count * icon * 1.7 + gaps : icon * 1.7
        let height: Double = isWide ? icon : count * icon + gaps
        return CGRect(x: spot.midX - width / 2, y: spot.midY - height / 2, width: width, height: height)
    }

    var body: some View {
        let (symbols, icon, isWide) = Self.fit(area, size)
        let layout = isWide ? AnyLayout(HStackLayout(spacing: Self.spacing)) : AnyLayout(VStackLayout(spacing: Self.spacing))
        layout {
            ForEach(Array(symbols.enumerated()), id: \.offset) { Image(systemName: $0.element) }
        }
        .font(.system(size: icon, weight: .medium))
        .foregroundStyle(color)
    }
}

/// The fingers on the trackpad right now, as circles in the color of the area they're in.
private struct TouchDots: View {
    @ObservedObject var touches: LiveTouches
    let settings: EdgeSettings
    let pad: CGSize
    let scale: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(touches.contacts, id: \.id) { contact in
                let color = settings.place(at: contact.at, pad).flatMap { settings.colors[$0] } ?? .primary
                Circle().fill(color.opacity(0.35))
                    .overlay(Circle().strokeBorder(color, lineWidth: 2.5))
                    .frame(width: 28, height: 28)
                    .position(x: contact.at.x * scale, y: contact.at.y * scale)
            }
        }
    }
}

extension Place {
    var isCorner: Bool { if case .corner = self { return true } else { return false } }
    /// Whether it's at the top or bottom.
    var isHorizontal: Bool { if case .edge(let edge, _) = self { return edge.isHorizontal } else { return false } }
}

extension EdgeArea {
    /// The color of what it does.
    var color: Color {
        if isOff { return .secondary }
        switch slide.kind {
        case .volume: return .blue
        case .brightness: return .yellow
        case .keyboardLight: return .orange
        case .playBar: return .pink
        case .menu: return .teal
        case .clipboard: return .green
        case .logins: return .indigo
        case .scroll: return .cyan
        case .scrollSideways: return .mint
        case .tabs: return .purple
        case .desktops: return .red
        case .zoom, .undo, .arrows, .keys, .script: return .brown
        case .none: break
        }
        let kind = activeTaps[0].kind
        return TapKind.media.contains(kind) ? .pink : TapKind.system.contains(kind) ? .cyan : .orange
    }
}

extension EdgeSettings {
    /// Thinner areas have their icons next to them, in millimeters.
    static let iconDepth = 6.5

    /// Every area, clockwise from the top left.
    var places: [Place] {
        func along(_ edge: Edge) -> [Place] { self[edge].areas.indices.map { Place.edge(edge, $0) } }
        var places: [Place] = [.corner(.topLeft)]
        places += along(.top)
        places.append(.corner(.topRight))
        places += along(.right)
        places.append(.corner(.bottomRight))
        places += along(.bottom).reversed()
        places.append(.corner(.bottomLeft))
        places += along(.left).reversed()
        return places
    }

    /// Whether icons in this area would be too small to read.
    func isThin(_ place: Place) -> Bool {
        switch place {
        case .corner: return cornerSize < Self.iconDepth
        case .edge(let edge, _): return self[edge].depth < Self.iconDepth
        }
    }

    /// Where the icons of a thin area go in a picture at `scale`: past the handle on its inner side,
    /// and always halfway along the area. Those of the sides go further in if the ones at the top or
    /// bottom are in the way. The ones of a corner go in the corner itself if there's no
    /// room between those of the edges next to it.
    func iconSpot(_ at: Place, _ pad: CGSize, scale: Double) -> CGRect {
        let gap = 7.0, size = 24.0
        let area = self.rect(at, pad).applying(CGAffineTransform(scaleX: scale, y: scale))
        switch at {
        case .edge(.top, _): return CGRect(x: area.minX, y: area.maxY + gap, width: area.width, height: size)
        case .edge(.bottom, _): return CGRect(x: area.minX, y: area.minY - gap - size, width: area.width, height: size)
        case .edge(let edge, _):
            var spot = CGRect(x: edge == .left ? area.maxX + gap : area.minX - gap - size, y: area.minY, width: size, height: area.height)
            let others = places.filter { isThin($0) && $0.isHorizontal }.map { AreaIcons.box(self[$0], in: iconSpot($0, pad, scale: scale)) }
            for _ in others {
                let box = AreaIcons.box(self[at], in: spot)
                guard let other = others.first(where: { $0.intersects(box) }) else { break }
                spot.origin.x += edge == .left ? other.maxX + 3 - box.minX : other.minX - 3 - box.maxX
            }
            return spot
        case .corner(let corner):
            // Past the edges too, if those go in further.
            let side: Edge = corner.isLeft ? .left : .right, end: Edge = corner.isTop ? .top : .bottom
            let across: Double = max(cornerSize, self[side].depth) * scale + gap
            let down: Double = max(cornerSize, self[end].depth) * scale + gap
            let x: Double = corner.isLeft ? across : pad.width * scale - across - size
            let y: Double = corner.isTop ? down : pad.height * scale - down - size
            let spot = CGRect(x: x, y: y, width: size, height: size)
            let box = AreaIcons.box(self[at], in: spot)
            for place in places where !place.isCorner && isThin(place) {
                if box.intersects(AreaIcons.box(self[place], in: iconSpot(place, pad, scale: scale))) { return area }
            }
            return spot
        }
    }

    /// Colors that are hard to tell apart when they're next to each other.
    private static let alike: [Set<Color>] = [[.pink, .red], [.teal, .cyan, .mint], [.blue, .indigo]]

    static func isAlike(_ a: Color, _ b: Color) -> Bool {
        if a == b { return true }
        return alike.contains { (colors: Set<Color>) -> Bool in colors.contains(a) && colors.contains(b) }
    }

    /// A color for every area: that of what it does, or another one while that's already taken or
    /// too much like the one next to it.
    var colors: [Place: Color] {
        let all: [Color] = [.blue, .orange, .green, .purple, .yellow, .pink, .teal, .red, .indigo, .mint, .cyan, .brown]
        let used = places.filter { !self[$0].isOff }
        var free = all, colors: [Place: Color] = [:]
        for place in places where self[place].isOff { colors[place] = self[place].color }
        func suits(_ color: Color, _ index: Int) -> Bool {
            let after = used[(index + 1) % used.count], before = used[(index + used.count - 1) % used.count]
            for neighbor in [before, after] {
                if let taken = colors[neighbor], Self.isAlike(taken, color) { return false }
            }
            return true
        }
        for (index, place) in used.enumerated() where free.contains(self[place].color) && suits(self[place].color, index) {
            colors[place] = self[place].color
            free.removeAll { $0 == self[place].color }
        }
        for (index, place) in used.enumerated() where colors[place] == nil {
            // With more areas than colors, they start over.
            if free.isEmpty { free = all }
            var choice: Color? = free.first { suits($0, index) }
            if choice == nil, used.count > all.count { choice = all.first { suits($0, index) } }
            let color: Color = choice ?? free[0]
            colors[place] = color
            free.removeAll { $0 == color }
        }
        return colors
    }

    func label(_ place: Place) -> String {
        switch place {
        case .corner(let corner): return corner.label
        case .edge(let edge, let index):
            let count = self[edge].areas.count
            return count == 1 ? edge.label : "\(edge.label), area \(index + 1) of \(count)"
        }
    }
}
