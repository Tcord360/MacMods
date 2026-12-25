// Shapes drawn on the trackpad with one finger while a key is held. The pointer stays where it is
// meanwhile. A finger that was already on the trackpad when the key went down is just pointing.

import CoreGraphics
import Foundation

enum DrawKey: String, Codable, CaseIterable, Identifiable {
    case option, control, command, shift, controlOption

    var id: String { rawValue }

    var label: String {
        switch self {
        case .option: return "⌥ Option"
        case .control: return "⌃ Control"
        case .command: return "⌘ Command"
        case .shift: return "⇧ Shift"
        case .controlOption: return "⌃⌥ Control and Option"
        }
    }

    var flags: CGEventFlags {
        switch self {
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .command: return .maskCommand
        case .shift: return .maskShift
        case .controlOption: return [.maskControl, .maskAlternate]
        }
    }

    /// Exactly these keys, so other shortcuts with more keys stay out of it.
    func isHeld(in now: CGEventFlags) -> Bool { now.intersection(Keys.modifiers) == flags }
}

enum ShapePreset: String, Codable, CaseIterable, Identifiable {
    case circle, check, zigzag, up, down, left, right, square, triangle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .circle: return "Circle"
        case .check: return "Check mark"
        case .zigzag: return "Zigzag"
        case .up: return "Arrow up"
        case .down: return "Arrow down"
        case .left: return "Arrow left"
        case .right: return "Arrow right"
        case .square: return "Square"
        case .triangle: return "Triangle"
        }
    }

    /// The vertical axis runs down.
    var points: [CGPoint] {
        func line(_ corners: (Double, Double)...) -> [CGPoint] { corners.map { CGPoint(x: $0.0, y: $0.1) } }
        switch self {
        case .circle: return (0...48).map { CGPoint(x: cos(Double($0) / 24 * .pi), y: sin(Double($0) / 24 * .pi)) }
        case .check: return line((0, 0.6), (0.35, 1), (1, 0))
        case .zigzag: return line((0, 0), (1, 0), (0, 1), (1, 1))
        case .up: return line((0, 0.8), (0.5, 0), (1, 0.8))
        case .down: return line((0, 0), (0.5, 0.8), (1, 0))
        case .left: return line((0.8, 0), (0, 0.5), (0.8, 1))
        case .right: return line((0, 0), (0.8, 0.5), (0, 1))
        case .square: return line((0, 0), (1, 0), (1, 1), (0, 1), (0, 0))
        case .triangle: return line((0.5, 0), (1, 0.87), (0, 0.87), (0.5, 0))
        }
    }
}

/// A shape and what it does.
struct DrawnShape: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var preset: ShapePreset?
    /// For a shape of your own.
    var drawn: [CGPoint] = []
    var action = TapAction()

    var points: [CGPoint] { preset?.points ?? drawn }
}

struct ShapeSettings: Codable, Equatable {
    static let maxShapes = 12

    var key = DrawKey.option
    var shapes: [DrawnShape] = []
}

/// Compares drawings: both are brought to the same number of points, the same size and the same
/// middle, and then it's how far apart the points are.
enum ShapeMatcher {
    private static let count = 48
    /// The average distance between the points, as part of the size of the shape.
    static let tolerance = 0.11
    /// In millimeters.
    static let smallest = 12.0

    static func size(_ points: [CGPoint]) -> Double {
        guard let first = points.first else { return 0 }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        return max(box.width, box.height)
    }

    /// The shape that was drawn. A preset that isn't in use counts too: a square shouldn't pass for a circle.
    static func match(_ points: [CGPoint], _ shapes: [DrawnShape]) -> DrawnShape? {
        let used = Set(shapes.compactMap(\.preset))
        let others = ShapePreset.allCases.filter { !used.contains($0) }.map { DrawnShape(name: $0.label, preset: $0) }
        let drawing = normalized(points)
        guard let best = (shapes + others).map({ ($0, distance(drawing, $0.points)) }).min(by: { $0.1 < $1.1 }),
              best.1 <= tolerance else { return nil }
        return shapes.first { $0.id == best.0.id }
    }

