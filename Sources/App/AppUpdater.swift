// One update button for MacMod's and every tool.
//
// MacMod's itself comes from the "latest" release of Tcord360/MacMods. Each tool's plug-in
// comes from the "macmod" release of that tool's own repository (macscr, MacMin, MacWod,
// DroidDrop), so a new macscr can be installed without a new MacMod's. Update installs
// whatever is newer, then restarts. Settings live outside the app and the plug-ins
// (UserDefaults, Application Support), so they're kept; a backup is made first anyway.

import Cocoa

struct HostRelease: Decodable, Equatable {
    let version: String
    let build: Int
}

struct ModuleRelease: Decodable, Equatable {
    let id: String
    let name: String
    let version: String
    let build: Int
    let api: Int
    let file: String
}

/// One thing the update button would install.
struct UpdateItem: Identifiable, Equatable {
    enum Kind: Equatable { case host(HostRelease), module(ModuleRelease) }
    let kind: Kind
    let title: String
    let fromVersion: String?
    let toVersion: String
    /// The installed build; nil when it isn't installed or was built by hand.
    let fromBuild: Int?
    var id: String {
        switch kind {
        case .host: return "host"
        case .module(let m): return m.id
        }
    }

    var summary: String {
        if let fromVersion { return "\(title) \(fromVersion) → \(toVersion)" }
        return "\(title) \(toVersion) (new)"
    }

    // Where the update was published, for its release notes.
    var toBuild: Int {
        switch kind {
        case .host(let h): return h.build
        case .module(let m): return m.build
        }
    }
    private var source: ModuleSource? {
        if case .module(let m) = kind { return ModuleSource.source(m.id) } else { return nil }
    }
    var repo: String { source?.repo ?? AppUpdater.hostRepo }
    var releaseTag: String { source?.release ?? "latest" }
    /// The folder in Modules, for a tool that lives in MacMod's own repository.
    var folder: String? {
        guard case .module(let m) = kind, repo == AppUpdater.hostRepo else { return nil }
        return m.file.replacingOccurrences(of: ".macmod.zip", with: "")
    }
}

