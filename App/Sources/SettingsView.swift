import SwiftUI
import DexterityCore
import DexterityEngine

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            GeneralTab()
                .tabItem { Label("General", systemImage: "gearshape") }
            RulesTab()
                .tabItem { Label("Rules", systemImage: "list.bullet") }
            ModulesTab()
                .tabItem { Label("Modules", systemImage: "square.grid.2x2") }
            GesturesTab()
                .tabItem { Label("Gestures", systemImage: "hand.draw") }
            PermissionsTab()
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
        }
        .frame(width: 680, height: 480)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }
}

// MARK: - General

private struct GeneralTab: View {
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
                    Text("macOS needs your approval: turn Dexterity on in System Settings → General → Login Items.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Open Login Items Settings") { model.openLoginItemsSettings() }
                case .enabled, .disabled, .unavailable:
                    Text("You can also change this in System Settings → General → Login Items.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            List {
                ForEach(model.rules) { rule in
                    HStack(alignment: .top, spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { model.run(.setRuleEnabled(id: rule.id, enabled: $0)) }
                        ))
                        .labelsHidden()

                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).font(.headline)
                            // TODO (step 1): every bracketed part becomes a button with search + trigger recording.
                            Text(rule.sentence)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            model.run(.deleteRule(id: rule.id))
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
            }
            HStack {
                Text("The rule editor comes in step 1. Until then rules are edited in JSON; changes are picked up automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open rules file") { model.openRulesFile() }
                Button("Open config folder") { model.openConfigFolder() }
            }
        }
        .padding()
    }
}

// MARK: - Modules (ADR-0002)

private struct ModulesTab: View {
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
                        Text(module.missingPermissions.isEmpty ? "not running" : "needs " + module.missingPermissions.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Gestures

private struct GesturesTab: View {
    @EnvironmentObject var model: AppModel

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
            Section("Tap") {
                Slider(value: binding(\.tapMaxDuration), in: 0.1...0.6) {
                    Text("Max duration: \(g.tapMaxDuration, specifier: "%.2f") s")
                }
                Slider(value: binding(\.tapMaxMovement), in: 0.01...0.1) {
                    Text("Max movement: \(g.tapMaxMovement, specifier: "%.3f")")
                }
            }
            Section("Swipe and pinch") {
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
            }
            Section("Check") {
                Text("Last gesture: \(model.status.lastEvent)")
                    .font(.system(.body, design: .monospaced))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Permissions

private struct PermissionsTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Accessibility") {
                LabeledContent("Status", value: model.status.accessibilityGranted ? "granted" : "not granted")
                Text("Needed for shortcuts, sending keys, quitting apps by gesture and moving windows.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Request") { Permissions.requestAccessibility() }
                    Button("Open System Settings") { Permissions.openSettings(for: .accessibility) }
                }
            }
            Section("Input Monitoring") {
                LabeledContent("Status", value: Permissions.isInputMonitoringGranted ? "granted" : "not granted")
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
