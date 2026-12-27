// What's on the edges and corners of the trackpad: the areas, how big they are and what they do.
// Everything is in millimeters from the top left of the trackpad, so an area feels the same on the
// built-in trackpad and on a Magic Trackpad. The settings page draws the same rectangles that the
// touches are compared with.

import Foundation

enum Edge: String, Codable, CaseIterable, Identifiable {
    case top, bottom, left, right

    var id: String { rawValue }
    var isHorizontal: Bool { self == .top || self == .bottom }
    var maxAreas: Int { isHorizontal ? 8 : 4 }
    var opposite: Edge {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .right
        case .right: return .left
        }
    }
    var label: String { rawValue.capitalized + " edge" }
}

enum Corner: String, Codable, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight

    var id: String { rawValue }
    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var label: String { (isTop ? "Top" : "Bottom") + (isLeft ? " left corner" : " right corner") }
}

/// Where an area is.
enum Place: Hashable {
    case corner(Corner)
    case edge(Edge, Int)
}

/// One area. A slide, a tap, a double tap and so on can each do something in it.
struct EdgeArea: Codable, Equatable, Identifiable {
    var id = UUID()
    var slide = SlideAction()
    var trigger = Trigger.tapOrPress
    var taps = [TapAction()]

    /// The taps that do something.
    var activeTaps: [TapAction] { taps.filter { $0.kind != .none && !$0.pattern.isEmpty } }
    var isOff: Bool { slide.kind == .none && activeTaps.isEmpty }
}

/// One edge: its areas in order from the left or the top, with the boundaries between them as
/// fractions of the edge between the corners.
struct EdgeStrip: Codable, Equatable {
    var depth = EdgeSettings.defaultDepth
    var areas = [EdgeArea()]
    var cuts: [Double] = []

    /// Where area `index` starts and ends, as fractions.
    func range(_ index: Int) -> ClosedRange<Double> {
        let start = index == 0 ? 0 : cuts[index - 1]
        let end = index == cuts.count ? 1 : cuts[index]
        return start...max(start, end)
    }

    func index(at fraction: Double) -> Int { cuts.firstIndex { fraction < $0 } ?? cuts.count }

    var isValid: Bool {
        !areas.isEmpty && cuts.count == areas.count - 1 && cuts.allSatisfy { $0 > 0 && $0 < 1 } && cuts == cuts.sorted()
    }

    /// Takes an area away; the one before it (or else after it) gets its room.
    mutating func remove(_ index: Int) {
        guard areas.indices.contains(index) else { return }
        guard areas.count > 1 else {
            areas = [EdgeArea()]
            return
        }
        areas.remove(at: index)
        cuts.remove(at: max(0, index - 1))
    }

    /// Where a new area goes when it's dropped at `fraction`: at the nearest end of the area that's
    /// there now, a quarter of the edge long or half of that area. Nil if there's no room.
    func insertion(at fraction: Double, max: Int, minLength: Double) -> (index: Int, range: ClosedRange<Double>)? {
        guard areas.count < max else { return nil }
        let index = index(at: fraction)
        let old = range(index)
        let length = min(0.25, (old.upperBound - old.lowerBound) / 2)
        guard length >= minLength - 1e-6 else { return nil }
        let atStart = fraction < (old.lowerBound + old.upperBound) / 2
        return atStart ? (index, old.lowerBound...(old.lowerBound + length))
                       : (index + 1, (old.upperBound - length)...old.upperBound)
    }

    /// Splits an area in two; the new one is the second half.
    mutating func divide(_ index: Int) {
        let old = range(index)
        cuts.insert((old.lowerBound + old.upperBound) / 2, at: index)
        areas.insert(EdgeArea(), at: index + 1)
    }

    /// A new area at the very start or end of the edge.
    mutating func grow(atStart: Bool, to cut: Double) {
        cuts.insert(cut, at: atStart ? 0 : cuts.count)
        areas.insert(EdgeArea(), at: atStart ? 0 : areas.count)
    }

    mutating func insert(_ area: EdgeArea, _ spot: (index: Int, range: ClosedRange<Double>)) {
        // The boundary with the area it took its room from.
        let before = spot.index == 0 ? 0 : (cuts.indices.contains(spot.index - 1) ? cuts[spot.index - 1] : 1)
        let atStart = abs(before - spot.range.lowerBound) < 1e-9
        cuts.insert(atStart ? spot.range.upperBound : spot.range.lowerBound, at: atStart ? spot.index : spot.index - 1)
        areas.insert(area, at: spot.index)
    }
}

