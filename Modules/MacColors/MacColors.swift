// Mac Colors: an accent, folder and text highlight color of your own, for all of macOS.
//
// The colors stay when MacMod's quits, like the ones from System Settings. Turning the tool off
// brings back the ones from before. A color you change in System Settings meanwhile wins.

import AppKit

@MainActor
final class MacColors: ObservableObject {
    /// Leaves the color to macOS.
    static let mac = "mac"

    /// "mac" or #RRGGBB.
    @Published private(set) var choices: [ColorKind: String] = [:]
    /// The color of what's selected in MacMod's itself, as ModColor saves it.
    @Published private(set) var macMods: String
    private(set) var isRunning = false
    /// "mac" or #RRGGBB for each window button.
    @Published private(set) var buttons: [WindowButton: String] = [:]
    let windowButtons = WindowButtons()

    private let store: UserDefaults
    private var waiting: [ColorKind: DispatchWorkItem] = [:]
    /// Gives open apps time to read the closest standard color, before the real one is saved.
    private let settleTime: TimeInterval = 1.5

    init(store: UserDefaults = UserDefaults(suiteName: "com.tcord360.macmods.colors") ?? .standard) {
        self.store = store
        macMods = UserDefaults.standard.string(forKey: ModColor.key) ?? ModColor.mac
        for kind in ColorKind.allCases {
            let saved = store.string(forKey: kind.rawValue) ?? Self.mac
            choices[kind] = RGB(saved) == nil ? Self.mac : saved
        }
        for button in WindowButton.allCases { buttons[button] = store.string(forKey: buttonKey(button)) ?? Self.mac }
        drawButtons()
    }

    // MARK: Window buttons

    func color(_ button: WindowButton) -> RGB? { RGB(buttons[button] ?? Self.mac) }

    func choose(_ color: RGB?, for button: WindowButton) {
        buttons[button] = color?.hex ?? Self.mac
        store.set(buttons[button], forKey: buttonKey(button))
        drawButtons()
    }

    var hasOwnButtons: Bool { WindowButton.allCases.contains { color($0) != nil } }

    private func buttonKey(_ button: WindowButton) -> String { "button.\(button.rawValue)" }

    private func drawButtons() {
        windowButtons.colors = Dictionary(uniqueKeysWithValues: WindowButton.allCases.compactMap { button in color(button).map { (button, $0.nsColor) } })
    }

    // MARK: Choosing

    func choice(_ kind: ColorKind) -> String { choices[kind] ?? Self.mac }
    func color(_ kind: ColorKind) -> RGB? { RGB(choice(kind)) }

    /// The accent color macOS uses for the chosen one.
    var accent: Accent? { color(.accent).map { Accent.closest(to: $0) } }

    func isAvailable(_ kind: ColorKind) -> Bool { kind != .folder || SystemColors.canColorFolders }

    /// Nil leaves the color to macOS. Waits a moment with `soon`, for a color that's still being dragged.
    func choose(_ color: RGB?, for kind: ColorKind, soon: Bool = false) {
        let choice = color?.hex ?? Self.mac
        guard choice != self.choice(kind), isAvailable(kind) else { return }
        choices[kind] = choice
        store.set(choice, forKey: kind.rawValue)
        guard isRunning else { return }
        later(kind, after: soon ? 0.3 : 0) { $0.update(kind) }
    }

    func chooseForAll(_ color: RGB?, soon: Bool = false) {
        for kind in ColorKind.allCases { choose(color, for: kind, soon: soon) }
        chooseForMacMods(color?.hex ?? ModColor.mac)
        if color == nil { for button in WindowButton.allCases { choose(nil, for: button) } }
    }

    /// MacMod's follows the saved choice by itself.
    func chooseForMacMods(_ choice: String) {
        guard choice != macMods else { return }
        macMods = choice
        UserDefaults.standard.set(choice, forKey: ModColor.key)
        // MacMod's tells all apps to look at their color again.
        if needsSettling { update(.accent) }
    }

    var hasOwnColor: Bool { macMods != ModColor.mac || hasOwnButtons || ColorKind.allCases.contains { color($0) != nil } }

    var statusText: String {
        let own = ColorKind.allCases.filter { color($0) != nil && isAvailable($0) }.count
        if own == 0 { return hasOwnButtons ? "Your own window buttons" : "Using macOS's own colors" }
        return "\(own) of your own color\(own == 1 ? "" : "s")"
    }