    static func distance(_ drawing: [CGPoint], _ shape: [CGPoint]) -> Double {
        let shape = normalized(shape)
        guard drawing.count == count, shape.count == count else { return .infinity }
        // A closed shape can be started anywhere.
        let isClosed = hypot(shape[0].x - shape[count - 1].x, shape[0].y - shape[count - 1].y) < 0.25
        let starts = isClosed ? Array(stride(from: 0, to: count, by: 2)) : [0]
        var best = Double.infinity
        for candidate in [shape, shape.reversed()] {
            for degrees in stride(from: -15.0, through: 15, by: 7.5) {
                // Scaled again, because a tilted square is wider than a straight one.
                let turned = normalized(turn(candidate, degrees * .pi / 180))
                for start in starts {
                    let sum = (0..<count).reduce(0.0) { sum, index in
                        let other = turned[(index + start) % count]
                        return sum + hypot(drawing[index].x - other.x, drawing[index].y - other.y)
                    }
                    best = min(best, sum / Double(count))
                }
            }
        }
        return best
    }

    private static func turn(_ points: [CGPoint], _ angle: Double) -> [CGPoint] {
        points.map { CGPoint(x: $0.x * cos(angle) - $0.y * sin(angle), y: $0.x * sin(angle) + $0.y * cos(angle)) }
    }

    static func normalized(_ points: [CGPoint]) -> [CGPoint] {
        let even = resampled(points), size = size(points)
        guard size > 0, even.count == count else { return [] }
        let middle = CGPoint(x: even.map(\.x).reduce(0, +) / Double(count), y: even.map(\.y).reduce(0, +) / Double(count))
        return even.map { CGPoint(x: ($0.x - middle.x) / size, y: ($0.y - middle.y) / size) }
    }

    /// Points at even distances along the line.
    private static func resampled(_ points: [CGPoint]) -> [CGPoint] {
        let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = lengths.reduce(0, +)
        guard total > 0 else { return [] }
        var result: [CGPoint] = []
        var segment = 0, before = 0.0
        for index in 0..<count {
            let at = total * Double(index) / Double(count - 1)
            while segment < lengths.count - 1, before + lengths[segment] < at {
                before += lengths[segment]
                segment += 1
            }
            let part = lengths[segment] > 0 ? min(1, (at - before) / lengths[segment]) : 0
            let from = points[segment], to = points[segment + 1]
            result.append(CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
        }
        return result
    }
}

/// Follows one finger from landing to lifting while the key is held.
struct Drawing {
    enum Step: Equatable {
        /// Nothing to do with drawing.
        case none
        case going
        case finished([CGPoint])
    }

    static let longest = 5.0

    private(set) var points: [CGPoint] = []
    private var began: TimeInterval = 0
    private var isDrawing = false
    private var wasTouched = false
    /// Whether the pointer should stay where it is: while drawing, and when the key is let go first,
    /// until the finger lifts.
    private(set) var holdsPointer = false
    /// Whether the finger went anywhere yet, so it isn't there to click.
    private(set) var hasMoved = false

    mutating func update(_ contacts: [Contact], isHeld: Bool, time: TimeInterval) -> Step {
        defer { wasTouched = !contacts.isEmpty }
        if contacts.count != 1 { holdsPointer = false }
        if !isDrawing {
            guard isHeld, !wasTouched, contacts.count == 1 else { return .none }
            isDrawing = true
            began = time
            points = [contacts[0].at]
            holdsPointer = true
            hasMoved = false
            return .going
        }
        // Lifting the finger or letting go of the key ends it.
        guard !contacts.isEmpty, isHeld else {
            isDrawing = false
            if ShapeMatcher.size(points) >= ShapeMatcher.smallest { return .finished(points) }
            holdsPointer = false
            return .none
        }
        guard contacts.count == 1, time - began <= Self.longest else {
            cancel()
            return .none
        }
        points.append(contacts[0].at)
        if hypot(contacts[0].at.x - points[0].x, contacts[0].at.y - points[0].y) > EdgeRecognizer.tapMovement { hasMoved = true }
        return .going
    }

    mutating func cancel() {
        isDrawing = false
        holdsPointer = false
    }
}
