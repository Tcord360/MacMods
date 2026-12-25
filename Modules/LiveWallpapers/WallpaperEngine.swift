// Shows the wallpapers: a window per display, or per Space, between macOS's own wallpaper and the
// desktop icons. A video only plays while someone can see it and the Mac has power to spare.

import AppKit
import AVFoundation
import IOKit.ps

/// Lies under the desktop icons (and so under MacWod's widgets), and lets every click through.
final class WallpaperWindow: NSWindow {
    private let video = AVPlayerLayer()
    private let picture = CALayer()
    var itemID: String?

    init(everySpace: Bool) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        collectionBehavior = everySpace ? [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
                                        : [.stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        let view = NSView()
        view.wantsLayer = true
        contentView = view
        for layer in [picture, video] {
            layer.frame = view.bounds
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            view.layer?.addSublayer(layer)
        }
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        video.videoGravity = .resizeAspectFill
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(picture image: CGImage?, player: AVPlayer?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = image
        video.player = player
        CATransaction.commit()
    }
}

enum PauseReason: String, CaseIterable {
    case byHand, asleep, locked, lowPower, battery, hot, covered

    var label: String {
        switch self {
        case .byHand: return "Paused"
        case .asleep: return "Paused, the screen is off"
        case .locked: return "Paused, the Mac is locked"
        case .lowPower: return "Paused in Low Power Mode"
        case .battery: return "Paused to save the battery"
        case .hot: return "Paused, the Mac is hot"
        case .covered: return "Paused while windows cover it"
        }
    }
}

@MainActor
final class WallpaperEngine: ObservableObject {
    struct Place: Hashable {
        let display: String
        /// nil: every Space of the display.
        let space: UInt64?
    }

    private struct Playback {
        let player: AVQueuePlayer
        let looper: AVPlayerLooper
        let file: URL
    }

    let library: WallpaperLibrary
    private(set) var windows: [Place: WallpaperWindow] = [:]
    /// One per video, however many displays show it, so it's only decoded once.
    private var playbacks: [String: Playback] = [:]
    @Published private(set) var paused: PauseReason?
    @Published var pausedByHand = false { didSet { updatePlayback() } }

    private var isOn = false
    private var isAsleep = false
    private var isLocked = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var powerSource: CFRunLoopSource?
    private var timer: Timer?
    /// For the tests, which run on a Mac without a battery.
    var batteryLevel: () -> Int? = WallpaperEngine.levelOnBattery

    init(library: WallpaperLibrary) { self.library = library }

    func start() {
        guard !isOn else { return }
        isOn = true
        let workspace = NSWorkspace.shared.notificationCenter
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.sync() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { engine in
            engine.sync()
            // A window can still count as on the Space in front just after the switch.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak engine] in engine?.updatePlayback() }
        }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.updatePlayback() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.isAsleep = true; $0.updatePlayback() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.isAsleep = false; $0.updatePlayback() }
        observe(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")) { $0.isLocked = true; $0.updatePlayback() }
        observe(DistributedNotificationCenter.default(), .init("com.apple.screenIsUnlocked")) { $0.isLocked = false; $0.updatePlayback() }
        observe(.default, .NSProcessInfoPowerStateDidChange) { $0.updatePlayback() }
        observe(.default, ProcessInfo.thermalStateDidChangeNotification) { $0.updatePlayback() }
        watchPower()
        sync()
    }

    func stop() {
        isOn = false
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        powerSource = nil
        sync()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (WallpaperEngine) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }))
    }

    private func watchPower() {
        // The engine lives as long as the plug-in, which is never unloaded.
        let me = Unmanaged.passUnretained(self).toOpaque()
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let engine = Unmanaged<WallpaperEngine>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { engine.updatePlayback() }
        }, me)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
    }

    /// How full the battery is in percent, or nil while the Mac is plugged in.
    nonisolated static func levelOnBattery() -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey else { return nil }
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for source in sources {
            guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = about[kIOPSCurrentCapacityKey] as? Int, let full = about[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return now * 100 / full
        }
        return 100
    }

    // MARK: Windows

    /// Brings the windows in line with the choices, the displays and the Spaces.
    func sync() {
        var wanted: [Place: (item: WallpaperItem, screen: NSScreen, isCurrent: Bool)] = [:]
        if isOn {
            let spaces = Spaces.all()
            for screen in NSScreen.screens {
                let display = screen.uuid
                let own = spaces.filter { $0.display == nil || $0.display == display }
                if own.contains(where: { library.choices.spaces[$0.key] != nil }) {
                    for space in own {
                        guard let item = library.item(library.choices.item(display: display, space: space.key)) else { continue }
                        wanted[Place(display: display, space: space.id)] = (item, screen, space.isCurrent)
                    }
                } else if let item = library.item(library.choices.item(display: display, space: nil)) {
                    wanted[Place(display: display, space: nil)] = (item, screen, true)
                }
            }
        }

        let old = windows
        for (place, want) in wanted {
            if let window = windows[place] {
                if window.frame != want.screen.frame { window.setFrame(want.screen.frame, display: true) }
                let isOld = want.item.isVideo && playbacks[want.item.id]?.file != library.desktopFile(of: want.item)
                if window.itemID != want.item.id || isOld { show(want.item, in: window, on: want.screen) }
            } else {
                let window = WallpaperWindow(everySpace: place.space == nil)
                window.setFrame(want.screen.frame, display: false)
                show(want.item, in: window, on: want.screen)
                // Unseen until it's on its own Space.
                window.alphaValue = 0
                window.orderFrontRegardless()
                if let space = place.space, !Spaces.move(window, to: space), !want.isCurrent {
                    // It comes when that Space is in front.
                    window.close()
                    continue
                }
                window.alphaValue = 1
                windows[place] = window
            }
        }
        // The old ones go last, so macOS's own wallpaper doesn't flash in between.
        for (place, window) in old where wanted[place] == nil {
            window.show(picture: nil, player: nil)
            window.close()
            windows[place] = nil
        }
        let inUse = Set(windows.values.compactMap(\.itemID))
        for (id, playback) in playbacks where !inUse.contains(id) {
            playback.player.pause()
            playback.looper.disableLooping()
            playbacks[id] = nil
        }
        updatePlayback()
    }

    private func show(_ item: WallpaperItem, in window: WallpaperWindow, on screen: NSScreen) {
        window.itemID = item.id
        if item.isVideo {
            // The still is there until the first frame comes.
            window.show(picture: WallpaperLibrary.picture(library.thumbnail(of: item), edge: 640), player: playback(of: item).player)
        } else {
            // Enough pixels to fill the screen, also for a picture that's much wider or taller.
            window.show(picture: WallpaperLibrary.picture(library.original(of: item), edge: screen.pixelEdge * 3 / 2), player: nil)
        }
    }

    private func playback(of item: WallpaperItem) -> Playback {
        let file = library.desktopFile(of: item)
        let old = playbacks[item.id]
        if let old, old.file == file { return old }
        // Another frame rate is another file.
        old?.player.pause()
        old?.looper.disableLooping()
        let player = AVQueuePlayer()
        player.isMuted = true
        // Or the screen would never turn off.
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        let playback = Playback(player: player, looper: AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: file)), file: file)
        playbacks[item.id] = playback
        return playback
    }

    // MARK: Playing and pausing

    var hasVideo: Bool { !playbacks.isEmpty }
    func isPlaying(_ id: String) -> Bool { (playbacks[id]?.player.rate ?? 0) > 0 }

    private var reasonForAll: PauseReason? {
        let process = ProcessInfo.processInfo
        if pausedByHand { return .byHand }
        if isAsleep { return .asleep }
        if isLocked { return .locked }
        if process.isLowPowerModeEnabled { return .lowPower }
        if let level = batteryLevel(), library.pauseBelow == 100 || level < library.pauseBelow { return .battery }
        if process.thermalState == .serious || process.thermalState == .critical { return .hot }
        return nil
    }

    func updatePlayback() {
        var reason = reasonForAll
        var seen: Set<String> = []
        if reason == nil, hasVideo {
            let others = Coverage.otherWindows()
            for (place, window) in windows {
                guard let id = window.itemID, playbacks[id] != nil, window.isOnActiveSpace,
                      let screen = NSScreen.screens.first(where: { $0.uuid == place.display }),
                      !Coverage.isCovered(screen, by: others) else { continue }
                seen.insert(id)
            }
            if seen.isEmpty { reason = .covered }
        }
        for (id, playback) in playbacks {
            let play = seen.contains(id)
            if play != (playback.player.rate > 0) { play ? playback.player.play() : playback.player.pause() }
        }
        let shown = hasVideo ? reason : nil
        if shown != paused { paused = shown }

        // Nothing tells when another app's window moves, so look every few seconds, unless it makes no difference.
        let needsTimer = hasVideo && reasonForAll == nil
        if needsTimer, timer == nil {
            let new = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.updatePlayback() } }
            new.tolerance = 1
            RunLoop.main.add(new, forMode: .common)
            timer = new
        } else if !needsTimer {
            timer?.invalidate()
            timer = nil
        }
    }
}

