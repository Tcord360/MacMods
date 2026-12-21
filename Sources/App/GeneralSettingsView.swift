// Settings › General: turn tools on and off, permissions, login, updates.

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

            Section {
                ForEach(app.tools.indices, id: \.self) { i in
                    ToolRow(tool: app.tools[i], app: app, tick: tick)
                }
            } header: {
                Text("Tools")
            } footer: {
                Text("Each tool has its own page above, and its own submenu in the menu bar icon.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Permissions") {
                PermissionRow(
                    title: "Accessibility",
                    detail: "Needed by Dock Minimize",
                    granted: AXIsProcessTrusted(),
                    url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                    tick: tick)
                PermissionRow(
                    title: "Screen Recording",
                    detail: "Needed by Screenshots",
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
                HStack {
                    Spacer()
                    Button("Quit MacMod's") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 680)
        .onReceive(timer) { _ in tick &+= 1 }
    }
}

private struct ToolRow: View {
    let tool: ModTool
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
                Text(tool.title).font(.body.weight(.medium))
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
        .id("\(tool.id)-\(tick)")
    }

    @ViewBuilder private func status(on: Bool) -> some View {
        if app.isRunning(tool) {
            Label(tool.statusText, systemImage: tool.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(tool.needsAttention ? Color.orange : Color.green)
        } else if app.pendingRestart.contains(tool.id) {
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
            case .available(let remote):
                Button {
                    Task { await updater.install() }
                } label: {
                    Label("Update to \(remote.version)", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Text("Downloads, installs and reopens by itself. Your settings are kept.")
                    .font(.caption).foregroundStyle(.secondary)
            case .checking:
                status("Checking for updates…")
            case .downloading:
                status("Downloading update…")
            case .installing:
                status("Installing and reopening…")
            case .failed(let message):
                checkButton("Try Again")
                Text(message)
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .upToDate:
                checkButton("Check for Updates")
                Label("You're on the latest version.", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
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
