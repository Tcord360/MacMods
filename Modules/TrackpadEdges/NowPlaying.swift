// Reads and sets how far the song or video is that's playing now, whatever app plays it.
//
// Since macOS 15.4, only programs that come with macOS may ask that. osascript is one, so a small
// script in it does the asking. It stays around for a minute, because starting it takes a moment.

import Foundation

final class NowPlaying {
    struct State: Decodable {
        var title: String?
        var elapsed: Double
        var duration: Double
        /// The bundle identifier of the app that plays it.
        var app: String?
    }

    static let shared = NowPlaying()

    private static let script = #"""
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
    ObjC.bindFunction('MRMediaRemoteSetElapsedTime', ['void', ['double']]);

    // For a website, the browser: the player itself is a process inside it.
    function app() {
        try {
            const client = $.NSClassFromString('MRNowPlayingRequest').localNowPlayingPlayerPath.client;
            const parent = client.parentApplicationBundleIdentifier;
            const id = parent && !parent.isNil() ? parent : client.bundleIdentifier;
            return id && !id.isNil() ? id.js : null;
        } catch (error) { return null; }
    }

    function state() {
        const item = $.NSClassFromString('MRNowPlayingRequest').localNowPlayingItem;
        if (item.isNil()) return {};
        const info = item.nowPlayingInfo;
        const value = key => { const v = info.valueForKey('kMRMediaRemoteNowPlayingInfo' + key); return v.isNil() ? null : v; };
        const duration = value('Duration'), elapsed = value('ElapsedTime'), rate = value('PlaybackRate'), since = value('Timestamp'), title = value('Title');
        if (!duration || !(duration.js > 0)) return {};
        // The time was right when the player last reported it.
        let now = elapsed ? elapsed.js : 0;
        if (rate && since) now += -since.timeIntervalSinceNow * rate.js;
        return { title: title ? title.js : null, elapsed: Math.min(Math.max(now, 0), duration.js), duration: duration.js, app: app() };
    }

    const input = $.NSFileHandle.fileHandleWithStandardInput, output = $.NSFileHandle.fileHandleWithStandardOutput;
    let waiting = '';
    while (true) {
        const data = input.availableData;
        if (data.length == 0) break;
        waiting += $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js;
        const lines = waiting.split('\n');
        waiting = lines.pop();
        for (const line of lines) {
            let answer = {};
            try {
                if (line.startsWith('seek ')) $.MRMediaRemoteSetElapsedTime(parseFloat(line.slice(5)));
                else answer = state();
            } catch (error) { answer = { problem: String(error) }; }
            output.writeData($(JSON.stringify(answer) + '\n').dataUsingEncoding($.NSUTF8StringEncoding));
        }
    }
    """#

    private let queue = DispatchQueue(label: "macmods.nowplaying", qos: .userInteractive)
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var idle: DispatchWorkItem?

    /// Nil when nothing plays, or when it has no length, like a live stream. `done` runs on the main thread.
    func read(_ done: @escaping (State?) -> Void) {
        queue.async { [self] in
            let state = ask("state").flatMap { try? JSONDecoder().decode(State.self, from: $0) }
            DispatchQueue.main.async { done(state) }
        }
    }

    func seek(to seconds: Double) {
        queue.async { [self] in _ = ask("seek \(seconds)") }
    }

    func stop() { queue.async { [self] in close() } }

    private func ask(_ question: String) -> Data? {
        idle?.cancel()
        if process?.isRunning != true { open() }
        guard let process, let input, let output, (try? input.write(contentsOf: Data((question + "\n").utf8))) != nil else {
            close()
            return nil
        }
        // An answer that doesn't come would keep everything after it waiting.
        let giveUp = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: giveUp)
        var answer = Data()
        while answer.last != UInt8(ascii: "\n") {
            let more = output.availableData
            if more.isEmpty { break }
            answer += more
        }
        giveUp.cancel()
        let idle = DispatchWorkItem { [weak self] in self?.close() }
        self.idle = idle
        queue.asyncAfter(deadline: .now() + 60, execute: idle)
        return answer.isEmpty ? nil : answer
    }

    private func open() {
        close()
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", Self.script]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Writing to a script that has stopped has to be an error, not the end of MacMod's.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return }
        self.process = process
        self.input = input.fileHandleForWriting
        self.output = output.fileHandleForReading
    }

    private func close() {
        idle?.cancel()
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil
        input = nil
        output = nil
    }
}

/// Moves what's playing along with your finger, a few times a second: every jump makes a player load
/// that part first.
@MainActor
final class LiveSeek {
    private static let pause = 0.12

    private let send: (Double) -> Void
    private var sent: Double?
    private var next: Double?
    private var isWaiting = false

    init(_ send: @escaping (Double) -> Void = { NowPlaying.shared.seek(to: $0) }) { self.send = send }

    func move(to seconds: Double) {
        next = seconds
        guard !isWaiting else { return }
        sendNext()
    }

    /// Ends up at exactly this place.
    func finish(at seconds: Double) {
        next = nil
        if sent != seconds { send(seconds) }
        sent = nil
    }

    private func sendNext() {
        guard let next else { return }
        self.next = nil
        sent = next
        send(next)
        isWaiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause) { [weak self] in
            MainActor.assumeIsolated {
                self?.isWaiting = false
                self?.sendNext()
            }
        }
    }
}
