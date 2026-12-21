    private var observer: NSObjectProtocol?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "Screenshots"
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 520))
        buildUI()
        refresh()
        observer = NotificationCenter.default.addObserver(forName: ShotSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopRecording()
    }

import Cocoa

/// Button that records a keyboard shortcut when clicked.
final class ShortcutRecorderButton: NSButton {
    var onChange: ((Shortcut) -> Void)?
    var shortcut: Shortcut { didSet { updateTitle() } }
    /// Capture shortcuts need ⌘/⌥/⌃ (or an F-key). The confirm key can be any key.
    private let requiresModifier: Bool
    private var monitor: Any?

    init(shortcut: Shortcut, requiresModifier: Bool) {
        self.shortcut = shortcut
        self.requiresModifier = requiresModifier
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(toggleRecording)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 130).isActive = true
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func updateTitle() {
        title = monitor == nil ? shortcut.displayString : "Type shortcut…"
    }

    @objc private func toggleRecording() {
        monitor == nil ? startRecording() : stopRecording()
    }

    private func startRecording() {
        NotificationCenter.default.post(name: ShotSettings.recordingStateChanged, object: true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            self.handle(event)
            return nil
        }
        updateTitle()
    }

    func stopRecording() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        updateTitle()
        NotificationCenter.default.post(name: ShotSettings.recordingStateChanged, object: false)
    }

    private func handle(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection(Shortcut.relevantModifiers)
        if event.keyCode == 53 && mods.isEmpty {   // Esc cancels recording
            stopRecording()
            return
        }
        if requiresModifier {
            guard !mods.subtracting(.shift).isEmpty || KeyNames.isFunctionKey(event.keyCode) else {
                NSSound.beep()
                return
            }
        }
        let new = Shortcut(keyCode: UInt32(event.keyCode),
                           modifierFlags: mods.rawValue,
                           keyLabel: KeyNames.label(for: event))
        shortcut = new
        stopRecording()
        onChange?(new)
    }
}

/// The Screenshots page in MacMod's Settings (formerly macscr's Settings window).
final class ShotSettingsViewController: NSViewController {
    private let enabledBox = NSButton(checkboxWithTitle: "Enabled (shortcut is active)", target: nil, action: nil)

    private let shortcutRecorder = ShortcutRecorderButton(shortcut: ShotSettings.shortcut, requiresModifier: true)

    private let instaBox = NSButton(checkboxWithTitle: "Insta Snap: capture as soon as you let go of the trackpad",
                                    target: nil, action: nil)
    private let confirmRecorder = ShortcutRecorderButton(shortcut: ShotSettings.confirmKey, requiresModifier: false)
    private let confirmReset = NSButton(title: "Reset to ↩", target: nil, action: nil)
    private let confirmHelp = NSTextField(labelWithString: "Press this key to save/copy the selection.")

    private let modeControl = NSSegmentedControl(labels: ["Rectangle", "Freeform"],
                                                 trackingMode: .selectOne, target: nil, action: nil)
    private let modeHelp = NSTextField(labelWithString: "")
    private let searchControl = NSSegmentedControl(labels: ["Google Lens", "Siri (Visual Look Up)"],
                                                   trackingMode: .selectOne, target: nil, action: nil)
    private let searchHelp = NSTextField(wrappingLabelWithString: "")

    private let copyBox = NSButton(checkboxWithTitle: "Copy to clipboard", target: nil, action: nil)
    private let saveBox = NSButton(checkboxWithTitle: "Save to folder", target: nil, action: nil)
    private let folderLabel = NSTextField(labelWithString: "")
    private let chooseButton = NSButton(title: "Choose…", target: nil, action: nil)

    private let note = NSTextField(wrappingLabelWithString: "")

