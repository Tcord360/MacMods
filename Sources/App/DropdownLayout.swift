import Foundation

/// How the modules are laid out in the menu bar dropdown: their order, and which ones are hidden.
/// Hiding a module only takes it out of the dropdown; the module itself keeps running.
struct DropdownLayout: Equatable {
    private static let orderKey = "dropdown.order"
    private static let hiddenKey = "dropdown.hidden"

    /// Every known module's id, from top to bottom, hidden ones included.
    private(set) var order: [String]
    private(set) var hidden: Set<String>
    /// The order MacMod's comes with.
    private let standard: [String]

    init(standard: [String], order saved: [String] = [], hidden: Set<String> = []) {
        self.standard = standard
        self.hidden = hidden
        var seen = Set<String>()
        var order = saved.filter { standard.contains($0) && seen.insert($0).inserted }
        // A module that's new since the order was saved goes below the one it normally follows.
        for (i, id) in standard.enumerated() where !seen.contains(id) {
            let above = i == 0 ? nil : order.firstIndex(of: standard[i - 1])
            order.insert(id, at: above.map { $0 + 1 } ?? 0)
            seen.insert(id)
        }
        self.order = order
    }

    init(standard: [String], defaults: UserDefaults) {
        self.init(standard: standard,
                  order: defaults.stringArray(forKey: Self.orderKey) ?? [],
                  hidden: Set(defaults.stringArray(forKey: Self.hiddenKey) ?? []))
    }

    func save(to defaults: UserDefaults) {
        defaults.set(order, forKey: Self.orderKey)
        defaults.set(hidden.sorted(), forKey: Self.hiddenKey)
    }

    var visible: [String] { order.filter { !hidden.contains($0) } }
    var isStandard: Bool { order == standard && hidden.isDisjoint(with: standard) }

    func isShown(_ id: String) -> Bool { !hidden.contains(id) }

    mutating func setShown(_ id: String, _ shown: Bool) {
        if shown { hidden.remove(id) } else { hidden.insert(id) }
    }

    /// Moves a module to a position in `order`; positions past either end mean that end.
    mutating func move(_ id: String, to index: Int) {
        guard let from = order.firstIndex(of: id) else { return }
        order.remove(at: from)
        order.insert(id, at: min(max(index, 0), order.count))
    }

    mutating func reset() {
        order = standard
        hidden = []
    }
}
