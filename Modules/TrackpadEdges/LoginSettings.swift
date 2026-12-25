// The settings of the logins: a preview of the popup, the list in its order, and adding them.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LoginSettings: View {
    @ObservedObject var store: LoginStore
    @Binding var options: LoginOptions
    @State private var editing: EditedLogin?
    @State private var imported: ImportedFile?
    @State private var problem: String?

    var body: some View {
        Group {
            if store.logins.isEmpty {
                Text("Add a login to see the popup").foregroundStyle(.secondary).frame(height: 60)
            } else {
                ListPopup(items: store.logins.map(\.item), chosen: 0)
            }
        }
        .popupPreview()
        .help("This is the popup at the bottom of the screen. The first login is the closest one.")

        VStack(alignment: .leading, spacing: 8) {
            ReorderList(items: store.logins, selected: nil, name: \.name) { id in
                editing = store.logins.first { $0.id == id }.map(EditedLogin.init)
            } move: { id, index in
                attempt { try store.move(id, to: index) }
            } remove: { id in
                attempt { try store.remove(id) }
            } row: { login in
                Image(systemName: "key.fill").frame(width: 26)
                Text(login.name).lineLimit(1)
                Text(login.username).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack {
                Button("Add Login…") { editing = EditedLogin() }
                Button("Import from Apple Passwords…", action: choose)
                    .help("In the Passwords app: select a login, and choose File › Export Selected Password to File")
            }
            .disabled(store.logins.count >= LoginStore.max)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
        }
        .sheet(item: $editing) { LoginEditor(store: store, draft: $0) }
        .sheet(item: $imported) { LoginImporter(store: store, file: $0) }

        Picker("Ask for Touch ID", selection: $options.minutes) {
            Text("Every time").tag(0)
            Text("Once every 5 minutes").tag(5)
            Text("Once every hour").tag(60)
        }
        Toggle("Press Return after the password", isOn: $options.pressesReturn)
        Toggle("Also in apps that don't say where you're typing", isOn: $options.fillsUnknown)
        if options.fillsUnknown {
            Label("There it types your name, Tab and your password without checking, so make sure you're in the name field.", systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
        }
        SectionNote("Click in a name or password field, slide to a login and let go to fill it in. Moving your finger out of the edge cancels. Apple Passwords doesn't let other apps read your logins, but it can export one to a file: select it and choose File › Export Selected Password to File, then import that here. You can add up to \(LoginStore.max). The passwords are encrypted with a key in this Mac's Secure Enclave that needs Touch ID or your Mac's password, and never go through the clipboard.")
    }

    private func attempt(_ what: () throws -> Void) {
        do {
            try what()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.message = "Choose the file that you exported from the Passwords app"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let logins = (try? String(contentsOf: url, encoding: .utf8)).map(ImportedLogin.read) ?? []
        problem = logins.isEmpty ? "There are no passwords in this file" : nil
        if !logins.isEmpty { imported = ImportedFile(url: url, logins: logins) }
    }
}

extension Login {
    var item: ListItem { ListItem(id: id, title: name, detail: username, symbol: "key.fill") }
}

struct EditedLogin: Identifiable {
    let id = UUID()
    /// Nil for a new one.
    var login: Login?
    var name = "", username = "", password = ""

    init() {}
    init(_ login: Login) {
        self.login = login
        name = login.name
        username = login.username
    }
}

struct LoginEditor: View {
    let store: LoginStore
    @State var draft: EditedLogin
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                TextField("Name", text: $draft.name, prompt: Text("Steam"))
                TextField("Username or email", text: $draft.username)
                SecureField("Password", text: $draft.password, prompt: draft.login == nil ? nil : Text("Unchanged"))
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.isEmpty || draft.login == nil && draft.password.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func save() {
        do {
            if let login = draft.login {
                try store.update(login.id, name: draft.name, username: draft.username, password: draft.password.isEmpty ? nil : draft.password)
            } else {
                try store.add(name: draft.name, username: draft.username, password: draft.password)
            }
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct ImportedFile: Identifiable {
    let id = UUID()
    let url: URL
    let logins: [ImportedLogin]
}

/// Chooses which logins from a file to add. The file itself has all passwords in plain text, so it
/// can be deleted right away.
struct LoginImporter: View {
    let store: LoginStore
    let file: ImportedFile
    @State private var chosen: Set<UUID> = []
    @State private var search = ""
    @State private var deletes = true
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private var room: Int { LoginStore.max - store.logins.count }
    private var shown: [ImportedLogin] {
        search.isEmpty ? file.logins : file.logins.filter { ($0.name + " " + $0.username).localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose the logins to add").font(.headline)
            if file.logins.count > 8 { TextField("Search", text: $search, prompt: Text("Search")).textFieldStyle(.roundedBorder) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(shown) { login in
                        Toggle(isOn: Binding { chosen.contains(login.id) } set: { if $0 { chosen.insert(login.id) } else { chosen.remove(login.id) } }) {
                            HStack {
                                Text(login.name).lineLimit(1)
                                Text(login.username).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .disabled(chosen.count >= room && !chosen.contains(login.id))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .frame(height: min(260, Double(file.logins.count) * 24 + 20))
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            Toggle("Delete “\(file.url.lastPathComponent)” afterwards", isOn: $deletes)
            SectionNote("Anyone who opens that file can read the passwords in it, so it's best to delete it. Your logins stay in Apple Passwords.")
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button((chosen.isEmpty ? "Add" : "Add \(chosen.count)") + (deletes ? " and Delete File" : ""), action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { if file.logins.count == 1 { chosen = [file.logins[0].id] } }
    }

    private func add() {
        do {
            for login in file.logins where chosen.contains(login.id) {
                try store.add(name: login.name, username: login.username, password: login.password)
                chosen.remove(login.id)
            }
            if deletes { try FileManager.default.removeItem(at: file.url) }
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
