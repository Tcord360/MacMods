// The videos and pictures you added, and which one goes where.
//
// Everything is copied into MacMod's own folder, so a wallpaper keeps working when the original
// moves, and macOS doesn't ask for access to Downloads or Desktop at every start.

import AppKit
import AVFoundation
import UniformTypeIdentifiers

struct WallpaperItem: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var isVideo: Bool
    /// The original's file name in the item's folder.
    var original: String
    /// The original's frames a second. Not there yet for wallpapers from before this was kept.
    var rate: Double?
    /// The frames a second you set, for the desktop and for the lock screen.
    var desktopRate: Int?
    var lockRate: Int?

    /// Fewer than this looks broken rather than calm.
    static let lowestRate = 10
    static let usualRate = 30

    var highestRate: Int { max(1, Int((rate ?? Double(Self.usualRate)).rounded())) }
    var rateOnDesktop: Int { min(desktopRate ?? Self.usualRate, highestRate) }
    var rateOnLockScreen: Int { min(lockRate ?? Self.usualRate, highestRate) }
}

/// Which wallpaper goes where. A Space wins over its display, and a display over the default.
struct WallpaperChoices: Codable, Equatable {
    /// Stands for the wallpaper from System Settings, where something else would apply otherwise.
    static let system = "system"

    var everywhere: String?
    var displays: [String: String] = [:]
    var spaces: [String: String] = [:]
    var lockScreen: String?

    func item(display: String, space: String?) -> String? {
        let choice = space.flatMap { spaces[$0] } ?? displays[display] ?? everywhere
        return choice == Self.system ? nil : choice
    }

    /// Every desktop, also the ones that had their own.
    mutating func setDesktop(_ id: String?) {
        everywhere = id
        displays = [:]
        spaces = [:]
    }

    var hasDesktop: Bool { ([everywhere] + displays.values.map { $0 } + spaces.values.map { $0 }).contains { $0 != nil && $0 != Self.system } }
    func isOnDesktop(_ id: String) -> Bool { everywhere == id || displays.values.contains(id) || spaces.values.contains(id) }

    mutating func forget(_ id: String) {
        if everywhere == id { everywhere = nil }
        displays = displays.filter { $0.value != id }
        spaces = spaces.filter { $0.value != id }
        if lockScreen == id { lockScreen = nil }
    }
}

@MainActor
final class WallpaperLibrary: ObservableObject {
    nonisolated static let suite = "com.tcord360.macmods.wallpaper"
    static let types: [UTType] = [.movie, .image]

    @Published private(set) var items: [WallpaperItem] = []
    @Published var choices = WallpaperChoices() { didSet { if choices != oldValue { save(); onChange?() } } }
    /// On battery, videos pause below this percentage. 0 is never, 100 always.
    @Published var pauseBelow = 20 { didSet { if pauseBelow != oldValue { save(); onChange?() } } }
    /// What's being added right now, from 0 to 1.
    @Published private(set) var adding: (name: String, progress: Double)?
    /// The video that gets a new copy for another frame rate.
    @Published private(set) var preparing: (id: String, progress: Double)?
    @Published var problem: String?
    /// The one the buttons in Settings are about.
    @Published var selected: String?

    var onChange: (() -> Void)?

    let folder: URL
    private let store: UserDefaults

    init(folder: URL? = nil, suite: String = WallpaperLibrary.suite) {
        self.folder = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMod's/Wallpapers", isDirectory: true)
        store = UserDefaults(suiteName: suite) ?? .standard
        if let data = store.data(forKey: "items") { items = (try? JSONDecoder().decode([WallpaperItem].self, from: data)) ?? [] }
        if let data = store.data(forKey: "choices"), let saved = try? JSONDecoder().decode(WallpaperChoices.self, from: data) {
            choices = saved
        }
        // Before, it was always or never.
        pauseBelow = store.object(forKey: "pauseBelow") as? Int ?? (store.object(forKey: "pauseOnBattery") as? Bool == false ? 0 : 20)
        Task { await readMissingRates() }
    }

