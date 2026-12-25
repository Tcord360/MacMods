// Your own video on the lock screen, as one of macOS's own moving wallpapers.
//
// Apps can't draw on the lock screen. macOS plays its own moving wallpapers there though, and reads
// which ones there are from a catalog in your Library folder. Two settings make it read another
// catalog: a copy of Apple's with your video added. Apple's catalog and the system stay as they are,
// and taking the video off removes the copy and both settings. Apple doesn't document any of this,
// so an update of macOS can end it.
//
// The way in was found by Loomwall (https://github.com/vasuag09/Loomwall), copyright (c) 2026
// Vasu Agrawal, MIT License: see LICENSE-Loomwall.txt.

import AppKit

@MainActor
final class LockScreenVideo {
    /// Always the same, so another video takes over without choosing it in System Settings again.
    static let assetID = "7C0D3A60-51D2-4E0B-9B7E-6D61636D6F64"
    static let categoryID = "7C0D3A60-51D2-4E0B-9B7E-6D61636D6F65"
    static let subcategoryID = "7C0D3A60-51D2-4E0B-9B7E-6D61636D6F66"
    private static let pathKey = "AerialManifestLocalPathOverride"
    private static let forceKey = "AerialManifestForceLocal"
    nonisolated static let sourceAttribute = "SourceURL"

    /// The tests change it, to see that part of Settings on an older macOS.
    static var isSupported = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

    /// macOS's own folder for wallpapers, in the user's Library.
    private let root: URL
    private let domain: String
    private let restartsAgent: Bool
    /// The catalog that comes with macOS, which it uses until it has downloaded a newer one.
    private let builtInCatalog: URL