@MainActor
final class AppUpdater: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case working(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var items: [UpdateItem] = []
    /// Tools whose plug-in couldn't be checked (offline, or not published yet).
    @Published private(set) var checkProblems: [String] = []

    /// The update whose "what's new" popup is open in Settings › General.
    @Published var showing: UpdateItem.ID?

    nonisolated static let hostRepo = "Tcord360/MacMods"
    private let hostBase = "https://github.com/\(hostRepo)/releases/download/latest/"

    var notesLoader = ReleaseNotesLoader()
    /// Kept while the app runs, so opening a popup again doesn't ask GitHub again.
    private var loadedNotes: [String: ReleaseNotes] = [:]

    let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    let currentBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0

    /// Installed build of each tool (0 = not installed). Set by AppController.
    var installedModule: @MainActor (String) -> (build: Int, version: String)? = { _ in nil }

    var isBusy: Bool {
        switch state {
        case .checking, .working: return true
        default: return false
        }
    }

    /// Some updates are in place, but another one failed, so MacMod's didn't restart by itself.
    private(set) var needsRestart = false

    var summary: String {
        items.map(\.summary).joined(separator: "\n")
    }

    func releaseNotes(for item: UpdateItem) async throws -> ReleaseNotes {
        let key = "\(item.id) \(item.toBuild)"
        if let notes = loadedNotes[key] { return notes }
        let notes = try await notesLoader.notes(for: item)
        loadedNotes[key] = notes
        return notes
    }

    /// Lists these updates, ready to install.
    func offer(_ found: [UpdateItem]) {
        items = found
        state = .available
    }

    /// Gets one of the small files that say which build is out.
    var get: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    private var checking: Task<Void, Never>?

    private func request(_ url: String, timeout: TimeInterval = 30) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = timeout
        return request
    }

    private func fetch<T: Decodable>(_ type: T.Type, _ url: String) async throws -> T {
        let (data, response) = try await get(request(url, timeout: 10))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw AppUpdateError("not published yet") }
        guard code == 200 else { throw AppUpdateError("GitHub replied \(code)") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Check

    /// Asks for everything at the same time, so it takes about as long as the slowest answer.
    /// Checking while a check is running waits for that one.
    func check() async {
        if let checking { return await checking.value }
        guard !isBusy else { return }
        let task = Task { await runCheck() }
        checking = task
        await task.value
        checking = nil
        loadNotesAhead()
    }

    private func runCheck() async {
        state = .checking
        async let hostAnswer = answer(HostRelease.self, hostBase + "version.json")
        let moduleAnswers = await withTaskGroup(of: (Int, Result<ModuleRelease, Error>).self) { group in
            for (i, source) in ModuleSource.all.enumerated() {
                group.addTask { (i, await self.answer(ModuleRelease.self, source.releaseBase + "module.json")) }
            }
            var answers: [Int: Result<ModuleRelease, Error>] = [:]
            for await (i, answer) in group { answers[i] = answer }
            return answers
        }

        var found: [UpdateItem] = []
        var problems: [String] = []
        var hostFailed: String?

        switch await hostAnswer {
        case .success(let host):
            if host.build > currentBuild {
                found.append(UpdateItem(kind: .host(host), title: "MacMod's", fromVersion: currentVersion, toVersion: host.version,
                                        fromBuild: currentBuild > 0 ? currentBuild : nil))
            }
        case .failure(let error):
            hostFailed = error.localizedDescription
        }

        for (i, source) in ModuleSource.all.enumerated() {
            switch moduleAnswers[i] {
            case .success(let module):
                guard module.id == source.toolID, module.api == MacModAPI.version else {
                    if module.api != MacModAPI.version { problems.append("\(source.name) needs a newer MacMod's") }
                    continue
                }
                let installed = installedModule(source.toolID)
                if module.build > (installed?.build ?? 0) {
                    found.append(UpdateItem(kind: .module(module), title: source.name,
                                            fromVersion: installed?.version, toVersion: module.version,
                                            fromBuild: installed.flatMap { $0.build > 0 ? $0.build : nil }))
                }
            case .failure(let error):
                problems.append("\(source.name): \(error.localizedDescription)")
            case nil:
                break
            }
        }

        items = found
        checkProblems = problems
        if !found.isEmpty {
            offer(found)
        } else if let hostFailed, problems.count == ModuleSource.all.count {
            state = .failed("Couldn't check for updates: \(hostFailed)")
        } else {
            state = .upToDate
        }
    }

    private func answer<T: Decodable>(_ type: T.Type, _ url: String) async -> Result<T, Error> {
        do { return .success(try await fetch(type, url)) } catch { return .failure(error) }
    }

    /// Gets the "what's new" lists before anyone asks, so their popups open filled in. Not for a
    /// long list of updates: GitHub allows 60 of these requests an hour.
    private func loadNotesAhead() {
        guard items.count <= 4 else { return }
        for item in items { Task { _ = try? await releaseNotes(for: item) } }
    }

    // MARK: Install

    /// Checks again first, so the newest releases get installed, not the ones an earlier check found.
    func updateNow() async {
        await check()
        if case .available = state { await install() }
    }

    /// Installs every available update (tools first, then MacMod's), then restarts. A tool that
    /// fails doesn't hold up the others.
    func install() async {
        guard !items.isEmpty else { return }
        let appURL = Bundle.main.bundleURL
        let hostItem = items.first { if case .host = $0.kind { return true }; return false }

        if hostItem != nil {
            if appURL.path.contains("/AppTranslocation/") {
                state = .failed("Move MacMod's to your Applications folder first, open it from there, then update.")
                return
            }
            guard FileManager.default.isWritableFile(atPath: appURL.deletingLastPathComponent().path) else {
                state = .failed("MacMod's can't write to \(appURL.deletingLastPathComponent().path). Move it to your Applications folder and try again.")
                return
            }
        }

        AppUpdater.backUpSettings()
        var problems: [String] = []
        needsRestart = false
        for item in items {
            guard case .module(let module) = item.kind else { continue }
            state = .working("Updating \(item.title)…")
            do {
                try await installTool(module)
                needsRestart = true
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        do {
            if let hostItem, case .host = hostItem.kind {
                state = .working("Updating MacMod's…")
                try await installHostAndRestart()   // quits the app
            } else if !problems.isEmpty {
                let rest = needsRestart ? "\n\nThe other updates are installed and start when MacMod's restarts." : ""
                state = .failed("Update failed: " + problems.joined(separator: " ") + rest)
            } else {
                state = .working("Restarting…")
                AppController.shared.restart()
            }
        } catch {
            state = .failed("Update failed: \(error.localizedDescription)")
        }
    }

    /// Gets one of the large files.
    var getFile: (URLRequest) async throws -> (URL, URLResponse) = { try await URLSession.shared.download(for: $0) }
    /// Seconds to wait before each next try of a download.
    var downloadPauses: [Double] = [2, 4, 8, 15]

    /// A release is gone for a few seconds while a new build replaces it, so a file that isn't
    /// there is tried again for a while.
    func download(_ url: String, name: String) async throws -> URL {
        var tries = 0
        while true {
            // GitHub can keep repeating an old "not found" for minutes, so every try has its own address.
            let (file, response) = try await getFile(request(url + "?try=\(UUID().uuidString)"))
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return file }
            guard code == 404 || code >= 500, tries < downloadPauses.count else {
                throw AppUpdateError("The \(name) from GitHub failed (\(code)). Try again in a minute.")
            }
            try await Task.sleep(for: .seconds(downloadPauses[tries]))
            tries += 1
        }
    }

    /// Puts one tool's update in place.
    lazy var installTool: (ModuleRelease) async throws -> Void = { [unowned self] in try await self.installModule($0) }

    private func installModule(_ module: ModuleRelease) async throws {
        guard let source = ModuleSource.source(module.id) else { return }
        let fm = FileManager.default
        let downloaded = try await download(source.releaseBase + module.file, name: "\(source.name) download")
        let work = fm.temporaryDirectory.appendingPathComponent("MacModsModule-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let zip = work.appendingPathComponent("module.zip")
        try fm.moveItem(at: downloaded, to: zip)
        try await AppUpdater.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])

        guard let newBundle = (try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil))
                .first(where: { $0.pathExtension == "macmod" }),
              let bundle = Bundle(url: newBundle),
              bundle.object(forInfoDictionaryKey: MacModAPI.toolIDKey) as? String == module.id,
              bundle.object(forInfoDictionaryKey: MacModAPI.infoKey) as? Int == MacModAPI.version
        else { throw AppUpdateError("The \(source.name) download doesn't look like a MacMod's plug-in.") }
        try await AppUpdater.run("/usr/bin/codesign", ["--verify", newBundle.path])
        try? await AppUpdater.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newBundle.path])

        // Swap it in. The running copy stays mapped in memory until the restart.
        let dir = ModuleLoader.downloadedDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(module.id).macmod")
        let old = dir.appendingPathComponent("\(module.id).macmod.old")
        try? fm.removeItem(at: old)
        if fm.fileExists(atPath: dest.path) { try fm.moveItem(at: dest, to: old) }
        do {
            try fm.moveItem(at: newBundle, to: dest)
            try? fm.removeItem(at: old)
        } catch {
            if fm.fileExists(atPath: old.path) { try? fm.moveItem(at: old, to: dest) }
            throw error
        }
    }

    private func installHostAndRestart() async throws {
        let appURL = Bundle.main.bundleURL
        let fm = FileManager.default
        let downloaded = try await download(hostBase + "MacMods-app.zip", name: "download")
        let work = fm.temporaryDirectory.appendingPathComponent("MacModsUpdate-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("update.zip")
        try fm.moveItem(at: downloaded, to: zip)
        try await AppUpdater.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])

        let newApp = work.appendingPathComponent("MacMod's.app")
        guard let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
              (info["CFBundleIdentifier"] as? String) == Bundle.main.bundleIdentifier
        else { throw AppUpdateError("The downloaded update doesn't look like MacMod's.") }
        try await AppUpdater.run("/usr/bin/codesign", ["--verify", "--deep", newApp.path])
        try? await AppUpdater.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

        // Waits for this copy to quit, swaps in the new one (restoring the old one if anything
        // fails), reopens the app and cleans up.
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        rm -rf "$2.old"
        if mv "$2" "$2.old" && /usr/bin/ditto "$3" "$2"; then
            rm -rf "$2.old"
        else
            rm -rf "$2"; mv "$2.old" "$2"
        fi
        /usr/bin/open "$2"
        rm -rf "$4"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "macmods-update", String(getpid()), appURL.path, newApp.path, work.path]
        try process.run()
        NSApp.terminate(nil)
    }

    // MARK: Helpers

    /// Copies every tool's preferences into ~/Library/Application Support/MacMod's/Backups before
    /// an update. Settings live outside the app, so an update never touches them; this is a spare.
    static func backUpSettings() {
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let backups = support.appendingPathComponent("MacMod's/Backups", isDirectory: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = backups.appendingPathComponent("before-update-\(stamp)", isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return }
        let domains = [Bundle.main.bundleIdentifier ?? "com.tcord360.macmods"] + ModuleSource.all.map { $0.oldAppID }
        for domain in domains {
            if let prefs = UserDefaults.standard.persistentDomain(forName: domain) {
                (prefs as NSDictionary).write(to: dir.appendingPathComponent("\(domain).plist"), atomically: true)
            }
        }
        // DroidDrop's paired phones and history. Its folder still has the app's old name.
        let droidDrop = support.appendingPathComponent("PhotoSync", isDirectory: true)
        for name in ["received.json", "devices.json", "linked-phones.json"] {
            let src = droidDrop.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) { try? fm.copyItem(at: src, to: dir.appendingPathComponent(name)) }
        }
        // Keep the five most recent backups.
        let all = (try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []
        for old in all.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(5) {
            try? fm.removeItem(at: old)
        }
    }

    nonisolated static func run(_ tool: String, _ arguments: [String]) async throws {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw AppUpdateError("\((tool as NSString).lastPathComponent) failed (code \(process.terminationStatus)).")
            }
        }.value
    }
}

struct AppUpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
