// One-click updates for MacMod's from the GitHub "latest" release: check, download, replace this
// copy of the app, relaunch. Settings live outside the app (UserDefaults), so they survive the swap.

import Cocoa

struct AppRemoteVersion: Decodable, Equatable {
    let version: String
    let build: Int
}

@MainActor
final class AppUpdater: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppRemoteVersion)
        case downloading
        case installing
        case failed(String)
    }

    @Published var state: State = .idle

    private let releaseBase = "https://github.com/Tcord360/MacMod-s/releases/download/latest/"

    let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    let currentBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0

    private func set(_ newState: State) async {
        state = newState
    }

    var availableVersion: AppRemoteVersion? {
        if case .available(let remote) = state { return remote }
        return nil
    }

    private func request(_ file: String) -> URLRequest {
        var request = URLRequest(url: URL(string: releaseBase + file)!)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 30
        return request
    }

    func check() async {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        await set(.checking)
        do {
            let (data, response) = try await URLSession.shared.data(for: request("version.json"))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw AppUpdateError("GitHub didn't return version information.")
            }
            let remote = try JSONDecoder().decode(AppRemoteVersion.self, from: data)
            await set(remote.build > currentBuild ? .available(remote) : .upToDate)
        } catch {
            await set(.failed("Couldn't check for updates: \(error.localizedDescription)"))
        }
    }

    func install() async {
        let appURL = Bundle.main.bundleURL
        let parent = appURL.deletingLastPathComponent()

        if appURL.path.contains("/AppTranslocation/") {
            await set(.failed("Move MacMod's to your Applications folder first, open it from there, then update."))
            return
        }
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            await set(.failed("MacMod's can't write to \(parent.path). Move it to your Applications folder and try again."))
            return
        }

        AppUpdater.backUpSettings()
        await set(.downloading)
        do {
            let (downloaded, response) = try await URLSession.shared.download(for: request("MacMods-app.zip"))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw AppUpdateError("The download from GitHub failed.")
            }

            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("MacModsUpdate-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent("update.zip")
            try FileManager.default.moveItem(at: downloaded, to: zip)

            await set(.installing)
            try await AppUpdater.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])

            let newApp = work.appendingPathComponent("MacMod's.app")
            guard let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
                  (info["CFBundleIdentifier"] as? String) == Bundle.main.bundleIdentifier
            else { throw AppUpdateError("The downloaded update doesn't look like MacMod's.") }

            try await AppUpdater.run("/usr/bin/codesign", ["--verify", "--deep", newApp.path])
            try? await AppUpdater.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

            // A small script waits for this copy to quit, swaps in the new one (restoring the old
            // one if anything fails), reopens the app and cleans up.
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
            process.arguments = ["-c", script, "macmods-update",
                                 String(getpid()), appURL.path, newApp.path, work.path]
            try process.run()
            NSApp.terminate(nil)
        } catch {
            await set(.failed("Update failed: \(error.localizedDescription)"))
        }
    }

    /// Copies every tool's preferences into ~/Library/Application Support/MacMod's/Backups before
    /// an update. Settings live outside the app, so an update never touches them; this is a spare.
    static func backUpSettings() {
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let backups = support.appendingPathComponent("MacMod's/Backups", isDirectory: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = backups.appendingPathComponent("before-update-\(stamp)", isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return }
        let domains = [Bundle.main.bundleIdentifier ?? "com.tcord360.macmods"] + ModDefaults.oldApps.map { $0.bundleID }
        for domain in domains {
            if let prefs = UserDefaults.standard.persistentDomain(forName: domain) {
                (prefs as NSDictionary).write(to: dir.appendingPathComponent("\(domain).plist"), atomically: true)
            }
        }
        // PhotoSync's paired phones and history.
        let photoSync = support.appendingPathComponent("PhotoSync", isDirectory: true)
        for name in ["received.json", "devices.json"] {
            let src = photoSync.appendingPathComponent(name)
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