    private var observer: NSObjectProtocol?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "Screenshots"
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 520))
        buildUI()
        refresh()
        observer = NotificationCenter.default.addObserver(forName: ShotSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopRecording()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return l
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.spacing = 8
        s.alignment = .centerY
        return s
    }

    private func buildUI() {
        let content = view

        for (box, sel) in [(enabledBox, #selector(toggleEnabled)), (instaBox, #selector(toggleInsta)),
                           (copyBox, #selector(toggleCopy)), (saveBox, #selector(toggleSave))] {
            box.target = self
            box.action = sel
        }

        shortcutRecorder.onChange = { ShotSettings.shortcut = $0 }
        let shortcutReset = NSButton(title: "Reset to ⇧⌘S", target: self, action: #selector(resetShortcut))

        confirmRecorder.onChange = { ShotSettings.confirmKey = $0 }
        confirmReset.target = self
        confirmReset.action = #selector(resetConfirm)
        confirmHelp.textColor = .secondaryLabelColor
        confirmHelp.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chooseButton.target = self
        chooseButton.action = #selector(chooseFolder)

        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        searchControl.target = self
        searchControl.action = #selector(searchChanged)
        for help in [modeHelp, searchHelp] {
            help.textColor = .secondaryLabelColor
            help.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        }
        searchHelp.preferredMaxLayoutWidth = 360

        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.preferredMaxLayoutWidth = 360

        let empty = NSGridCell.emptyContentView
        let grid = NSGridView(views: [
            [label("General"), enabledBox],                                   // 0
            [label("Shortcut"), row([shortcutRecorder, shortcutReset])],      // 3
            [label("Selection"), modeControl],                                // 4
            [empty, modeHelp],                                                // 5
            [label("Capture"), instaBox],                                     // 7
            [empty, row([confirmRecorder, confirmReset])],                    // 8
            [empty, confirmHelp],                                             // 9
            [label("⌘ Search"), searchControl],                               // 10
            [empty, searchHelp],                                              // 11
            [label("Output"), copyBox],                                       // 12
            [empty, saveBox],                                                 // 13
            [empty, row([folderLabel, chooseButton])],                        // 14
            [empty, note],                                                    // 15
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.yPlacement = .center
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        for i in [1, 2, 4, 7, 9, 12] { grid.row(at: i).topPadding = 14 }
        grid.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)

        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
    }

    private func refresh() {
        enabledBox.state = ShotSettings.enabled ? .on : .off

        shortcutRecorder.shortcut = ShotSettings.shortcut

        let insta = ShotSettings.instaSnap
        instaBox.state = insta ? .on : .off
        confirmRecorder.shortcut = ShotSettings.confirmKey
        confirmRecorder.isEnabled = !insta
        confirmReset.isEnabled = !insta
        confirmHelp.textColor = insta ? .tertiaryLabelColor : .secondaryLabelColor
        confirmHelp.stringValue = insta
            ? "Turn off Insta Snap to confirm with a key (default ↩) and adjust the box first."
            : "Press this key to save/copy the selection. Drag inside the box to move it."

        let freeform = ShotSettings.selectionMode == .freeform
        modeControl.selectedSegment = freeform ? 1 : 0
        modeHelp.stringValue = freeform
            ? "Draw any shape; when you let go the ends are joined. The outside is transparent."
            : "Drag a rectangle."

        let lens = ShotSettings.searchProvider == .googleLens
        searchControl.selectedSegment = lens ? 0 : 1
        searchHelp.stringValue = lens
            ? "Hold ⌘ when you let go of the selection to search it with Google Lens. Results open in a chat window where you can ask follow-up questions."
            : "Hold ⌘ when you let go of the selection to open it in Visual Look Up (Siri knowledge, Live Text, translate)."

        copyBox.state = ShotSettings.copyToClipboard ? .on : .off
        let save = ShotSettings.saveToFolder
        saveBox.state = save ? .on : .off
        folderLabel.stringValue = (ShotSettings.saveFolder.path as NSString).abbreviatingWithTildeInPath
        folderLabel.textColor = save ? .labelColor : .disabledControlTextColor
        chooseButton.isEnabled = save

        if !ShotSettings.copyToClipboard && !save {
            note.stringValue = "Copy and Save are both off, so screenshots won't be kept anywhere."
            note.textColor = .systemRed
        } else {
            note.stringValue = "Double-click for the whole screen. Tap empty space, Esc, right-click or \(ShotSettings.shortcut.displayString) again to close."
            note.textColor = .secondaryLabelColor
        }
    }

    func stopRecording() {
        shortcutRecorder.stopRecording()
        confirmRecorder.stopRecording()
    }

    // MARK: Actions

    @objc private func toggleEnabled() { ShotSettings.enabled = (enabledBox.state == .on) }
    @objc private func toggleInsta() { ShotSettings.instaSnap = (instaBox.state == .on) }
    @objc private func modeChanged() {
        ShotSettings.selectionMode = modeControl.selectedSegment == 1 ? .freeform : .rectangle
    }

    @objc private func searchChanged() {
        ShotSettings.searchProvider = searchControl.selectedSegment == 1 ? .siri : .googleLens
    }

    @objc private func toggleCopy() { ShotSettings.copyToClipboard = (copyBox.state == .on) }
    @objc private func toggleSave() { ShotSettings.saveToFolder = (saveBox.state == .on) }

    @objc private func resetShortcut() {
        shortcutRecorder.stopRecording()
        ShotSettings.shortcut = .defaultCapture
    }

    @objc private func resetConfirm() {
        confirmRecorder.stopRecording()
        ShotSettings.confirmKey = .defaultConfirm
    }

    @objc private func chooseFolder() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = ShotSettings.saveFolder
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            ShotSettings.saveFolder = url
        }
    }

}