    private func readMissingRates() async {
        for item in items where item.isVideo && item.rate == nil {
            guard let rate = await Self.rate(of: original(of: item)), let index = items.firstIndex(where: { $0.id == item.id }) else { continue }
            items[index].rate = rate
            save()
        }
    }

    nonisolated private static func rate(of video: URL) async -> Double? {
        guard let track = try? await AVURLAsset(url: video).loadTracks(withMediaType: .video).first,
              let rate = try? await track.load(.nominalFrameRate), rate > 0 else { return nil }
        return Double(rate)
    }

    private func save() {
        store.set(try? JSONEncoder().encode(items), forKey: "items")
        store.set(try? JSONEncoder().encode(choices), forKey: "choices")
        store.set(pauseBelow, forKey: "pauseBelow")
    }

    func item(_ id: String?) -> WallpaperItem? { id.flatMap { id in items.first { $0.id == id } } }

    private func folder(of id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }
    func original(of item: WallpaperItem) -> URL { folder(of: item.id).appendingPathComponent(item.original) }
    func thumbnail(of item: WallpaperItem) -> URL { folder(of: item.id).appendingPathComponent("thumbnail.jpg") }

    /// The light copy of a video, at the frame rate you set.
    private func lightCopy(of item: WallpaperItem) -> URL {
        folder(of: item.id).appendingPathComponent(item.desktopRate.map { "desktop-\($0).mov" } ?? "desktop.mov")
    }

