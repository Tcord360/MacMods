// Screenshots inside MacMod's: press the shortcut (default ⇧⌘S), drag a box, done.
// Formerly the stand-alone "macscr" app (github.com/Tcord360/macscr).

import Cocoa

@MainActor
final class ScreenshotTool: ModTool {
    static let id = "screenshot"
    let title = "Screenshots"
    let symbol = "camera.viewfinder"
    let blurb = "Press a shortcut, drag a box, and it's on your clipboard."
    let canStopLive = true

    private let hotKey = HotKeyManager()
    private var registeredShortcut: Shortcut?
    private var lastFailedShortcut: Shortcut?
    private var isRecordingShortcut = false
    private var running = false
    private var observers: [NSObjectProtocol] = []

    private var capture: CaptureController?
    private weak var settingsController: ShotSettingsViewController?

    init() {
        ShotSettings.registerDefaults()
        hotKey.onTrigger = { [weak self] in
            Task { @MainActor in self?.startCapture() }
        }
    }

    func start() {
        guard !running else { return }
        running = true
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: ShotSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateHotKey() }
        })
        observers.append(nc.addObserver(forName: ShotSettings.recordingStateChanged, object: nil, queue: .main) { [weak self] note in
            let recording = (note.object as? Bool) ?? false
            Task { @MainActor in
                self?.isRecordingShortcut = recording
                self?.updateHotKey()
            }
        })
        updateHotKey()

        if !ScreenPermission.isGranted {
            // Our own explanation instead of macOS's prompt. Shown a moment after launch so it
            // doesn't pile up with other first-run windows.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.running, !ScreenPermission.isGranted else { return }
                ScreenPermission.showAlert()
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        capture?.cancel()
        updateHotKey()
    }

    var statusText: String {
        if !ScreenPermission.isGranted { return "Needs Screen Recording permission" }
        return ShotSettings.enabled ? "Shortcut \(ShotSettings.shortcut.displayString)" : "Shortcut off"
    }

    var needsAttention: Bool { !ScreenPermission.isGranted }

    // MARK: Hotkey

    private func updateHotKey() {
        let wanted: Shortcut? = (running && ShotSettings.enabled && !isRecordingShortcut) ? ShotSettings.shortcut : nil
        if wanted == registeredShortcut { return }

        hotKey.unregister()
        registeredShortcut = nil
        guard let shortcut = wanted else { return }

        if hotKey.register(shortcut) {
            registeredShortcut = shortcut
            lastFailedShortcut = nil
        } else if shortcut != lastFailedShortcut {
            lastFailedShortcut = shortcut
            let alert = NSAlert()
            alert.messageText = "Couldn't use \(shortcut.displayString)"
            alert.informativeText = "Another app may already be using this shortcut (is the old macscr app still running?). Pick a different one in MacMod's Settings › Screenshots."
            NSApp.activate()
            alert.runModal()
        }
    }

    // MARK: Menu

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(statusText))
        menu.addItem(.separator())
        menu.addItem(ModMenu.item("Take Screenshot", target: self, action: #selector(captureFromMenu)))
        let enabled = ModMenu.item("Shortcut Enabled (\(ShotSettings.shortcut.displayString))",
                                   target: self, action: #selector(toggleEnabled))
        enabled.state = ShotSettings.enabled ? .on : .off
        menu.addItem(enabled)
    }

    @objc private func toggleEnabled() {
        ShotSettings.enabled.toggle()
    }

    @objc private func captureFromMenu() {
        // Let the menu close first so it isn't in the frozen screenshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.startCapture() }
    }

    func makeSettingsController() -> NSViewController {
        let controller = ShotSettingsViewController()
        settingsController = controller
        return controller
    }

    // MARK: Capture

    private func startCapture() {
        guard running else { return }
        // Pressing the shortcut again while capturing closes the capture (like Esc).
        if let current = capture {
            current.cancel()
            return
        }
        settingsController?.stopRecording()
        let controller = CaptureController()
        controller.onFinish = { [weak self] in self?.capture = nil }
        capture = controller
        Task { await controller.start() }
    }
}
