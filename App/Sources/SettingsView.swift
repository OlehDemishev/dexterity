import SwiftUI
import DexterityCore
import DexterityEngine

enum SettingsTab: Hashable { case general, rules, modules, keyboard, gestures, system, permissions }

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
            ModulesTab()
                .tabItem { Label("Modules", systemImage: "square.grid.2x2") }
                .tag(SettingsTab.modules)
            KeyboardTab()
                .tabItem { Label("Keyboard", systemImage: "keyboard") }
                .tag(SettingsTab.keyboard)
            GesturesTab()
                .tabItem { Label("Gestures", systemImage: "hand.draw") }
                .tag(SettingsTab.gestures)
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

// MARK: - Modules (ADR-0002)

struct ModulesTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            ForEach(model.modules, id: \.id) { module in
                HStack {
                    Toggle(module.title, isOn: Binding(
                        get: { module.enabled },
                        set: { model.run(.setModuleEnabled(moduleID: module.id, enabled: $0)) }
                    ))
                    Spacer()
                    if module.enabled && !module.running {
                        WarningLabel {
                            if module.missingPermissions.isEmpty {
                                Text("not running")
                            } else {
                                Text("needs \(Loc.list(module.missingPermissions.map(permissionName)))")
                            }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// A permission's name as System Settings → Privacy & Security shows it. `raw` is `Permission.rawValue`.
private func permissionName(_ raw: String) -> String {
    switch raw {
    case "accessibility": return AccessibilityPane.current.name
    case "inputMonitoring": return String(localized: "Input Monitoring", comment: "macOS privacy permission, as named in System Settings → Privacy & Security.")
    case "screenRecording": return String(localized: "Screen Recording", comment: "macOS privacy permission, as named in System Settings → Privacy & Security.")
    default: return raw
    }
}

// MARK: - Gestures

private struct GesturesTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    private func binding(_ keyPath: WritableKeyPath<GestureSettings, Double>) -> Binding<Double> {
        Binding(
            get: { model.gestures[keyPath: keyPath] },
            set: { newValue in
                var settings = model.gestures
                settings[keyPath: keyPath] = newValue
                model.run(.updateGestureSettings(settings: settings))
            }
        )
    }

    var body: some View {
        let g = model.gestures
        Form {
            FineSettingsSections()
            Section {
                DisclosureGroup {
                    Slider(value: binding(\.tapMaxDuration), in: 0.1...0.6) {
                        Text("Max duration: \(g.tapMaxDuration, specifier: "%.2f") s")
                    }
                    Slider(value: binding(\.tapMaxMovement), in: 0.01...0.1) {
                        Text("Max movement: \(g.tapMaxMovement, specifier: "%.3f")")
                    }
                    Slider(value: binding(\.swipeMinDistance), in: 0.05...0.4) {
                        Text("Min swipe distance: \(g.swipeMinDistance, specifier: "%.2f")")
                    }
                    Slider(value: binding(\.pinchMinRatioChange), in: 0.1...0.8) {
                        Text("Pinch threshold: \(g.pinchMinRatioChange, specifier: "%.2f")")
                    }
                    Toggle("Invert Y axis (if up and down are swapped)", isOn: Binding(
                        get: { model.gestures.invertY },
                        set: { newValue in
                            var settings = model.gestures
                            settings.invertY = newValue
                            model.run(.updateGestureSettings(settings: settings))
                        }
                    ))
                    Text("The sensitivity steps above move these numbers a little for each kind of gesture; change them here only for an exact value.", comment: "Settings → Gestures → Exact Values: how the numbers relate to the sensitivity steps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } label: {
                    Text("Exact Values", comment: "Settings → Gestures: collapsed group with the raw sliders (tap time and movement, swipe distance, pinch threshold).")
                }
            }
            EdgeSlidersSection()
            Section("Check") {
                Text("Last gesture: \(model.status.lastEvent)")
                    .font(.system(.body, design: .monospaced))
                Text("The Touch Visualizer shows your fingers live and says what Dexterity recognized, or why a gesture did not work. It can also record touches.", comment: "Settings → Gestures → Check: what the Touch Visualizer is for.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Touch Visualizer…") {
                    openWindow(id: TouchVisualizerWindow.id)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Which edge can work on this Mac (#65): what each edge's rule changes, and whether macOS lets it.
struct EdgeSlidersSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var levels: [SystemLevelInfo] = []

    /// The rule shown for an edge: one that works in every app if there is one, else the first that is on.
    private func rule(for edge: TrackpadEdge) -> Rule? {
        let rules = model.rules.filter { $0.enabled && $0.trigger == .trackpadEdgeSlide(edge: edge) && $0.followedLevel != nil }
        return rules.first { ($0.onlyInApps ?? []).isEmpty } ?? rules.first
    }

    var body: some View {
        Section("Edge sliders") {
            ForEach(TrackpadEdge.allCases, id: \.self) { edge in
                LabeledContent(edge == .left ? String(localized: "Left edge", comment: "Settings → Gestures → Edge sliders: the row of the trackpad's left edge.") : String(localized: "Right edge", comment: "Settings → Gestures → Edge sliders: the row of the trackpad's right edge.")) {
                    if let rule = rule(for: edge), let level = rule.followedLevel {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(level.title)
                            let info = levels.first { $0.level == level }
                            if let reason = info?.unavailable {
                                WarningLabel(reason.message)
                                    .font(.caption)
                                    // A form row writes its value in grey.
                                    .foregroundStyle(Color.primary)
                                    .multilineTextAlignment(.trailing)
                            } else if let app = info?.pressesKeysFor {
                                Text("\(app) changes the brightness of this display; the slide presses the brightness keys for it.", comment: "Settings → Gestures → Edge sliders: macOS cannot change the display's brightness, but another app does when the brightness keys are pressed, so the edge slide presses those keys. The value is the app's name, e.g. BetterDisplay.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.trailing)
                            } else if info != nil {
                                Text("Works on this Mac.", comment: "Settings → Gestures → Edge sliders: macOS can change this level here.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text("Off", comment: "Settings → Gestures → Edge sliders: no rule for this edge is on.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Text("Put one finger on the very edge of the trackpad and slide it up or down. Turn the edges on, or choose what they change, in the Rules window.", comment: "Settings → Gestures → Edge sliders: how to use them.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Open Rule Editor…") {
                openWindow(id: MainWindow.id)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .onAppear { levels = model.systemLevels() }
        // An app that answers the brightness keys may start or quit while Settings is open (ADR-0038).
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            levels = model.systemLevels()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            levels = model.systemLevels()
        }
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
