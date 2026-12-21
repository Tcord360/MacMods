// The Settings window: a permission guide when Accessibility access is missing, settings otherwise.

import SwiftUI
import ServiceManagement
import ApplicationServices

let accessibilitySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

// MARK: - Shared state

final class DockState: ObservableObject {
    @Published var hasAccessibility = AXIsProcessTrusted()
    @Published var isWatching = false
    @Published var lastClick = "No Dock icon clicks yet."
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginItemNeedsApproval = SMAppService.mainApp.status == .requiresApproval

    var onPermissionChanged: ((Bool) -> Void)?
    private var timer: Timer?

    func startMonitoring() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let trusted = AXIsProcessTrusted()
        if trusted != hasAccessibility {
            hasAccessibility = trusted
            onPermissionChanged?(trusted)
        }
        let status = SMAppService.mainApp.status
        if (status == .enabled) != launchAtLogin { launchAtLogin = status == .enabled }
        if (status == .requiresApproval) != loginItemNeedsApproval { loginItemNeedsApproval = status == .requiresApproval }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("MacMod's: launch-at-login change failed: \(error)")
        }
        refresh()
    }
}

// MARK: - Root view

struct DockSettingsView: View {
    @ObservedObject var state: DockState
    var restart: () -> Void

    var body: some View {
        Group {
            if state.hasAccessibility {
                SettingsForm(state: state, restart: restart)
            } else {
                PermissionGuide(restart: restart)
            }
        }
        .frame(width: 520, height: 560)
    }
}

// MARK: - Permission guide

struct PermissionGuide: View {
    var restart: () -> Void
    @State private var showTroubleshooting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "hand.raised.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Allow Accessibility access")
                        .font(.title2.bold())
                    Text("MacMod's needs it so Dock Minimize can see which Dock icon you clicked and to minimize that app's windows. Nothing leaves your Mac.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Step(number: 1, text: "Click **Open Accessibility Settings** below.")
                Step(number: 2, text: "Find **MacMod's** in the list and switch it **on**. You may need to enter your password.")
                Step(number: 3, text: "Not in the list? Click **+** at the bottom, choose **MacMod's** in Applications and click Open. You can also drag the app into the list (use **Show App in Finder**).")
                Step(number: 4, text: "Come back here. This window switches to the settings by itself once access is allowed.")
            }

            HStack {
                Button {
                    NSWorkspace.shared.open(accessibilitySettingsURL)
                } label: {
                    Label("Open Accessibility Settings", systemImage: "gearshape")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Show App in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .controlSize(.large)
            }

            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for permission…").foregroundStyle(.secondary)
            }

            DisclosureGroup("It's already switched on, but this still says waiting", isExpanded: $showTroubleshooting) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("This happens after installing a new version: macOS still remembers the old copy. Select **MacMod's** in the list, click **–** to remove it, then add it again with **+** and switch it on.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("If it still doesn't switch over, restart the app:")
                    Button("Restart MacMod's", action: restart)
                }
                .padding(.top, 6)
            }

            Spacer()
        }
        .padding(28)
    }
}

struct Step: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.bold())
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Settings

struct SettingsForm: View {
    @ObservedObject var state: DockState
    var restart: () -> Void

    @AppStorage(Prefs.enabled, store: ModDefaults.dock) private var enabled = true
    @AppStorage(Prefs.action, store: ModDefaults.dock) private var action = ClickAction.minimizeAll.rawValue
    @AppStorage(Prefs.modifierBypass, store: ModDefaults.dock) private var modifierBypass = true

    var body: some View {
        Form {
            Section {
                Toggle("Enabled", isOn: $enabled)
            } footer: {
                Text("Click the Dock icon of the app you're already using, and its windows minimize. Click it again and they come back.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("When you click the active app's Dock icon") {
                Picker("Action", selection: $action) {
                    ForEach(ClickAction.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Toggle("Hold ⌘, ⌥, ⌃ or ⇧ while clicking for the normal Dock behavior", isOn: $modifierBypass)
            }

            Section("Permissions") {
                HStack {
                    Label("Accessibility", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Button("Open Settings") {
                        NSWorkspace.shared.open(accessibilitySettingsURL)
                    }
                }
                HStack {
                    if state.isWatching {
                        Label(enabled ? "Running" : "Paused", systemImage: enabled ? "bolt.circle.fill" : "pause.circle.fill")
                            .foregroundStyle(enabled ? .green : .secondary)
                    } else {
                        Label("Not running yet", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if !state.isWatching {
                        Button("Restart MacMod's", action: restart)
                    }
                }
            }

            Section("Last Dock click") {
                Text(state.lastClick)
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

        }
        .formStyle(.grouped)
    }
}
