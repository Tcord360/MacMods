// The logins you added to slide through. Apple Passwords doesn't let other apps read what's in it, so
// they're added by hand or from a file that it exports.
//
// The passwords are encrypted with a key that never leaves this Mac's Secure Enclave. It only works
// after Touch ID, your Apple Watch or the Mac's password, so not even another app that copies the
// file can read them. Adding one only takes the public half of the key, and doesn't ask anything.

import AppKit
import CryptoKit
import LocalAuthentication

struct Login: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var username: String
    var sealed: Data
}

enum LoginError: LocalizedError {
    case unavailable, otherMac, damaged

    var errorDescription: String? {
        switch self {
        case .unavailable: return "This Mac has no Secure Enclave to keep passwords safe"
        case .otherMac: return "These logins were saved on another Mac. Remove them all and add them again"
        case .damaged: return "This password can't be read. Remove it and add it again"
        }
    }
}

/// Where the key comes from.
protocol LoginKeys {
    typealias Agree = (P256.KeyAgreement.PublicKey) throws -> SharedSecret

    /// A new key: what to keep of it, and its public half.
    func create() throws -> (saved: Data, open: P256.KeyAgreement.PublicKey)
    /// Asks who's there if needed. `done` runs on any thread.
    func unlock(_ saved: Data, _ reason: String, reuse: TimeInterval, _ done: @escaping (Result<Agree, Error>) -> Void)
    func lock()
}

final class EnclaveKeys: LoginKeys {
    private var context: LAContext?
    private var unlocked = Date.distantPast

    private static func access() throws -> SecAccessControl {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil) else { throw LoginError.unavailable }
        return access
    }

    func create() throws -> (saved: Data, open: P256.KeyAgreement.PublicKey) {
        guard SecureEnclave.isAvailable else { throw LoginError.unavailable }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: Self.access())
        return (key.dataRepresentation, key.publicKey)
    }

    func unlock(_ saved: Data, _ reason: String, reuse: TimeInterval, _ done: @escaping (Result<LoginKeys.Agree, Error>) -> Void) {
        let isFresh = Date().timeIntervalSince(unlocked) < reuse
        let context = isFresh ? self.context ?? LAContext() : LAContext()
        self.context = context
        do {
            guard SecureEnclave.isAvailable else { throw LoginError.unavailable }
            context.evaluateAccessControl(try Self.access(), operation: .useKeyKeyExchange, localizedReason: reason) { worked, error in
                guard worked else { return done(.failure(error ?? LoginError.damaged)) }
                do {
                    let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: saved, authenticationContext: context)
                    DispatchQueue.main.async { if !isFresh, self.context === context { self.unlocked = Date() } }
                    done(.success({ try key.sharedSecretFromKeyAgreement(with: $0) }))
                } catch {
                    done(.failure(LoginError.otherMac))
                }
            }
        } catch {
            done(.failure(error))
        }
    }

    func lock() {
        context?.invalidate()
        context = nil
        unlocked = .distantPast
    }
}