/// The clicks you feel in the trackpad.
struct HapticSettings: Codable, Equatable {
    enum Strength: String, Codable, CaseIterable, Identifiable {
        case light, medium, strong

        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var stronger: Strength { self == .light ? .medium : .strong }
    }

    var isOn = true
    var strength = Strength.medium
    var onTaps = true
    var onSlides = true
    /// Millimeters between the clicks while scrolling.
    var spacing = 5.0

}

struct EdgeSettings: Codable, Equatable {
    static let defaultDepth = 8.0
    static let depths = 3.0...20.0
    static let cornerSizes = 6.0...22.0
    /// In the editor, in millimeters.
    static let grid = 5.0
    /// No area gets shorter than this.
    static let minLength = 6.0

    var edges: [Edge: EdgeStrip]
    var corners: [Corner: EdgeArea]
    var cornerSize = 12.0
    var sameDepth = true
    var showsOnScreen = true
    /// Also while the app in front is in full screen.
    var showsInFullScreen = true
    var haptics = HapticSettings()
    var shapes = ShapeSettings()
    /// Volume and brightness show macOS's own popup.
    var usesNativePopups = false
    /// No popup for the play bar and for skipping while the app that plays is in front.
    var hidesForPlayer = false
    var logins = LoginOptions()
    /// Of what's selected, and whether the bars in the popups have it too.
    var color = SelectionColor.shared
    var colorsBars = false
    /// Only a finger that lands on the border of the trackpad counts, however deep the areas are.
    var onlyAtBorder = false
    /// How far from the border the trackpad can still place a finger that's partly over it, in
    /// millimeters. Most of those are at 0; one that's just inside is rarely closer than this.
    static let border = 1.0
    /// Any slide stops when the finger leaves its strip.
    var stopsOutside = false
    /// In the editor: whether areas snap into place, and whether your finger is shown.
    var snapsToGrid = true
    var showsFinger = false

    /// Settings from an older version keep working.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        edges = try saved.decode([Edge: EdgeStrip].self, forKey: .edges)
        corners = try saved.decode([Corner: EdgeArea].self, forKey: .corners)
        cornerSize = try saved.decode(Double.self, forKey: .cornerSize)
        sameDepth = try saved.decode(Bool.self, forKey: .sameDepth)
        showsOnScreen = try saved.decode(Bool.self, forKey: .showsOnScreen)
        showsInFullScreen = try saved.decodeIfPresent(Bool.self, forKey: .showsInFullScreen) ?? true
        haptics = try saved.decode(HapticSettings.self, forKey: .haptics)
        shapes = try saved.decodeIfPresent(ShapeSettings.self, forKey: .shapes) ?? ShapeSettings()
        usesNativePopups = try saved.decodeIfPresent(Bool.self, forKey: .usesNativePopups) ?? false
        hidesForPlayer = try saved.decodeIfPresent(Bool.self, forKey: .hidesForPlayer) ?? false
        logins = try saved.decodeIfPresent(LoginOptions.self, forKey: .logins) ?? LoginOptions()
        color = try saved.decodeIfPresent(SelectionColor.self, forKey: .color) ?? .shared
        colorsBars = try saved.decodeIfPresent(Bool.self, forKey: .colorsBars) ?? false
        onlyAtBorder = try saved.decodeIfPresent(Bool.self, forKey: .onlyAtBorder) ?? false
        stopsOutside = try saved.decodeIfPresent(Bool.self, forKey: .stopsOutside) ?? false
        snapsToGrid = try saved.decodeIfPresent(Bool.self, forKey: .snapsToGrid) ?? true
        showsFinger = try saved.decodeIfPresent(Bool.self, forKey: .showsFinger) ?? false

