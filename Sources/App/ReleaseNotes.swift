// What's new in an update, for the popup you get by clicking it.
//
// The releases only say which commit they were built from, so the list comes from the commits
// between the installed build and the new one. It's fetched once per update, ahead of time when there
// are only a few: GitHub allows 60 of these requests an hour without an account.

import Foundation

struct ReleaseNotes: Equatable {
    struct Entry: Equatable {
        let title: String
        var detail: String?
    }

    var features: [Entry] = []
    var changes: [Entry] = []
    /// False when the installed build couldn't be placed, so these are just the newest changes.
    var sinceInstalled = true

    var isEmpty: Bool { features.isEmpty && changes.isEmpty }
}

struct ReleaseNotesLoader {
    /// Gets a path of GitHub's API, such as "repos/owner/name/commits".
    var get: (String) async throws -> Data = ReleaseNotesLoader.gitHub

    struct Commit: Decodable {
        struct Info: Decodable {
            struct Person: Decodable { let date: String }
            let message: String
            let committer: Person
        }
        struct Parent: Decodable { let sha: String }
        let sha: String
        let commit: Info
        let parents: [Parent]
    }

    private struct Release: Decodable { let body: String? }
    private struct Runs: Decodable {
        struct Run: Decodable {
            let run_number: Int
            let head_sha: String
            let path: String
        }
        let workflow_runs: [Run]
    }

    /// How many changes to show when it's unknown which ones are new.
    private static let recent = 8

    func notes(for item: UpdateItem) async throws -> ReleaseNotes {
        let release = try await fetch(Release.self, "repos/\(item.repo)/releases/tags/\(item.releaseTag)")
        guard let body = release.body, let match = body.firstMatch(of: #/[Bb]uilt from ([0-9a-f]{7,40})/#) else {
            throw AppUpdateError("This release doesn't say what it was built from.")
        }
        let built = String(match.1)
        let commits: [Commit]
        let known: Bool
        if let folder = item.folder {
            // A tool in MacMod's own repository is numbered by the commits that touched it.
            let own = try await fetch([Commit].self, "repos/\(item.repo)/commits?sha=\(built)&path=Modules/\(folder)&per_page=100")
            let shared = try await fetch([Commit].self, "repos/\(item.repo)/commits?sha=\(built)&path=Modules/Shared&per_page=100")
            let all = (own + shared.filter { s in !own.contains { $0.sha == s.sha } })
                .sorted { $0.commit.committer.date > $1.commit.committer.date }
            known = item.fromBuild != nil
            commits = Array(all.prefix(item.fromBuild.map { max(0, item.toBuild - $0) } ?? Self.recent))
        } else {
            // Everything else is numbered by the runs of the workflow that built it.
            var base: String?
            if let from = item.fromBuild {
                let runs = try await fetch(Runs.self, "repos/\(item.repo)/actions/runs?branch=main&per_page=100").workflow_runs
                let workflow = runs.first { $0.run_number == item.toBuild && $0.head_sha.hasPrefix(built) }?.path
                base = runs.first { $0.run_number == from && $0.path == workflow }?.head_sha
            }
            let all = try await fetch([Commit].self, "repos/\(item.repo)/commits?sha=\(built)&per_page=100")
            known = base != nil
            let main = Self.mainLine(all, until: base)
            commits = known ? main : Array(main.prefix(Self.recent))
        }
        var notes = Self.notes(from: commits.map(\.commit.message))
        notes.sinceInstalled = known
        return notes
    }

    /// Follows the main branch back from the newest commit, so a merged pull request counts once.
    static func mainLine(_ commits: [Commit], until base: String?) -> [Commit] {
        let bySHA = Dictionary(commits.map { ($0.sha, $0) }, uniquingKeysWith: { a, _ in a })
        var line: [Commit] = []
        var next = commits.first
        while let commit = next, commit.sha != base {
            line.append(commit)
            next = commit.parents.first.flatMap { bySHA[$0.sha] }
        }
        return line
    }

    // MARK: From commit messages to a list to read

    static func notes(from messages: [String]) -> ReleaseNotes {
        var notes = ReleaseNotes()
        for message in messages {
            guard let entry = entry(from: message) else { continue }
            if entry.title.contains(#/^(Add|New)\b/#) || entry.title.contains(": a MacMod's tool") {
                if !notes.features.contains(where: { $0.title == entry.title }) { notes.features.append(entry) }
            } else if !notes.changes.contains(where: { $0.title == entry.title }) {
                notes.changes.append(entry)
            }
        }
        return notes
    }

    /// Nil for a commit that changes nothing you'd notice in the app.
    static func entry(from message: String) -> ReleaseNotes.Entry? {
        var lines = message.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.first?.hasPrefix("Merge pull request") == true {   // the title is in the text below
            lines = Array(lines.dropFirst().drop { $0.isEmpty })
        }
        guard let first = lines.first, !first.isEmpty else { return nil }
        let internalWork = #/\[skip ci\]|^(TEMP|WIP|Probe|Merge|Revert "TEMP|Fix build|README|CI)\b|^[^:]*\b[Tt]ests?:|temporary|GitHub's .*Macs/#
        if first.contains(internalWork) { return nil }
        let title = first.replacing(#/ \(#\d+\)$/#, with: "")

        let trailer = #/^(Co-authored-by|Claude-Session|Signed-off-by):|^-{3,}$/#.ignoresCase()
        let paragraph = lines.dropFirst()
            .filter { !$0.contains(trailer) }
            .drop { $0.isEmpty }
            .prefix { !$0.isEmpty }
        // A squashed pull request lists its commits; its title says it better.
        let isList = paragraph.first?.contains(#/^[*-] /#) == true
        let detail = paragraph.joined(separator: " ")
        return ReleaseNotes.Entry(title: title, detail: isList || detail.isEmpty ? nil : detail)
    }

    // MARK: GitHub

    private func fetch<T: Decodable>(_ type: T.Type, _ path: String) async throws -> T {
        try JSONDecoder().decode(type, from: try await get(path))
    }

    static func gitHub(_ path: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 403, 429: throw AppUpdateError("GitHub is limiting requests from this network. Try again in an hour.")
        case let code: throw AppUpdateError("GitHub replied \(code).")
        }
    }
}
