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
            let entry = ModMenu.item(item.name, target: self, action: #selector(choose(_:)))
            entry.representedObject = item.id
            entry.state = library.choices.everywhere == item.id ? .on : .off
            submenu.addItem(entry)
        }
        let parent = NSMenuItem(title: "Desktop Wallpaper", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        menu.addItem(parent)
    }

    @objc private func togglePause() { engine.pausedByHand.toggle() }
    @objc private func choose(_ sender: NSMenuItem) { library.choices.everywhere = sender.representedObject as? String }

    func makeSettingsController() -> NSViewController {
        NSHostingController(rootView: WallpaperSettingsView(library: library, engine: engine, lockScreen: lockScreen))
    }
}

/// Keeps the lock screen's video in line with the choice. Converting takes a while, so it reports how far it is.
@MainActor
final class LockScreen: ObservableObject {
    let library: WallpaperLibrary
    let video: LockScreenVideo
    @Published private(set) var progress: Double?
    @Published private(set) var problem: String?
    /// The video that's in macOS's catalog now.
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
        if let item = library.item(installed) { video.refresh(name: item.name) }
        sync()
    }

    func sync() {
        guard isOn, progress == nil, library.choices.lockScreen != installed else { return }
        problem = nil
        guard let item = library.item(library.choices.lockScreen) else {
            video.remove()
            installed = nil
            return
        }
        progress = 0
        Task {
            do {
                try await video.install(library.original(of: item), name: item.name) { [weak self] done in
                    Task { @MainActor in if self?.progress != nil { self?.progress = done } }
                }
                installed = item.id
                progress = nil
            } catch {
                progress = nil
                problem = error.localizedDescription
                if library.choices.lockScreen == item.id { library.choices.lockScreen = installed }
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
                SectionNote("Add videos or pictures here, or drop them on this list. MacMod's keeps its own copies, with a light one of each video for the desktop. Videos play without sound.")
            }

            desktops
            lock

            Section {
                Toggle("Pause on battery", isOn: $library.pauseOnBattery)
                if let paused = engine.paused { Label(paused.label, systemImage: "pause.circle").foregroundStyle(.secondary) }
            } header: {
                Text("Power")
            } footer: {
                SectionNote("Videos on the desktop always pause when windows cover them, when the screen is off, in Low Power Mode and when your Mac gets hot.")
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
                ForEach(library.items) { WallpaperCard(item: $0, picture: library.thumbnail(of: $0), remove: library.remove) }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Desktop

    @ViewBuilder private var desktops: some View {
        let screens = NSScreen.screens
        let spaces = Spaces.all()
        Section {
            Picker("All desktops", selection: $library.choices.everywhere) {
                Text("From System Settings").tag(String?.none)
                choices
            }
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
        } header: {
            Text("Desktop")
        } footer: {
            SectionNote(spaces.count > 1
                ? "Desktops have the numbers they have in Mission Control."
                : "Add more desktops in Mission Control to give each one its own wallpaper.")
        }
    }

    private func name(of space: DesktopSpace, _ screens: [NSScreen]) -> String {
        guard screens.count > 1, let screen = screens.first(where: { $0.uuid == space.display }) else { return "Desktop \(space.number)" }
        return "Desktop \(space.number) (\(screen.localizedName))"
    }

    private func exception(_ title: String, _ choice: Binding<String?>) -> some View {
        Picker(title, selection: choice) {
            Text("Same as above").tag(String?.none)
            Text("From System Settings").tag(String?.some(WallpaperChoices.system))
            choices
        }
    }

    private var choices: some View {
        ForEach(library.items) { Text($0.name).tag(String?.some($0.id)) }
    }

    // MARK: Lock screen

    @ViewBuilder private var lock: some View {
        Section {
            if LockScreenVideo.isSupported {
                Picker("Video", selection: $library.choices.lockScreen) {
                    Text("From System Settings").tag(String?.none)
                    ForEach(library.items.filter(\.isVideo)) { Text($0.name).tag(String?.some($0.id)) }
                }
                .disabled(lockScreen.progress != nil)
                if let progress = lockScreen.progress {
                    ProgressView(value: progress) { Text("Preparing the lock screen…") }
                } else if let problem = lockScreen.problem {
                    warning(problem)
                } else if library.choices.lockScreen != nil {
                    TimelineView(.periodic(from: .now, by: 2)) { _ in chosen }
                }
            } else {
                Text("A video on the lock screen needs macOS 27 or later.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Lock screen")
        } footer: {
            if LockScreenVideo.isSupported {
                SectionNote("macOS plays this video itself, as one of its own moving wallpapers, so it's also what you see on a desktop set to “From System Settings”. Apple doesn't officially support this, so a macOS update can stop it from working.")
            }
        }
    }

    @ViewBuilder private var chosen: some View {
        if lockScreen.video.isChosen {
            Label("On your lock screen", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            HStack {
                warning("One more step: choose it under MacMod's in System Settings › Wallpaper. You only do this once.")
                Spacer()
                Button("Open…") { LockScreenVideo.openSystemSettings() }
            }
        }
    }
}

private struct WallpaperCard: View {
    let item: WallpaperItem
    let picture: URL
    let remove: (WallpaperItem) -> Void
    @State private var asks = false

    var body: some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay { if let image = NSImage(contentsOf: picture) { Image(nsImage: image).resizable().scaledToFill() } }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    if item.isVideo { Image(systemName: "play.circle.fill").foregroundStyle(.white).shadow(radius: 2).padding(6) }
                }
                .overlay(alignment: .topTrailing) {
                    Button { asks = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.5)) }
                        .buttonStyle(.plain)
                        .padding(6)
                        .accessibilityLabel("Remove \(item.name)")
                }
            Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .confirmationDialog("Remove \(item.name)?", isPresented: $asks) {
            Button("Remove", role: .destructive) { remove(item) }
        } message: {
            Text("This removes MacMod's copy. Your own file stays where it is.")
        }
    }
}
