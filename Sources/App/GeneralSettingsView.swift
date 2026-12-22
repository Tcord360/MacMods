// Settings › General (updates, permissions, login, dropdown) and Settings › Modules (turn tools on and off).

import SwiftUI
import ApplicationServices

struct GeneralSettingsView: View {
    @ObservedObject var app: AppController
    @ObservedObject var updater: AppUpdater

    /// Ticks every second so permission and status lines stay current.
    @State private var tick = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                UpdateHeader(updater: updater)
            }

            Section("Permissions") {
                PermissionRow(
                    title: "Accessibility",
                    detail: "Needed by Dock Minimize, Finder Cut & Paste, Mouse Tools and Window Switcher",
                    granted: AXIsProcessTrusted(),
                    url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                    tick: tick)
                PermissionRow(
                    title: "Screen Recording",
                    detail: "Needed by Screenshots, and by Window Switcher for previews",
                    granted: CGPreflightScreenCaptureAccess(),
                    url: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
                    tick: tick)
                HStack {
                    Text("Just allowed something and it still shows a warning? Restart MacMod's.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Restart MacMod's") { app.restart() }
                }
            }

            Section {
                Toggle("Open MacMod's at login", isOn: Binding(
                    get: { _ = tick; return app.launchAtLogin },
                    set: { app.setLaunchAtLogin($0); tick += 1 }))
                if app.launchAtLoginNeedsApproval {
                    Text("macOS needs you to allow this in System Settings › General › Login Items.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Show icon in menu bar", isOn: Binding(
                    get: { _ = tick; return app.showMenuBarIcon },
                    set: { app.showMenuBarIcon = $0; tick += 1 }))
                if !app.showMenuBarIcon {
                    Text("To get back here, open MacMod's again from Applications, Launchpad or Spotlight.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("General")
            }

            Section {
                DropdownEditor(app: app)
            } header: {
                HStack {
                    Text("Menu Bar Dropdown")
                    Spacer()
                    if !app.dropdown.isStandard {
                        Button("Reset") { app.dropdown.reset() }.controlSize(.small)
                    }
                }
            } footer: {
                Text("Drag modules to change their order, or into a group to put them in a submenu. Switching one off here only hides it from the dropdown, and it keeps running. To stop a module, turn it off in Modules.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                HStack {
                    Spacer()
                    Button("Quit MacMod's") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 560)
        .onReceive(timer) { _ in tick &+= 1 }
    }
}

struct ModulesSettingsView: View {
    @ObservedObject var app: AppController
    @State private var tick = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                ForEach(app.tools.indices, id: \.self) { i in
                    ToolRow(tool: app.tools[i], app: app, tick: tick)
                }
                ForEach(app.missingTools, id: \.toolID) { source in
                    HStack(spacing: 12) {
                        Image(systemName: source.symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name).font(.body.weight(.medium))
                            Text("Not installed. Check for Updates downloads it from \(source.repo).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            } header: {
                Text("Modules")
            } footer: {
                Text("Each tool is a plug-in that its own app's repository publishes, so it can be updated on its own. Each one that is on has its own page in the bar above and a submenu in the menu bar icon.")
                    .font(.caption).foregroundStyle(.secondary)
            }

        }
        .formStyle(.grouped)
        .frame(width: 540, height: 600)
        .onReceive(timer) { _ in tick &+= 1 }
    }
}

private struct ToolRow: View {
    let tool: MacModPlugin
    @ObservedObject var app: AppController
    let tick: Int

    var body: some View {
        let on = app.isEnabled(tool)
        HStack(spacing: 12) {
            Image(systemName: tool.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill((on ? Color.accentColor : Color.secondary).opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tool.title).font(.body.weight(.medium))
                    if let m = app.module(tool.toolID) {
                        Text(m.version).font(.caption).foregroundStyle(.tertiary)
                    }
                }
                Text(tool.blurb).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                status(on: on)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { app.isEnabled(tool) }, set: { app.setEnabled(tool, $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.vertical, 2)
        .id("\(tool.toolID)-\(tick)")
    }

    @ViewBuilder private func status(on: Bool) -> some View {
        if app.isRunning(tool) {
            Label(tool.statusText, systemImage: tool.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(tool.needsAttention ? Color.orange : Color.green)
        } else if app.pendingRestart.contains(tool.toolID) {
            Label("Stops after a restart", systemImage: "arrow.clockwise.circle")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Label("Off", systemImage: "pause.circle").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let url: String
    let tick: Int

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(granted ? Color.green : Color.orange)
            }
            Spacer()
            Button(granted ? "Open Settings" : "Allow…") {
                if let u = URL(string: url) { NSWorkspace.shared.open(u) }
            }
        }
    }
}

/// App icon, version and the update button.
struct UpdateHeader: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("MacMod's").font(.title2.bold())
                    Text("Version \(updater.currentVersion) (build \(updater.currentBuild))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            switch updater.state {
            case .available:
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(updater.items) { item in
                        Label(item.fromVersion.map { "\(item.title) \($0) → \(item.toVersion)" } ?? "\(item.title) \(item.toVersion) (new)",
                              systemImage: "arrow.down.circle")
                            .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    // Check again first, so the newest releases get installed, not the ones an
                    // earlier check found.
                    Task {
                        await updater.check()
                        if case .available = updater.state { await updater.install() }
                    }
                } label: {
                    Label(updater.items.count == 1 ? "Update and Restart" : "Install \(updater.items.count) Updates and Restart",
                          systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Text("Only what changed is downloaded. MacMod's restarts by itself and keeps your settings.")
                    .font(.caption).foregroundStyle(.secondary)
            case .checking:
                status("Checking MacMod's and every tool…")
            case .working(let message):
                status(message)
            case .failed(let message):
                checkButton("Try Again")
                Text(message)
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .upToDate:
                checkButton("Check for Updates")
                Label("MacMod's and all tools are up to date.", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
                if !updater.checkProblems.isEmpty {
                    Text("Couldn't check: " + updater.checkProblems.joined(separator: "; "))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .idle:
                checkButton("Check for Updates")
            }
        }
        .padding(.vertical, 4)
    }

    private func checkButton(_ title: String) -> some View {
        Button {
            Task { await updater.check() }
        } label: {
            Label(title, systemImage: "arrow.triangle.2.circlepath")
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
    }

    private func status(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
        }
        .frame(maxWidth: .infinity, minHeight: 28)
    }
}