    // MARK: Running

    func start() {
        isRunning = true
        windowButtons.start()
        followSystemSettings()
        for kind in ColorKind.allCases where isAvailable(kind) && store.string(forKey: appliedKey(kind)) ?? Self.mac != choice(kind) {
            update(kind)
        }
    }

    func stop() {
        isRunning = false
        windowButtons.stop()
        for item in waiting.values { item.cancel() }
        waiting = [:]
        for kind in ColorKind.allCases { restore(kind) }
    }

    /// Lets go of a color that was changed in System Settings after it was set here.
    func followSystemSettings() {
        for kind in ColorKind.allCases where waiting[kind] == nil {
            guard let written = store.dictionary(forKey: writtenKey(kind)), !same(GlobalSettings.read(kind.keys), written) else { continue }
            forget(kind)
            choices[kind] = Self.mac
            store.set(Self.mac, forKey: kind.rawValue)
        }
    }

    // MARK: Changing macOS

    private func originalKey(_ kind: ColorKind) -> String { "\(kind.rawValue).original" }
    private func writtenKey(_ kind: ColorKind) -> String { "\(kind.rawValue).written" }
    private func appliedKey(_ kind: ColorKind) -> String { "\(kind.rawValue).applied" }

    private func same(_ a: [String: Any], _ b: [String: Any]) -> Bool { (a as NSDictionary).isEqual(to: b) }

    private func later(_ kind: ColorKind, after delay: TimeInterval, _ work: @escaping @MainActor (MacColors) -> Void) {
        waiting[kind]?.cancel()
        waiting[kind] = nil
        if delay == 0 { return work(self) }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.waiting[kind] = nil
                work(self)
            }
        }
        waiting[kind] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Makes macOS match the choice.
    private func update(_ kind: ColorKind) {
        guard let color = color(kind) else { return restore(kind) }
        switch kind {
        case .accent:
            let accent = Accent.closest(to: color)
            if accent.isStandard {
                write(accent.settings, kind)
            } else {
                // Only apps that open from now on can show this one. The open ones get the closest color
                // they can show, and keep it when the setting changes again without them being told.
                write(Accent.closest(to: accent.rgb, in: Accent.standard).settings, kind)
                later(kind, after: settleTime) {
                    $0.write(accent.settings, kind, tell: false)
                    $0.store.set(color.hex, forKey: $0.appliedKey(kind))
                }
                return
            }
        case .folder:
            write(["AppleIconAppearanceTintColor": "Other", "AppleIconAppearanceCustomTintColor": color.numbers + " 1.000000"], kind)
        case .highlight:
            write(["AppleHighlightColor": color.numbers + " Other"], kind)
        }
        store.set(color.hex, forKey: appliedKey(kind))
    }

    private func write(_ values: [String: Any], _ kind: ColorKind, tell: Bool = true) {
        if store.dictionary(forKey: writtenKey(kind)) == nil {
            store.set(GlobalSettings.read(kind.keys), forKey: originalKey(kind))
        }
        GlobalSettings.write(values, keys: kind.keys)
        if tell { announce(kind) }
        store.set(GlobalSettings.read(kind.keys), forKey: writtenKey(kind))
    }

    /// Brings back the color from before, unless it was changed in System Settings since.
    private func restore(_ kind: ColorKind) {
        guard let written = store.dictionary(forKey: writtenKey(kind)) else { return }
        if same(GlobalSettings.read(kind.keys), written) {
            GlobalSettings.write(store.dictionary(forKey: originalKey(kind)) ?? [:], keys: kind.keys)
            announce(kind)
        }
        forget(kind)
    }

    private func announce(_ kind: ColorKind) {
        switch kind {
        case .accent: SystemColors.tellApps()
        case .folder: SystemColors.redrawFolders()
        case .highlight: if needsSettling { update(.accent) } else { SystemColors.tellApps() }
        }
    }

    /// Whether open apps would go back to blue if they looked at their accent color now, because it's
    /// one that they can only show after reopening.
    private var needsSettling: Bool { isRunning && waiting[.accent] == nil && accent?.isStandard == false }

    private func forget(_ kind: ColorKind) {
        for key in [originalKey(kind), writtenKey(kind), appliedKey(kind)] { store.removeObject(forKey: key) }
    }
}
