// Live Wallpapers as a MacMod's plug-in, and its Settings page.

import Cocoa
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@objc(MMLiveWallpapersTool)
final class LiveWallpapersTool: NSObject, MacModPlugin {
    let toolID = "wallpaper"
    let title = "Live Wallpapers"
    let symbol = "photo.on.rectangle.angled"
    let blurb = "Plays your own videos as wallpaper, with a different one for each desktop and the lock screen."
    let canStopLive = true

    let library: WallpaperLibrary
    let engine: WallpaperEngine
    let lockScreen: LockScreen

    override convenience init() { self.init(library: WallpaperLibrary(), lockVideo: LockScreenVideo()) }

    init(library: WallpaperLibrary, lockVideo: LockScreenVideo) {
        self.library = library
        engine = WallpaperEngine(library: library)
        lockScreen = LockScreen(library: library, video: lockVideo)
        super.init()
        library.onChange = { [weak self] in
            self?.engine.sync()
            self?.lockScreen.sync()
        }
    }

    func attach(host: MacModHost) { ModHost.host = host }
    func start() {
        engine.start()
        lockScreen.start()
    }
    /// The lock screen's video stays: macOS plays that one by itself, also while MacMod's is closed.
    func stop() { engine.stop() }

    var statusText: String {
        if let adding = library.adding { return "Adding \(adding.name)…" }
        if let paused = engine.paused { return paused.label }
        if engine.hasVideo { return "Playing" }
        return engine.windows.isEmpty ? "No wallpaper chosen" : "Active"
    }
    var needsAttention: Bool { false }

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(statusText))
        menu.addItem(.separator())
        if engine.hasVideo {
            menu.addItem(ModMenu.item(engine.pausedByHand ? "Play" : "Pause", target: self, action: #selector(togglePause)))
        }
        guard !library.items.isEmpty else { return }
        let submenu = NSMenu()
        for item in library.items {
            let places = NSMenu()
            for place in Place.allCases where item.isVideo || place == .desktop {
                if place != .desktop, !LockScreenVideo.isSupported { continue }
                let entry = ModMenu.item(place.title, target: self, action: #selector(choose(_:)))
                entry.representedObject = [item.id, place.rawValue]
                switch place {
                case .desktop: entry.state = library.choices.isOnDesktop(item.id) ? .on : .off
                case .lockScreen: entry.state = library.choices.lockScreen == item.id ? .on : .off
                case .both: break
                }
                places.addItem(entry)
            }
            let entry = NSMenuItem(title: item.name, action: nil, keyEquivalent: "")
            entry.submenu = places
            submenu.addItem(entry)
        }
        let parent = NSMenuItem(title: "Set Wallpaper", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        menu.addItem(parent)
    }

    @objc private func togglePause() { engine.pausedByHand.toggle() }
    @objc private func choose(_ sender: NSMenuItem) {
        guard let what = sender.representedObject as? [String], what.count == 2,
              let item = library.item(what[0]), let place = Place(rawValue: what[1]) else { return }
        lockScreen.set(item, as: place)
    }

    func makeSettingsController() -> NSViewController {
        NSHostingController(rootView: WallpaperSettingsView(library: library, engine: engine, lockScreen: lockScreen))
    }
}

/// Where a wallpaper goes.
enum Place: String, CaseIterable {
    case desktop, lockScreen, both

    var title: String {
        switch self {
        case .desktop: return "Desktop"
        case .lockScreen: return "Lock Screen"
        case .both: return "Both"
        }
    }
}

/// Keeps the lock screen's video in line with the choice. Converting takes a while, so it reports how far it is.
@MainActor
final class LockScreen: ObservableObject {
    let library: WallpaperLibrary
    let video: LockScreenVideo
    @Published private(set) var progress: Double?
    @Published private(set) var problem: String?
    @Published private(set) var isChoosing = false
    /// The video that's in macOS's catalog now, and its frame rate: "id@30".
    private var installed: String? {
        didSet { store?.set(installed, forKey: "lockScreenInstalled") }
    }
    private let store = UserDefaults(suiteName: WallpaperLibrary.suite)
    private var isOn = false

    init(library: WallpaperLibrary, video: LockScreenVideo) {
        self.library = library
        self.video = video
        installed = store?.string(forKey: "lockScreenInstalled")
    }

    func start() {
        isOn = true
        if !video.isInstalled { installed = nil }
        if let item = library.item(installedID) { video.refresh(name: item.name) }
        sync()
    }

    private var installedID: String? { installed.map { String($0.prefix { $0 != "@" }) } }
    private static func version(of item: WallpaperItem) -> String { "\(item.id)@\(item.rateOnLockScreen)" }

    /// Puts a wallpaper on the desktop, the lock screen or both. Pictures only go on the desktop.
    func set(_ item: WallpaperItem, as place: Place) {
        if place != .lockScreen { library.choices.setDesktop(item.id) }
        guard place != .desktop, item.isVideo, LockScreenVideo.isSupported else { return }
        if library.choices.lockScreen == item.id, installed == Self.version(of: item), !isChoosing, progress == nil {
            // It's ready, but another wallpaper was chosen in System Settings since.
            isChoosing = true
            Task {
                await video.choose()
                isChoosing = false
            }
        } else {
            library.choices.lockScreen = item.id
        }
    }

    func sync() {
        let wanted = library.item(library.choices.lockScreen)
        guard isOn, progress == nil, wanted.map(Self.version) != installed else { return }
        problem = nil
        guard let item = wanted else {
            video.remove()
            installed = nil
            return
        }
        progress = 0
        Task {
            do {
                try await video.install(library.original(of: item), name: item.name, rate: item.rateOnLockScreen, chooses: installedID != item.id) { [weak self] done in
                    Task { @MainActor in if self?.progress != nil { self?.progress = done } }
                }
                installed = Self.version(of: item)
                progress = nil
            } catch {
                progress = nil
                problem = error.localizedDescription
                guard library.choices.lockScreen == item.id else { return sync() }
                if installedID == item.id, let rate = installed?.split(separator: "@").last.flatMap({ Int($0) }) {
                    library.setRate(rate, of: item.id, on: .lockScreen)   // the one from before still works
                } else {
                    library.choices.lockScreen = installedID
                }
                return
            }
            sync()   // another one may have been chosen meanwhile
        }
    }
}

struct WallpaperSettingsView: View {
    @ObservedObject var library: WallpaperLibrary
    @ObservedObject var engine: WallpaperEngine
    @ObservedObject var lockScreen: LockScreen

    var body: some View {
        Form {
            Section {
                gallery
                if let item = library.item(library.selected) { actions(item) }
                if let adding = library.adding {
                    ProgressView(value: adding.progress) { Text("Preparing \(adding.name)…") }
                }
                if let problem = library.problem { warning(problem) }
            } header: {
                HStack {
                    Text("Your wallpapers")
                    Spacer()
                    Button("Add…", action: pick).disabled(library.adding != nil)
                }
            } footer: {
                SectionNote("Click a wallpaper to choose where it goes. Add videos or pictures with the button, or drop them on this list. MacMod's keeps its own copies.")
            }

            inUse
            if NSScreen.screens.count > 1 || Spaces.all().count > 1 { perDesktop }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("On battery, pause")
                        Spacer()
                        Text(batteryLabel).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(library.pauseBelow) }, set: { library.pauseBelow = Int($0) }), in: 0...100, step: 5) {
                        Text("On battery, pause")
                    }
                    .labelsHidden()
                }
                if let paused = engine.paused { Label(paused.label, systemImage: "pause.circle").foregroundStyle(.secondary) }
            } header: {
                Text("Power")
            } footer: {
                SectionNote("Videos on the desktop always pause when windows cover them, when the screen is off, in Low Power Mode and when your Mac gets hot. macOS plays the lock screen's video itself, so these don't apply there: it only plays while the lock screen is showing.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 620)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            Task {
                var files: [URL] = []
                for provider in providers { if let url = await Self.file(from: provider) { files.append(url) } }
                await library.add(files)
            }
            return true
        }
    }

    private var batteryLabel: String {
        switch library.pauseBelow {
        case 0: return "Never"
        case 100: return "Always"
        default: return "Below \(library.pauseBelow)%"
        }
    }

    private static func file(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = WallpaperLibrary.types
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        Task { await library.add(panel.urls) }
    }

    private func warning(_ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
    }

    // MARK: The wallpapers

    @ViewBuilder private var gallery: some View {
        if library.items.isEmpty {
            Text("No wallpapers yet").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(library.items) { item in
                    WallpaperCard(item: item, picture: library.thumbnail(of: item), isSelected: library.selected == item.id,
                                  isOnDesktop: library.choices.isOnDesktop(item.id), isOnLockScreen: library.choices.lockScreen == item.id,
                                  select: { library.selected = item.id }, remove: library.remove)
                        .contextMenu {
                            ForEach(places(for: item), id: \.self) { place in Button("Set as \(place.title)") { lockScreen.set(item, as: place) } }
                        }
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// The selected wallpaper, and where it can go.
    private func actions(_ item: WallpaperItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Set “\(item.name)” as").lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                ForEach(places(for: item), id: \.self) { place in
                    Button(place.title) { lockScreen.set(item, as: place) }
                        .disabled(place != .desktop && isBusy)
                }
            }
            if item.isVideo { rates(item) }
            if !item.isVideo, LockScreenVideo.isSupported {
                Text("Only videos can go on the lock screen from here.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func rates(_ item: WallpaperItem) -> some View {
        if item.highestRate > WallpaperItem.lowestRate {
            RateSlider(title: "Desktop", rate: item.rateOnDesktop, highest: item.highestRate) { library.setRate($0, of: item.id, on: .desktop) }
                .id("\(item.id) desktop \(item.rateOnDesktop) \(item.highestRate)")
            if let preparing = library.preparing, preparing.id == item.id {
                ProgressView(value: preparing.progress) { Text("Preparing the new frame rate…").font(.caption) }
            }
            if LockScreenVideo.isSupported {
                RateSlider(title: "Lock screen", rate: item.rateOnLockScreen, highest: item.highestRate) { library.setRate($0, of: item.id, on: .lockScreen) }
                    .disabled(isBusy)
                    .id("\(item.id) lock \(item.rateOnLockScreen) \(item.highestRate)")
            }
            Text("Fewer frames a second take less energy. The highest is the video's own \(item.highestRate).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func places(for item: WallpaperItem) -> [Place] { item.isVideo && LockScreenVideo.isSupported ? Place.allCases : [.desktop] }
    private var isBusy: Bool { lockScreen.progress != nil || lockScreen.isChoosing }

    // MARK: What's in use

    private var inUse: some View {
        Section {
            LabeledContent("Desktop") {
                HStack {
                    Text(desktopName)
                    if library.choices.hasDesktop { Button("Remove") { library.choices.setDesktop(nil) } }
                }
            }
            if LockScreenVideo.isSupported {
                LabeledContent("Lock screen") {
                    HStack {
                        Text(library.item(library.choices.lockScreen)?.name ?? "From System Settings")
                        if library.choices.lockScreen != nil { Button("Remove") { library.choices.lockScreen = nil }.disabled(isBusy) }
                    }
                }
                if let progress = lockScreen.progress, progress < 1 {
                    ProgressView(value: progress) { Text("Preparing the lock screen…") }
                } else if isBusy {
                    HStack { ProgressView().controlSize(.small); Text("Setting the lock screen…") }
                } else if let problem = lockScreen.problem {
                    warning(problem)
                } else if library.choices.lockScreen != nil {
                    TimelineView(.periodic(from: .now, by: 2)) { _ in chosen }
                }
            } else {
                Text("A video on the lock screen needs macOS 27 or later.").foregroundStyle(.secondary)
            }
        } header: {
            Text("In use")
        } footer: {
            if LockScreenVideo.isSupported {
                SectionNote("macOS plays the lock screen's video itself, as its own wallpaper. A desktop without a wallpaper from here shows a still of it. Apple doesn't officially support this, so a macOS update can stop it from working.")
            }
        }
    }

    private var desktopName: String {
        if !library.choices.displays.isEmpty || !library.choices.spaces.isEmpty { return "Different ones" }
        return library.item(library.choices.everywhere)?.name ?? "From System Settings"
    }

    // MARK: Different ones

    private var perDesktop: some View {
        let screens = NSScreen.screens
        let spaces = Spaces.all()
        return Section {
            DisclosureGroup("A different one for each desktop") {
                if screens.count > 1 {
                    ForEach(screens, id: \.uuid) { screen in
                        exception(screen.localizedName, $library.choices.displays[screen.uuid])
                    }
                }
                if spaces.count > 1 {
                    ForEach(spaces, id: \.id) { space in
                        exception(name(of: space, screens), $library.choices.spaces[space.key])
                    }
                }
            }
        }
    }

    private func name(of space: DesktopSpace, _ screens: [NSScreen]) -> String {
        guard screens.count > 1, let screen = screens.first(where: { $0.uuid == space.display }) else { return "Desktop \(space.number)" }
        return "Desktop \(space.number) (\(screen.localizedName))"
    }

    private func exception(_ title: String, _ choice: Binding<String?>) -> some View {
        Picker(title, selection: choice) {
            Text("Same as the others").tag(String?.none)
            Text("From System Settings").tag(String?.some(WallpaperChoices.system))
            ForEach(library.items) { Text($0.name).tag(String?.some($0.id)) }
        }
    }


    @ViewBuilder private var chosen: some View {
        if lockScreen.video.isChosen {
            Label("On your lock screen", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            HStack {
                warning("macOS uses another wallpaper now. Click Lock Screen again, or choose this one under MacMod's in System Settings › Wallpaper.")
                Spacer()
                Button("Open…") { LockScreenVideo.openSystemSettings() }
            }
        }
    }
}

/// Tells the frame rate when you let go: each one needs its own copy of the video.
private struct RateSlider: View {
    let title: String
    let highest: Int
    let set: (Int) -> Void
    @State private var rate: Double

    init(title: String, rate: Int, highest: Int, set: @escaping (Int) -> Void) {
        self.title = title
        self.highest = highest
        self.set = set
        _rate = State(initialValue: Double(rate))
    }

    var body: some View {
        HStack {
            Text(title).frame(width: 80, alignment: .leading)
            Slider(value: $rate, in: Double(WallpaperItem.lowestRate)...Double(highest)) { Text("\(title) frame rate") } onEditingChanged: { editing in
                if !editing { set(Int(rate.rounded())) }
            }
            .labelsHidden()
            Text("\(Int(rate.rounded())) fps").monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
        }
    }
}

private struct WallpaperCard: View {
    let item: WallpaperItem
    let picture: URL
    let isSelected: Bool
    let isOnDesktop: Bool
    let isOnLockScreen: Bool
    let select: () -> Void
    let remove: (WallpaperItem) -> Void
    @State private var asks = false

    var body: some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay { if let image = NSImage(contentsOf: picture) { Image(nsImage: image).resizable().scaledToFill() } }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0)
                }
                .overlay(alignment: .bottomLeading) {
                    if item.isVideo { Image(systemName: "play.circle.fill").foregroundStyle(.white).shadow(radius: 2).padding(6) }
                }
                .overlay(alignment: .bottomTrailing) { badges }
                .contentShape(Rectangle())
                .onTapGesture(perform: select)
                .overlay(alignment: .topTrailing) {
                    Button { asks = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.5)) }
                        .buttonStyle(.plain)
                        .padding(6)
                        .accessibilityLabel("Remove \(item.name)")
                }
            Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Select", select)
        .confirmationDialog("Remove \(item.name)?", isPresented: $asks) {
            Button("Remove", role: .destructive) { remove(item) }
        } message: {
            Text("This removes MacMod's copy. Your own file stays where it is.")
        }
    }

    /// Where it is now.
    @ViewBuilder private var badges: some View {
        if isOnDesktop || isOnLockScreen {
            HStack(spacing: 4) {
                if isOnDesktop { Image(systemName: "desktopcomputer").accessibilityLabel("On the desktop") }
                if isOnLockScreen { Image(systemName: "lock.fill").accessibilityLabel("On the lock screen") }
            }
            .font(.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(6)
        }
    }
}