        // The steps used to be the same for every slider.
        let old = try saved.decode(SharedSteps.self, forKey: .haptics)
        for edge in Edge.allCases {
            for index in self[edge].areas.indices {
                if let steps = old.steps { self[edge].areas[index].slide.steps = steps }
                if let snaps = old.snapsToSteps { self[edge].areas[index].slide.snapsToSteps = snaps }
            }
        }
    }

    private struct SharedSteps: Decodable {
        var steps: Int?
        var snapsToSteps: Bool?
    }

    init() {
        func strip(_ kind: SlideKind) -> EdgeStrip { EdgeStrip(areas: [EdgeArea(slide: SlideAction(kind: kind))]) }
        edges = [.top: strip(.keyboardLight), .left: strip(.volume), .right: strip(.brightness), .bottom: strip(.tabs)]
        corners = Dictionary(uniqueKeysWithValues: Corner.allCases.map { ($0, Self.emptyCorner) })
    }

    /// Corners start with "press only", because the pointer often starts from there.
    private static var emptyCorner: EdgeArea { EdgeArea(trigger: .press) }

    subscript(edge: Edge) -> EdgeStrip {
        get { edges[edge] ?? EdgeStrip() }
        set { edges[edge] = newValue }
    }

    subscript(place: Place) -> EdgeArea {
        get {
            switch place {
            case .corner(let corner): return corners[corner] ?? Self.emptyCorner
            case .edge(let edge, let index):
                let areas = self[edge].areas
                return areas.indices.contains(index) ? areas[index] : EdgeArea()
            }
        }
        set {
            switch place {
            case .corner(let corner): corners[corner] = newValue
            case .edge(let edge, let index): if self[edge].areas.indices.contains(index) { self[edge].areas[index] = newValue }
            }
        }
    }

    func canDivide(_ edge: Edge, _ index: Int, _ pad: CGSize) -> Bool {
        let strip = self[edge]
        guard strip.areas.count < edge.maxAreas, strip.areas.indices.contains(index) else { return false }
        let range = strip.range(index)
        return (range.upperBound - range.lowerBound) * span(edge, pad).length >= 2 * Self.minLength - 1e-6
    }

    /// Whether a slide in any area does this.
    func uses(_ kind: SlideKind) -> Bool { edges.values.contains { $0.areas.contains { $0.slide.kind == kind } } }

    mutating func setDepth(_ depth: Double, for edge: Edge) {
        for each in Edge.allCases where sameDepth || each == edge { self[each].depth = depth }
    }

    /// Buttons for the previous and next song (or for skipping back and ahead) at both ends of an
    /// edge, and between them the play bar: slide to go through it, tap to play or pause.
    mutating func useMediaControls(on edge: Edge, skipping: Bool, _ pad: CGSize) {
        let end = min(25 / span(edge, pad).length, 0.3)
        let first = EdgeArea(taps: [TapAction(kind: skipping ? .skipBack : .previousTrack)])
        let last = EdgeArea(taps: [TapAction(kind: skipping ? .skipAhead : .nextTrack)])
        // On the sides the start is at the top, and up is ahead.
        self[edge].areas = [edge.isHorizontal ? first : last,
                            EdgeArea(slide: SlideAction(kind: .playBar), taps: [TapAction(kind: .playPause)]),
                            edge.isHorizontal ? last : first]
        self[edge].cuts = [end, 1 - end]
    }

    // MARK: Saving

    static let suite = "com.tcord360.macmods.trackpad"
    private static let store = UserDefaults(suiteName: suite) ?? .standard

    static func load() -> EdgeSettings {
        guard let data = store.data(forKey: "layout"),
              let saved = try? JSONDecoder().decode(EdgeSettings.self, from: data),
              saved.edges.values.allSatisfy(\.isValid) else { return EdgeSettings() }
        return saved
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { Self.store.set(data, forKey: "layout") }
    }

    // MARK: Geometry

    /// The part of an edge between its two corners: where it starts and how long it is.
    func span(_ edge: Edge, _ pad: CGSize) -> (start: Double, length: Double) {
        (cornerSize, max(1, (edge.isHorizontal ? pad.width : pad.height) - 2 * cornerSize))
    }

    func rect(_ place: Place, _ pad: CGSize) -> CGRect {
        switch place {
        case .corner(let corner):
            return CGRect(x: corner.isLeft ? 0 : pad.width - cornerSize, y: corner.isTop ? 0 : pad.height - cornerSize,
                          width: cornerSize, height: cornerSize)
        case .edge(let edge, let index):
            return rect(edge, self[edge].range(index), pad)
        }
    }

    func rect(_ edge: Edge, _ range: ClosedRange<Double>, _ pad: CGSize) -> CGRect {
        let (start, length) = span(edge, pad)
        let depth = self[edge].depth
        let from = start + range.lowerBound * length
        let long = (range.upperBound - range.lowerBound) * length
        switch edge {
        case .top: return CGRect(x: from, y: 0, width: long, height: depth)
        case .bottom: return CGRect(x: from, y: pad.height - depth, width: long, height: depth)
        case .left: return CGRect(x: 0, y: from, width: depth, height: long)
        case .right: return CGRect(x: pad.width - depth, y: from, width: depth, height: long)
        }
    }

    /// How far a point is from an edge, and how far along the edge it is, as a fraction.
    func position(_ point: CGPoint, on edge: Edge, _ pad: CGSize) -> (distance: Double, fraction: Double) {
        let (start, length) = span(edge, pad)
        let along = ((edge.isHorizontal ? point.x : point.y) - start) / length
        switch edge {
        case .top: return (point.y, along)
        case .bottom: return (pad.height - point.y, along)
        case .left: return (point.x, along)
        case .right: return (pad.width - point.x, along)
        }
    }

    /// The area a finger lands in, if that area does something. A corner without an action belongs
    /// to the edges next to it.
    func place(at point: CGPoint, _ pad: CGSize) -> Place? {
        if onlyAtBorder, min(point.x, point.y, pad.width - point.x, pad.height - point.y) > Self.border { return nil }
        if let corner = Corner.allCases.first(where: { rect(.corner($0), pad).contains(point) }),
           !self[.corner(corner)].isOff { return .corner(corner) }
        let near = Edge.allCases
            .map { (edge: $0, at: position(point, on: $0, pad)) }
            .filter { $0.at.distance <= (onlyAtBorder ? Self.border : self[$0.edge].depth) }
            .map { (place: Place.edge($0.edge, self[$0.edge].index(at: $0.at.fraction)), distance: $0.at.distance) }
            .filter { !self[$0.place].isOff }
        return near.min { $0.distance < $1.distance }?.place
    }

    /// How long an area can be without making its neighbor too short, in millimeters.
    func lengths(_ index: Int, of edge: Edge, _ pad: CGSize) -> ClosedRange<Double> {
        let strip = self[edge], length = span(edge, pad).length
        guard strip.areas.count > 1 else { return length...length }
        let own = strip.range(index), next = strip.range(index < strip.cuts.count ? index + 1 : index - 1)
        let both = (own.upperBound - own.lowerBound + next.upperBound - next.lowerBound) * length
        return Self.minLength...max(Self.minLength, both - Self.minLength)
    }

    /// Makes an area this long, at the cost of the one after it, or before it for the last one.
    mutating func setLength(_ millimeters: Double, of index: Int, on edge: Edge, _ pad: CGSize) {
        let strip = self[edge]
        guard strip.areas.count > 1 else { return }
        let allowed = lengths(index, of: edge, pad)
        let share = min(allowed.upperBound, max(allowed.lowerBound, millimeters)) / span(edge, pad).length
        let own = strip.range(index)
        if index < strip.cuts.count { self[edge].cuts[index] = own.lowerBound + share } else { self[edge].cuts[index - 1] = own.upperBound - share }
    }

    /// Where a boundary ends up when it's dragged to `fraction`: at least the shortest length from
    /// its neighbors and, unless `freely`, on the grid or on a round spot that's close by.
    func cut(_ index: Int, of edge: Edge, draggedTo fraction: Double, _ pad: CGSize, freely: Bool) -> (at: Double, snapped: Bool) {
        let strip = self[edge]
        let length = span(edge, pad).length
        let low = (index == 0 ? 0 : strip.cuts[index - 1]) + Self.minLength / length
        let high = (index == strip.cuts.count - 1 ? 1 : strip.cuts[index + 1]) - Self.minLength / length
        guard low < high else { return (strip.cuts[index], false) }
        let free = min(high, max(low, fraction))
        guard !freely else { return (free, false) }

        // Halfway between its neighbors, level with a boundary on the other side, or an even part of the edge.
        let before = index == 0 ? 0 : strip.cuts[index - 1]
        let after = index == strip.cuts.count - 1 ? 1 : strip.cuts[index + 1]
        var spots = [(before + after) / 2] + self[edge.opposite].cuts
        for parts in 2...edge.maxAreas { spots += (1..<parts).map { Double($0) / Double(parts) } }
        let nearest = spots.filter { $0 >= low && $0 <= high }.min { abs($0 - free) < abs($1 - free) }
        // Eighths, sevenths and so on lie close together, so they only count from nearby.
        if let nearest, abs(nearest - free) * length < 1.2 { return (nearest, true) }
        let onGrid = (free * length / Self.grid).rounded() * Self.grid / length
        return onGrid >= low && onGrid <= high ? (onGrid, true) : (free, false)
    }
}
