import SwiftUI
import DexterityCore
import DexterityEngine

enum SettingsTab: Hashable { case general, rules, system, permissions }

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView(selection: $model.settingsTab) {
            GeneralTab()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            RulesTab()
                .tabItem { Label("Rules", systemImage: "list.bullet") }
                .tag(SettingsTab.rules)
            SystemTab()
                .tabItem { Label("System", systemImage: "desktopcomputer") }
                .tag(SettingsTab.system)
            PermissionsTab()
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
                .tag(SettingsTab.permissions)
        }
        .frame(width: 680, height: 480)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }
}

// MARK: - General

struct GeneralTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let state = model.status.launchAtLogin
        Form {
            Section("Startup") {
                Toggle("Open Dexterity at login", isOn: Binding(
                    get: { state.isOn },
                    set: { model.setLaunchAtLogin($0) }
                ))
                switch state {
                case .requiresApproval:
                    WarningLabel {
                        Text("macOS needs your approval: turn Dexterity on in System Settings → General → Login Items.")
                    }
                    .font(.caption)
                    Button("Open Login Items Settings") { model.openLoginItemsSettings() }
                case .enabled, .disabled, .unavailable:
                    Text("You can also change this in System Settings → General → Login Items.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            AppearanceSettingsSection()
            LanguageSettingsSection()
            UpdatesSettingsSection()
            if let message = model.message {
                Section {
                    HStack(alignment: .top) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                        Text(message)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Dismiss") { model.message = nil }
                    }
                }
            }
        }
        .formStyle(.grouped)
        // On open and when switching back to this tab.
        .onAppear { model.refreshStatus() }
        // After approving or removing the item in System Settings and coming back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshStatus()
        }
    }
}

// MARK: - Rules (ADR-0017)

private struct RulesTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                LabeledContent("Rules") {
                    Text("\(model.rules.filter(\.enabled).count) of \(model.rules.count) on")
                }
                Button("Open Rule Editor…") {
                    model.mainWindow.showRules()
                    openWindow(id: MainWindow.id)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            Section("Files") {
                Text("Rules are also plain JSON files. Changes made there show up in the editor automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Open Rules File") { model.openRulesFile() }
                    Button("Open Config Folder") { model.openConfigFolder() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Permissions

private struct PermissionsTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section(AccessibilityPane.current.name) {
                LabeledContent("Status") {
                    if model.status.accessibility == .someApps {
                        Text("only single apps", comment: "Permissions tab: macOS allows Dexterity for single apps only, which is not enough.")
                    } else {
                        model.status.accessibilityGranted ? Text("granted") : Text("not granted")
                    }
                }
                Text("Needed for keyboard shortcuts, pressing keys, locking the screen, and closing, minimizing or moving windows. Trackpad gestures work without it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(String(localized: "Allow Access…", comment: "Button: asks macOS for the permission Dexterity needs, and shows how to give it.")) {
                        model.access.allow { openWindow(id: AccessWindow.id) }
                    }
                    Button("Open System Settings") { Permissions.openSettings(for: .accessibility) }
                }
            }
            Section("Input Monitoring") {
                LabeledContent("Status") {
                    Permissions.isInputMonitoringGranted ? Text("granted") : Text("not granted")
                }
                Text("Needed later for mouse buttons and trackpad clicks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Request") { Permissions.requestInputMonitoring() }
                    Button("Open System Settings") { Permissions.openSettings(for: .inputMonitoring) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