/// How much of a screen other apps' windows hide. macOS's own answer (a window's occlusionState) is no
/// use here: it counts the desktop as visible as long as the strip behind the menu bar or Dock is, and
/// on macOS 26 as hidden while it's in plain sight.
@MainActor
enum Coverage {
    /// Where the normal windows on screen are, measured from the top left. Needs no permission.
    static func otherWindows() -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.9,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 50, rect.height > 50 else { return nil }
            return rect
        }
    }

    static func isCovered(_ screen: NSScreen, by windows: [CGRect]) -> Bool {
        let top = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let usable = screen.visibleFrame
        return share(of: CGRect(x: usable.minX, y: top - usable.maxY, width: usable.width, height: usable.height), under: windows) >= 0.9
    }

    /// The part of `area` under `windows`, from 0 to 1, measured at 32 by 32 points.
    static func share(of area: CGRect, under windows: [CGRect]) -> Double {
        let near = windows.filter { $0.intersects(area) }
        guard !near.isEmpty else { return 0 }
        let steps = 32
        var hidden = 0
        for row in 0..<steps {
            for column in 0..<steps {
                let point = CGPoint(x: area.minX + (Double(column) + 0.5) * area.width / Double(steps),
                                    y: area.minY + (Double(row) + 0.5) * area.height / Double(steps))
                if near.contains(where: { $0.contains(point) }) { hidden += 1 }
            }
        }
        return Double(hidden) / Double(steps * steps)
    }
}