    /// The tests use another folder and settings domain, and leave macOS's wallpaper service alone.
    init(root: URL? = nil, builtInCatalog: URL? = nil, domain: String = "com.apple.wallpaper.aerial", restartsAgent: Bool = true) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.apple.wallpaper", isDirectory: true)
        self.builtInCatalog = builtInCatalog ?? URL(fileURLWithPath:
            "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/entries.json")
        self.domain = domain
        self.restartsAgent = restartsAgent
    }

    private var downloadedCatalog: URL { root.appendingPathComponent("aerials/manifest/entries.json") }
    /// Not "custom", which Loomwall uses.
    private var ourCatalog: URL { root.appendingPathComponent("aerials/macmods/entries.json") }
    private var video: URL { root.appendingPathComponent("aerials/videos/\(Self.assetID).mov") }
    private var thumbnail: URL { root.appendingPathComponent("aerials/thumbnails/\(Self.assetID).png") }
    /// The same picture for the row the video is in. macOS looks for one of each.
    private var rowThumbnail: URL { root.appendingPathComponent("aerials/thumbnails/\(Self.subcategoryID).png") }

    var isInstalled: Bool { setting(Self.pathKey) as? String == ourCatalog.path && FileManager.default.fileExists(atPath: video.path) }

    /// Which wallpaper is chosen in System Settings, for every desktop.
    private var chosenWallpapers: URL { root.appendingPathComponent("Store/Index.plist") }
    /// What was chosen before the video, to put it back.
    private var earlierWallpapers: URL { root.appendingPathComponent("aerials/macmods/earlier.plist") }

    /// Whether the video is the wallpaper in System Settings, which is what puts it on the lock screen.
    var isChosen: Bool { isVideo(in: try? Data(contentsOf: chosenWallpapers)) }

    private func isVideo(in store: Data?) -> Bool { store?.range(of: Data(Self.assetID.utf8)) != nil }

    func install(_ original: URL, name: String, rate: Int, chooses: Bool = true, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        _ = try readAppleCatalog()   // before a long conversion
        let fm = FileManager.default
        for file in [video, thumbnail] { try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true) }
        let new = fm.temporaryDirectory.appendingPathComponent("macmods-lock-\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at: new) }
        try await VideoEncoder.encode(original, to: new, for: .lockScreen(longEdge: max(1920, VideoEncoder.screenEdge), rate: rate), progress: progress)
        try Task.checkCancellation()
        try await WallpaperLibrary.makeThumbnail(of: new, isVideo: true, at: thumbnail)
        try? fm.removeItem(at: video)
        try fm.moveItem(at: new, to: video)
        try? fm.removeItem(at: rowThumbnail)
        markAsDownloaded()
        try use(makeCatalog(name: name))
        // Another video under the same id is chosen already. And for another frame rate of the same
        // video, a wallpaper chosen in System Settings since stays.
        if isChosen || !chooses { restartAgent() } else { await choose() }
    }

    /// Chooses the video as the wallpaper, as a click in System Settings does. When macOS doesn't take
    /// it, everything is as it was, and choosing it by hand is left.
    func choose() async {
        let fm = FileManager.default
        let earlier = try? Data(contentsOf: chosenWallpapers)
        do {
            let new = try Self.choosing(in: earlier)
            if let earlier, !isVideo(in: earlier) { try earlier.write(to: earlierWallpapers, options: .atomic) }
            try fm.createDirectory(at: chosenWallpapers.deletingLastPathComponent(), withIntermediateDirectories: true)
            try new.write(to: chosenWallpapers, options: .atomic)
        } catch {
            NSLog("MacMod's: choosing the lock screen video: \(error)")
            restartAgent()
            return
        }
        restartAgent()
        guard restartsAgent else { return }
        // macOS writes the file again with what it made of it.
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        if !isChosen, let earlier {
            NSLog("MacMod's: macOS didn't take the lock screen video as wallpaper")
            try? earlier.write(to: chosenWallpapers, options: .atomic)
            restartAgent()
        }
    }

    /// The file with the chosen wallpapers, with the video on every desktop and so on the lock screen.
    static func choosing(in store: Data?) throws -> Data {
        var all: [String: Any] = [:]
        if let store {
            guard let read = try PropertyListSerialization.propertyList(from: store, format: nil) as? [String: Any] else {
                throw WallpaperError.unknownCatalog
            }
            all = read
        }
        let video: [String: Any] = [
            "Provider": "com.apple.wallpaper.choice.aerials",
            "Files": [Any](),
            "Configuration": try PropertyListSerialization.data(fromPropertyList: ["assetID": assetID], format: .binary, options: 0),
        ]
        let content: [String: Any] = ["Choices": [video], "Shuffle": "$null", "EncodedOptionValues": "$null"]
        // "Linked": the same for the desktop and the screen saver.
        let choice: [String: Any] = ["Type": "linked", "Linked": ["Content": content, "LastSet": Date(), "LastUse": Date()] as [String: Any]]
        all["AllSpacesAndDisplays"] = choice
        all["SystemDefault"] = choice
        all["Displays"] = [String: Any]()
        all["Spaces"] = [String: Any]()
        return try PropertyListSerialization.data(fromPropertyList: all, format: .binary, options: 0)
    }

    /// Takes the video off, and puts back the wallpaper from before it.
    func remove() {
        guard isInstalled || FileManager.default.fileExists(atPath: ourCatalog.path) else { return }
        // Someone else's catalog may have taken over since.
        if setting(Self.pathKey) as? String == ourCatalog.path {
            set(Self.pathKey, nil)
            set(Self.forceKey, nil)
        }
        if isChosen, let earlier = try? Data(contentsOf: earlierWallpapers) {
            try? earlier.write(to: chosenWallpapers, options: .atomic)
        }
        for file in [ourCatalog.deletingLastPathComponent(), video, thumbnail, rowThumbnail] { try? FileManager.default.removeItem(at: file) }
        restartAgent()
    }

    /// Takes over what Apple added to its catalog since. At every start.
    func refresh(name: String) {
        guard isInstalled else { return }
        markAsDownloaded()   // videos added before this was done
        do {
            let new = try makeCatalog(name: name)
            if new != (try? Data(contentsOf: ourCatalog)) {
                try use(new)
                restartAgent()
            }
        } catch { NSLog("MacMod's: lock screen catalog: \(error)") }
    }

    /// macOS notes on each file where it downloaded it, and downloads it again when the catalog has
    /// another address. Without the note, or without the row's picture, it tries that with ours too,
    /// at every start.
    private func markAsDownloaded() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: rowThumbnail.path) { try? fm.copyItem(at: thumbnail, to: rowThumbnail) }
        // The row's picture has the same address in the catalog as the video's.
        for (file, source) in [(video, video), (thumbnail, thumbnail), (rowThumbnail, thumbnail)] {
            let address = Data(source.absoluteString.utf8)
            let result = address.withUnsafeBytes { setxattr(file.path, Self.sourceAttribute, $0.baseAddress, $0.count, 0, 0) }
            if result != 0 { NSLog("MacMod's: lock screen video: no \(Self.sourceAttribute) on \(file.lastPathComponent), error \(errno)") }
        }
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!)
    }

    // MARK: The catalog

    private func readAppleCatalog() throws -> [String: Any] {
        guard let data = (try? Data(contentsOf: downloadedCatalog)) ?? (try? Data(contentsOf: builtInCatalog)) else { throw WallpaperError.noCatalog }
        guard let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              catalog["assets"] is [[String: Any]], catalog["categories"] is [[String: Any]] else { throw WallpaperError.unknownCatalog }
        return catalog
    }

    private func makeCatalog(name: String) throws -> Data {
        var catalog = try readAppleCatalog()
        var category: [String: Any] = [
            "id": Self.categoryID,
            "localizedNameKey": "MacMod's",
            "localizedDescriptionKey": "Your own video, from MacMod's.",
            "preferredOrder": -1,
            "previewImage": thumbnail.absoluteString,
            "representativeAssetID": Self.assetID,
        ]
        var subcategory = category
        subcategory["id"] = Self.subcategoryID
        subcategory["preferredOrder"] = 0
        category["subcategories"] = [subcategory]
        let asset: [String: Any] = [
            "id": Self.assetID,
            "accessibilityLabel": name,
            "localizedNameKey": name,
            "shotID": "MACMODS_LOCK",
            "categories": [Self.categoryID],
            "subcategories": [Self.subcategoryID],
            "includeInShuffle": false,
            "showInTopLevel": true,
            "preferredOrder": 0,
            "pointsOfInterest": [String: Any](),
            "previewImage": thumbnail.absoluteString,
            "url-4K-SDR-240FPS": video.absoluteString,
        ]
        catalog["assets"] = (catalog["assets"] as? [[String: Any]] ?? []) + [asset]
        catalog["categories"] = (catalog["categories"] as? [[String: Any]] ?? []) + [category]
        // Sorted, so the same catalog is the same data the next time.
        return try JSONSerialization.data(withJSONObject: catalog, options: [.withoutEscapingSlashes, .sortedKeys])
    }

    /// Points macOS at the catalog.
    private func use(_ catalog: Data) throws {
        try FileManager.default.createDirectory(at: ourCatalog.deletingLastPathComponent(), withIntermediateDirectories: true)
        try catalog.write(to: ourCatalog, options: .atomic)
        set(Self.pathKey, ourCatalog.path as CFString)
        set(Self.forceKey, kCFBooleanTrue)
    }

    func setting(_ key: String) -> Any? {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }

    private func set(_ key: String, _ value: CFPropertyList?) {
        CFPreferencesSetAppValue(key as CFString, value, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }

    /// macOS's wallpaper service reads the catalog when it starts. macOS starts it again by itself.
    private func restartAgent() {
        guard restartsAgent else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["WallpaperAgent", "WallpaperAerialsExtension"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
    }
}
