// Clicking an update in Settings › General shows what's new in it.
// GitHub's answers are made up here, so the test doesn't depend on its request limit.

import AppKit
import SwiftUI

MainActor.assumeIsolated {
    typealias Entry = ReleaseNotes.Entry

    // From commit messages to entries.
    let squashed = "Add Live Wallpapers (#11)\n\n* Add Live Wallpapers: videos per display\n\nCo-Authored-By: Someone <a@b.c>\n\n* Probe: show the pictures"
    Test.check("a squashed pull request is its title", ReleaseNotesLoader.entry(from: squashed) == Entry(title: "Add Live Wallpapers"))
    Test.check("a merged pull request is its title",
               ReleaseNotesLoader.entry(from: "Merge pull request #5 from x/y\n\nReorder and hide modules")
                   == Entry(title: "Reorder and hide modules"))
    Test.check("the first paragraph comes along, without line breaks or trailers",
               ReleaseNotesLoader.entry(from: "Add Drive: sign in yourself\n\nGoogle answers\nno.\n\nMore.\n\nCo-Authored-By: x")
                   == Entry(title: "Add Drive: sign in yourself", detail: "Google answers no."))
    Test.check("trailers alone are no text",
               ReleaseNotesLoader.entry(from: "Clearer steps\n\nClaude-Session: https://x\n\nCo-authored-by: x") == Entry(title: "Clearer steps"))
    for title in ["TEMP: show pictures", "Drop the temporary picture step [skip ci]", "Dropdown test: spell out a type",
                  "Fix build: no such thing on macOS", "Build on GitHub's Intel Macs, which have a shorter queue"] {
        Test.check("left out: \(title)", ReleaseNotesLoader.entry(from: title) == nil)
    }

    // Which commits are new.
    let messages = [
        "h": "Add Live Wallpapers (#11)\n\nYour own videos or pictures as wallpaper, with a different one\nper display and per desktop.",
        "g": "TEMP: show pictures",
        "f": "Merge pull request #5 from x/y\n\nA click on a notification no longer opens Settings",
        "side": "Inside the pull request",
        "e": "Dropdown: groups with their own submenu (#7)",
        "d": "Installed already",
    ]
    func sha(_ name: String) -> String { name.utf8.map { String(format: "%02x", $0) }.joined().padding(toLength: 40, withPad: "0", startingAt: 0) }
    func commit(_ name: String, _ parents: [String], _ minute: Int) -> [String: Any] {
        ["sha": sha(name), "parents": parents.map { ["sha": sha($0)] },
         "commit": ["message": messages[name]!, "committer": ["date": "2026-12-22T10:\(minute):00Z"]]]
    }
    let history = [commit("h", ["g"], 50), commit("g", ["f"], 40), commit("f", ["e", "side"], 35), commit("side", ["d"], 30),
                   commit("e", ["d"], 20), commit("d", [], 10)]
    func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
    let loader = ReleaseNotesLoader { path in
        if path.contains("/releases/tags/") { return json(["body": "Built from \(sha("h").prefix(7)). Open it."]) }
        if path.contains("/actions/runs") {
            func run(_ number: Int, _ name: String, _ file: String) -> [String: Any] {
                ["run_number": number, "head_sha": sha(name), "path": ".github/workflows/\(file).yml"]
            }
            return json(["workflow_runs": [run(83, "h", "build"), run(68, "g", "modules"), run(68, "d", "build")]])
        }
        if path.contains("path=Modules/Shared") { return json([history[4]]) }
        if path.contains("path=Modules/FinderCut") { return json([history[0], history[5]]) }
        return json(history)
    }
    @MainActor func load(_ item: UpdateItem) -> ReleaseNotes? {
        var result: ReleaseNotes?
        var done = false
        Task { @MainActor in
            do { result = try await loader.notes(for: item) } catch { print("load failed: \(error)") }
            done = true
        }
        _ = Test.wait(upTo: 5) { done }
        return result
    }
    func host(from build: Int?) -> UpdateItem {
        UpdateItem(kind: .host(HostRelease(version: "1.0.83", build: 83)), title: "MacMod's",
                   fromVersion: build.map { "1.0.\($0)" }, toVersion: "1.0.83", fromBuild: build)
    }
    let notes = load(host(from: 68))
    Test.check("new features since the installed build", notes?.features.map(\.title) == ["Add Live Wallpapers"], "\(String(describing: notes))")
    Test.check("changes since the installed build, a pull request once",
               notes?.changes.map(\.title) == ["A click on a notification no longer opens Settings", "Dropdown: groups with their own submenu"])
    Test.check("they're known to be new", notes?.sinceInstalled == true)
    let unknown = load(host(from: 5))
    Test.check("an unknown installed build gives the latest changes", unknown?.sinceInstalled == false && unknown?.changes.count == 3)

    let finder = UpdateItem(kind: .module(ModuleRelease(id: "findercut", name: "Finder Cut & Paste", version: "1.0.3", build: 3,
                                                        api: MacModAPI.version, file: "FinderCut.macmod.zip")),
                            title: "Finder Cut & Paste", fromVersion: "1.0.1", toVersion: "1.0.3", fromBuild: 1)
    let own = load(finder)
    Test.check("a tool in Modules lists the commits that touched it",
               own?.features.count == 1 && own?.changes.map(\.title) == ["Dropdown: groups with their own submenu"], "\(String(describing: own))")

    // Checking asks for everything at once.
    let checker = AppUpdater()
    checker.notesLoader = loader
    var asked = 0
    checker.get = { @MainActor request in
        asked += 1
        try await Task.sleep(for: .seconds(0.4))
        let url = request.url!
        let source = ModuleSource.all.first { url.absoluteString.hasPrefix($0.releaseBase) }
        let body: [String: Any] = source.map {
            ["id": $0.toolID, "name": $0.name, "version": "1.0.3", "build": 3, "api": MacModAPI.version, "file": "x.macmod.zip"]
        } ?? ["version": "1.0.0", "build": 0]
        return (json(body), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    let started = Date()
    var finished = 0
    for _ in 0..<2 { Task { @MainActor in await checker.check(); finished += 1 } }
    _ = Test.wait(upTo: 15) { finished == 2 }
    let took = Date().timeIntervalSince(started)
    Test.check("a check takes about as long as one answer", finished == 2 && took < 2, String(format: "%.1f s", took))
    Test.check("two checks at once ask only once", asked == ModuleSource.all.count + 1, "\(asked)")
    Test.check("updates stay in menu order", checker.items.map(\.id) == ModuleSource.all.map(\.toolID), "\(checker.items.map(\.id))")

    // A download that's briefly gone, because a new build is replacing it.
    @MainActor func download(goneFor misses: Int) -> (file: URL?, error: String?, tries: Int) {
        let downloader = AppUpdater()
        downloader.downloadPauses = [0.05, 0.05, 0.05]
        var tries = 0
        var addresses: Set<URL> = []
        downloader.getFile = { @MainActor request in
            tries += 1
            Test.check("each try has its own address", addresses.insert(request.url!).inserted)
            let code = tries > misses ? 200 : 404
            return (URL(fileURLWithPath: "/tmp/x.zip"), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        var file: URL?
        var problem: String?
        var done = false
        Task { @MainActor in
            do { file = try await downloader.download("https://example.com/x.zip", name: "Tool download") } catch { problem = error.localizedDescription }
            done = true
        }
        _ = Test.wait(upTo: 5) { done }
        return (file, problem, tries)
    }
    let late = download(goneFor: 2)
    Test.check("a download that's briefly gone is tried again", late.file != nil && late.tries == 3, "\(late)")
    let gone = download(goneFor: 99)
    Test.check("a download that stays away fails in the end", gone.file == nil && gone.error != nil && gone.tries == 4, "\(gone)")

    // One tool's update fails.
    let installer = AppUpdater()
    var installed: [String] = []
    installer.installTool = { @MainActor module in
        if module.id == "trackpad" { throw AppUpdateError("No Trackpad Edges.") }
        installed.append(module.id)
    }
    func tool(_ id: String) -> UpdateItem {
        UpdateItem(kind: .module(ModuleRelease(id: id, name: id, version: "1.0.2", build: 2, api: MacModAPI.version, file: "x.macmod.zip")),
                   title: id, fromVersion: "1.0.1", toVersion: "1.0.2", fromBuild: 1)
    }
    installer.offer([tool("trackpad"), tool("findercut")])
    var installerDone = false
    Task { @MainActor in await installer.install(); installerDone = true }
    _ = Test.wait(upTo: 10) { installerDone }
    var failure = ""
    if case .failed(let message) = installer.state { failure = message }
    Test.check("a tool that fails doesn't hold up the others", installed == ["findercut"] && installer.needsRestart, "\(installed)")
    Test.check("the failure is still told", failure.contains("No Trackpad Edges."), failure)

    // Click an update.
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.finishLaunching()
    @MainActor func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let event = app.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.02)), inMode: .default, dequeue: true) {
                app.sendEvent(event)
            }
        }
    }
    let updater = AppUpdater()
    updater.notesLoader = loader
    updater.offer([host(from: 68), finder])
    let window = NSWindow(contentViewController: NSHostingController(rootView: UpdateHeader(updater: updater).padding(.horizontal, 20).frame(width: 500)))
    window.setFrameOrigin(NSPoint(x: 250, y: 500))
    app.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    pump(1)
    Test.screenshot("updates")

    @MainActor func click(row: CGFloat, x: CGFloat) {
        let content = window.contentRect(forFrameRect: window.frame)
        // Padding, icon and spacing above the first row.
        let y = NSScreen.screens[0].frame.height - content.maxY + 4 + 56 + 12 + (row + 0.5) * UpdateRow.height
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: content.minX + x, y: y),
                    mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        pump(1.5)
    }
    @MainActor func popup() -> NSWindow? {
        app.windows.first { $0.isVisible && $0 !== window && String(describing: type(of: $0)).contains("Popover") }
    }
    Test.check("no popup yet", popup() == nil)
    click(row: 0, x: 60)
    Test.check("clicking an update opens its popup", updater.showing == "host" && popup() != nil, "\(app.windows)")
    Test.check("nothing gets installed", updater.state == .available)
    Test.screenshot("whats-new")
    updater.showing = nil
    pump(1)
    click(row: 1, x: 300)   // the empty part of the row counts too
    Test.check("each update has its own", updater.showing == "findercut" && popup() != nil)
    Test.screenshot("whats-new-tool")
    Test.finish()
}