@MainActor
final class LoginStore: ObservableObject {
    static let max = 10
    static let shared = LoginStore(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.tcord360.macmods.trackpad/logins.json"), EnclaveKeys())

    private struct Saved: Codable {
        var key: Data?
        var publicKey: Data?
        var logins: [Login] = []
    }

    @Published private var saved: Saved
    private let file: URL
    private let keys: LoginKeys
    private var observers: [NSObjectProtocol] = []

    var logins: [Login] { saved.logins }

    init(_ file: URL, _ keys: LoginKeys) {
        self.file = file
        self.keys = keys
        saved = (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: file))) ?? Saved()
        // Nobody else gets the few minutes in which it doesn't ask again.
        let lock: @Sendable (Notification) -> Void = { _ in keys.lock() }
        observers = [
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: lock),
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lock),
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main, using: lock),
        ]
    }

    func add(name: String, username: String, password: String) throws {
        guard logins.count < Self.max else { return }
        let id = UUID()
        let sealed = try seal(password, id)
        try change { $0.logins.append(Login(id: id, name: name, username: username, sealed: sealed)) }
    }

    /// `password`: nil to keep the one it has.
    func update(_ id: UUID, name: String, username: String, password: String?) throws {
        let sealed = try password.map { try seal($0, id) }
        try change { saved in
            guard let index = saved.logins.firstIndex(where: { $0.id == id }) else { return }
            saved.logins[index].name = name
            saved.logins[index].username = username
            if let sealed { saved.logins[index].sealed = sealed }
        }
    }

    func remove(_ id: UUID) throws {
        try change { saved in
            saved.logins.removeAll { $0.id == id }
            // A new start gets a new key, which also helps when this one is from another Mac.
            if saved.logins.isEmpty { saved = Saved() }
        }
    }

    func move(_ id: UUID, to index: Int) throws {
        guard let from = logins.firstIndex(where: { $0.id == id }), logins.indices.contains(index) else { return }
        try change { $0.logins.insert($0.logins.remove(at: from), at: index) }
    }

    /// `reuse`: for how many seconds after the last time it doesn't ask who's there.
    func password(of login: Login, reuse: TimeInterval) async throws -> String {
        guard let key = saved.key, let publicKey = saved.publicKey else { throw LoginError.damaged }
        let agree: LoginKeys.Agree = try await withCheckedThrowingContinuation { next in
            keys.unlock(key, "fill in your password for \(login.name)", reuse: reuse) { next.resume(with: $0) }
        }
        // The Secure Enclave takes a moment.
        return try await Task.detached { try Self.open(login.sealed, login.id, publicKey, agree) }.value
    }

    // MARK: Encryption

    /// A key of its own for every password: this one's public half is kept with it.
    private func seal(_ text: String, _ id: UUID) throws -> Data {
        if saved.key == nil {
            let new = try keys.create()
            saved.key = new.saved
            saved.publicKey = new.open.rawRepresentation
        }
        guard let raw = saved.publicKey else { throw LoginError.damaged }
        let once = P256.KeyAgreement.PrivateKey()
        let secret = try once.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(rawRepresentation: raw))
        let own = once.publicKey.rawRepresentation
        let box = try AES.GCM.seal(Data(text.utf8), using: Self.key(secret, own, raw), authenticating: Data(id.uuidString.utf8))
        guard let combined = box.combined else { throw LoginError.damaged }
        return own + combined
    }

    nonisolated private static func open(_ sealed: Data, _ id: UUID, _ publicKey: Data, _ agree: LoginKeys.Agree) throws -> String {
        guard sealed.count > 64 else { throw LoginError.damaged }
        let own = Data(sealed.prefix(64))
        let secret = try agree(P256.KeyAgreement.PublicKey(rawRepresentation: own))
        let box = try AES.GCM.SealedBox(combined: Data(sealed.dropFirst(64)))
        return String(decoding: try AES.GCM.open(box, using: key(secret, own, publicKey), authenticating: Data(id.uuidString.utf8)), as: UTF8.self)
    }

    nonisolated private static func key(_ secret: SharedSecret, _ one: Data, _ other: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: one + other, sharedInfo: Data("MacMod's Trackpad Edges login".utf8), outputByteCount: 32)
    }

    private func change(_ how: (inout Saved) -> Void) throws {
        var new = saved
        how(&new)
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(new).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        saved = new
    }
}

/// A login from a file that Apple Passwords or another password manager exported.
struct ImportedLogin: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let username: String
    let password: String

    static func read(_ text: String) -> [ImportedLogin] {
        var lines = rows(text)
        guard !lines.isEmpty else { return [] }
        let titles = lines.removeFirst().map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ names: [String]) -> Int? { names.lazy.compactMap { titles.firstIndex(of: $0) }.first }
        guard let password = column(["password", "login_password"]) else { return [] }
        let name = column(["title", "name"]), url = column(["url", "website", "login_uri"])
        let username = column(["username", "login_username", "login", "email"])
        return lines.compactMap { line in
            func value(_ index: Int?) -> String { index.flatMap { line.indices.contains($0) ? line[$0] : nil } ?? "" }
            guard !value(password).isEmpty else { return nil }
            let user = value(username)
            var title = value(name).isEmpty ? URL(string: value(url))?.host ?? value(url) : value(name)
            // Apple Passwords puts the name of the account behind it.
            if !user.isEmpty, title.hasSuffix(" (\(user))") { title.removeLast(user.count + 3) }
            return ImportedLogin(name: title.isEmpty ? user : title, username: user, password: value(password))
        }
    }

    /// The rows of a CSV file. Text between quotes can have commas, line breaks and doubled quotes in it.
    private static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var isQuoted = false
        var rest = Substring(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        while let next = rest.popFirst() {
            if isQuoted {
                if next != "\"" { field.append(next) } else if rest.first == "\"" { field.append(rest.removeFirst()) } else { isQuoted = false }
            } else if next == "\"" {
                isQuoted = true
            } else if next == "," {
                row.append(field)
                field = ""
            } else if next.isNewline {
                rows.append(row + [field])
                (row, field) = ([], "")
            } else {
                field.append(next)
            }
        }
        if !row.isEmpty || !field.isEmpty { rows.append(row + [field]) }
        return rows.filter { $0 != [""] }
    }
}