    private func lightCopies(of item: WallpaperItem) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder(of: item.id), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("desktop") }
    }

    /// What the desktop shows: the light copy of a video, or the picture itself. While a copy for
    /// another frame rate is made, that's the one from before.
    func desktopFile(of item: WallpaperItem) -> URL {
        guard item.isVideo else { return original(of: item) }
        let wanted = lightCopy(of: item)
        return FileManager.default.fileExists(atPath: wanted.path) ? wanted : lightCopies(of: item).first ?? original(of: item)
    }

    // MARK: Frame rates

    func setRate(_ rate: Int, of id: String, on place: Place) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let rate = min(max(rate, WallpaperItem.lowestRate), items[index].highestRate)
        if place != .lockScreen { items[index].desktopRate = rate }
        if place != .desktop { items[index].lockRate = rate }
        save()
        onChange?()
        if place != .lockScreen { prepareCopies() }
    }

    private var missingCopy: WallpaperItem? {
        items.first { $0.isVideo && $0.desktopRate != nil && !FileManager.default.fileExists(atPath: lightCopy(of: $0).path) }
    }

    /// Makes the copies that are missing. A copy with fewer frames saves more than skipping frames
    /// while playing: the video chip has less to decode.
    private func prepareCopies() {
        guard preparing == nil, let first = missingCopy else { return }
        preparing = (first.id, 0)
        Task {
            while let item = missingCopy {
                preparing = (item.id, 0)
                let output = lightCopy(of: item), new = folder(of: item.id).appendingPathComponent("new.mov")
                do {
                    try await VideoEncoder.encode(original(of: item), to: new, for: .desktop(longEdge: VideoEncoder.screenEdge, rate: item.rateOnDesktop)) { [weak self] done in
                        Task { @MainActor in if self?.preparing != nil { self?.preparing = (item.id, done) } }
                    }
                    try FileManager.default.moveItem(at: new, to: output)
                } catch {
                    guard let index = items.firstIndex(where: { $0.id == item.id }) else { continue }   // removed meanwhile
                    problem = "The frame rate of \(item.name) couldn't be changed: \(error.localizedDescription)"
                    // Back to the copy that's there.
                    items[index].desktopRate = lightCopies(of: item).first.flatMap { Int($0.deletingPathExtension().lastPathComponent.dropFirst("desktop-".count)) }
                    save()
                    break
                }
                onChange?()   // the desktop takes the new copy
                if let now = self.item(item.id) {
                    for old in lightCopies(of: now) where old.lastPathComponent != desktopFile(of: now).lastPathComponent { try? FileManager.default.removeItem(at: old) }
                }
            }
            preparing = nil
        }
    }

    // MARK: Adding and removing

    /// Adds files one after the other. The last one is selected, to say where it goes.
    func add(_ urls: [URL]) async {
        guard adding == nil else { return }
        problem = nil
        for url in urls {
            adding = (url.deletingPathExtension().lastPathComponent, 0)
            do {
                let item = try await copyIn(url)
                items.append(item)
                save()
                selected = item.id
            } catch {
                problem = "\(url.lastPathComponent) couldn't be added: \(error.localizedDescription)"
            }
        }
        adding = nil
    }

    private func copyIn(_ url: URL) async throws -> WallpaperItem {
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        let isVideo = type.conforms(to: .movie)
        guard isVideo || type.conforms(to: .image) else { throw WallpaperError.wrongType }

        let id = UUID().uuidString
        let place = folder(of: id)
        var item = WallpaperItem(id: id, name: url.deletingPathExtension().lastPathComponent, isVideo: isVideo,
                                 original: "original.\(url.pathExtension.lowercased())")
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let copy = original(of: item)
            // On the same disk this is a clone, which takes no extra space.
            try await Task.detached { try FileManager.default.copyItem(at: url, to: copy) }.value
            try await Self.makeThumbnail(of: copy, isVideo: isVideo, at: thumbnail(of: item))
            if isVideo {
                item.rate = await Self.rate(of: copy)
                try await makeLight(copy, name: item.name, at: lightCopy(of: item), rate: item.rateOnDesktop)
            }
            return item
        } catch {
            try? FileManager.default.removeItem(at: place)
            throw error
        }
    }

    /// A copy that costs little to play: made for this Mac's video chip, no larger than the
    /// biggest screen and with the frame rate that's set, usually 30.
    private func makeLight(_ video: URL, name: String, at output: URL, rate: Int) async throws {
        do {
            try await VideoEncoder.encode(video, to: output, for: .desktop(longEdge: VideoEncoder.screenEdge, rate: rate)) { [weak self] done in
                Task { @MainActor in if self?.adding != nil { self?.adding = (name, done) } }
            }
        } catch {
            // The original plays as well, it only takes more power.
            NSLog("MacMod's: no light copy of a wallpaper: \(error)")
            try? FileManager.default.removeItem(at: output)
            guard try await AVURLAsset(url: video).load(.isPlayable) else { throw error }
        }
    }

    func remove(_ item: WallpaperItem) {
        items.removeAll { $0.id == item.id }
        if selected == item.id { selected = nil }
        choices.forget(item.id)
        save()
        onChange?()
        try? FileManager.default.removeItem(at: folder(of: item.id))
    }

    nonisolated static func makeThumbnail(of file: URL, isVideo: Bool, at output: URL, edge: Int = 640) async throws {
        let image: CGImage
        if isVideo {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: edge, height: edge)
            image = try await generator.image(at: .zero).image
        } else {
            guard let small = picture(file, edge: edge) else { throw WallpaperError.unreadable }
            image = small
        }
        let png = output.pathExtension == "png"
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: png ? .png : .jpeg, properties: [:]) else {
            throw WallpaperError.unreadable
        }
        try data.write(to: output, options: .atomic)
    }

    /// A picture at the size it's needed.
    nonisolated static func picture(_ file: URL, edge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
        ] as CFDictionary)
    }
}

enum WallpaperError: LocalizedError {
    case wrongType, unreadable, noVideo, read(String), write(String), needsNewerMac, noCatalog, unknownCatalog

    var errorDescription: String? {
        switch self {
        case .wrongType: return "it isn't a video or a picture."
        case .unreadable: return "macOS can't read it."
        case .noVideo: return "there's no video in it."
        case .read(let why): return "reading the video failed (\(why))."
        case .write(let why): return "converting the video failed (\(why))."
        case .needsNewerMac: return "A video on the lock screen needs macOS 27 or later."
        case .noCatalog: return "MacMod's can't find macOS's own moving wallpapers, so your video can't join them. Nothing was changed."
        case .unknownCatalog: return "This version of macOS keeps its moving wallpapers in a way MacMod's doesn't know. Nothing was changed."
        }
    }
}
