import Foundation

/// How the modules are laid out in the menu bar dropdown: their order, the groups they're in, and
/// which ones are hidden. Hiding a module only takes it out of the dropdown; it keeps running.
struct DropdownLayout: Equatable {
    /// A named submenu that holds modules.
    struct Group: Equatable {
        let id: String
        var name: String
        var modules: [String] = []

        /// What the dropdown shows: never blank, also while the name is being typed.
        var title: String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Group" : trimmed
        }
    }

    enum Item: Equatable {
        case module(String)
        case group(Group)
    }

    /// One line in the editor. A group takes up a line for its name, one for each module in it, and
    /// one for its end, so every position in the list is clearly inside or outside a group.
    enum Row: Hashable {
        case module(String)
        case groupStart(String)
        case groupEnd(String)
    }

    // The order is a list of module ids, with a dictionary in the place of each group.
    private static let orderKey = "dropdown.order"
    private static let hiddenKey = "dropdown.hidden"

    /// Everything from top to bottom, hidden modules included.
    private(set) var items: [Item]
    private(set) var hidden: Set<String>
    /// The order MacMod's comes with.
    private let standard: [String]

    init(standard: [String], items saved: [Item] = [], hidden: Set<String> = []) {
        self.standard = standard
        self.hidden = hidden
        var seen = Set<String>()
        func known(_ id: String) -> Bool { standard.contains(id) && seen.insert(id).inserted }
        items = saved.compactMap { item -> Item? in
            switch item {
            case .module(let id):
                return known(id) ? item : nil
            case .group(var group):
                group.modules = group.modules.filter(known)
                return .group(group)
            }
        }
        // A module that's new since the order was saved goes below the one it normally follows, or
        // below the group that one is in.
        for (i, id) in standard.enumerated() where !seen.contains(id) {
            let above = i == 0 ? nil : items.firstIndex { Self.modules(in: $0).contains(standard[i - 1]) }
            items.insert(.module(id), at: above.map { $0 + 1 } ?? 0)
            seen.insert(id)
        }
    }

    init(standard: [String], defaults: UserDefaults) {
        let saved = (defaults.array(forKey: Self.orderKey) ?? []).compactMap { entry -> Item? in
            if let id = entry as? String { return .module(id) }
            guard let group = entry as? [String: Any], let id = group["id"] as? String else { return nil }
            return .group(Group(id: id, name: group["name"] as? String ?? "", modules: group["modules"] as? [String] ?? []))
        }
        self.init(standard: standard, items: saved, hidden: Set(defaults.stringArray(forKey: Self.hiddenKey) ?? []))
    }

    func save(to defaults: UserDefaults) {
        let order = items.map { item -> Any in
            switch item {
            case .module(let id): return id
            case .group(let group): return ["id": group.id, "name": group.name, "modules": group.modules] as [String: Any]
            }
        }
        defaults.set(order, forKey: Self.orderKey)
        defaults.set(hidden.sorted(), forKey: Self.hiddenKey)
    }

    private static func modules(in item: Item) -> [String] {
        switch item {
        case .module(let id): return [id]
        case .group(let group): return group.modules
        }
    }

    // MARK: Reading

    /// What the dropdown shows: without hidden modules, and without groups that have nothing to show.
    var visibleItems: [Item] {
        items.compactMap { item -> Item? in
            switch item {
            case .module(let id):
                return isShown(id) ? item : nil
            case .group(var group):
                group.modules = group.modules.filter(isShown)
                return group.modules.isEmpty ? nil : .group(group)
            }
        }
    }

    var isStandard: Bool { items == standard.map(Item.module) && hidden.isDisjoint(with: standard) }

    var groups: [Group] {
        items.compactMap { item -> Group? in
            if case .group(let group) = item { return group } else { return nil }
        }
    }

    func group(_ id: String) -> Group? { groups.first { $0.id == id } }
    func group(containing module: String) -> Group? { groups.first { $0.modules.contains(module) } }

    func isShown(_ id: String) -> Bool { !hidden.contains(id) }

    var rows: [Row] { items.flatMap(Self.rows) }

    private static func rows(of item: Item) -> [Row] {
        switch item {
        case .module(let id): return [.module(id)]
        case .group(let group): return [.groupStart(group.id)] + group.modules.map(Row.module) + [.groupEnd(group.id)]
        }
    }

    /// How many lines move along with this one: a group moves with everything in it.
    func rowCount(movingWith row: Row) -> Int {
        guard case .groupStart(let id) = row, let group = group(id) else { return 1 }
        return group.modules.count + 2
    }

    // MARK: Changing

    mutating func setShown(_ id: String, _ shown: Bool) {
        if shown { hidden.remove(id) } else { hidden.insert(id) }
    }

    /// Adds an empty group at the bottom and returns its id.
    @discardableResult
    mutating func addGroup(named name: String) -> String {
        let group = Group(id: UUID().uuidString, name: name)
        items.append(.group(group))
        return group.id
    }

    mutating func renameGroup(_ id: String, to name: String) {
        guard let index = index(ofGroup: id), var group = group(id) else { return }
        group.name = name
        items[index] = .group(group)
    }

    /// Removes a group and leaves its modules in its place.
    mutating func removeGroup(_ id: String) {
        guard let index = index(ofGroup: id), let group = group(id) else { return }
        items.replaceSubrange(index...index, with: group.modules.map(Item.module))
    }

    /// Puts a module at the end of a group, or right below the group it's in when `id` is nil.
    mutating func move(_ module: String, toGroup id: String?) {
        let destination = id ?? group(containing: module)?.id
        guard let destination, standard.contains(module) else { return }
        var rows = self.rows.filter { $0 != .module(module) }
        guard let end = rows.firstIndex(of: .groupEnd(destination)) else { return }
        rows.insert(.module(module), at: id == nil ? end + 1 : end)
        rebuild(from: rows)
    }

    /// Moves a line to a position in `rows`; positions past either end mean that end. A group takes
    /// its modules along, and goes to the nearest position that isn't inside another group.
    mutating func move(_ row: Row, to index: Int) {
        var rows = self.rows
        guard let from = rows.firstIndex(of: row) else { return }
        if case .groupEnd = row { return }
        let count = rowCount(movingWith: row)
        let block = Array(rows[from..<from + count])
        rows.removeSubrange(from..<from + count)
        var target = min(max(index, 0), rows.count)
        if case .groupStart = row {
            var depth = 0
            var free = [0]
            for (i, other) in rows.enumerated() {
                if case .groupStart = other { depth += 1 }
                if case .groupEnd = other { depth -= 1 }
                if depth == 0 { free.append(i + 1) }
            }
            target = free.min { abs($0 - target) < abs($1 - target) } ?? 0
        }
        rows.insert(contentsOf: block, at: target)
        rebuild(from: rows)
    }

    /// Moves a line one step up (-1) or down (1). A module steps into and out of groups on its way.
    mutating func step(_ row: Row, by step: Int) {
        guard canStep(row, by: step) else { return }
        if case .groupStart(let id) = row, let index = index(ofGroup: id) {
            items.swapAt(index, index + step)
        } else if let index = rows.firstIndex(of: row) {
            move(row, to: index + step)
        }
    }

    func canStep(_ row: Row, by step: Int) -> Bool {
        if case .groupStart(let id) = row {
            return index(ofGroup: id).map { items.indices.contains($0 + step) } ?? false
        }
        return rows.firstIndex(of: row).map { rows.indices.contains($0 + step) } ?? false
    }

    mutating func reset() {
        items = standard.map(Item.module)
        hidden = []
    }

    private func index(ofGroup id: String) -> Int? {
        items.firstIndex { item -> Bool in
            if case .group(let group) = item { return group.id == id } else { return false }
        }
    }

    private mutating func rebuild(from rows: [Row]) {
        var result: [Item] = []
        var open: Group?
        for row in rows {
            switch row {
            case .module(let id):
                if open == nil { result.append(.module(id)) } else { open?.modules.append(id) }
            case .groupStart(let id):
                open = group(id)
                open?.modules = []
            case .groupEnd:
                if let group = open { result.append(.group(group)) }
                open = nil
            }
        }
        items = result
    }
}
