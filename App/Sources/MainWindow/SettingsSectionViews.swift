import SwiftUI
import DexterityCore
import DexterityEngine

/// What `AppModel.message` says (a command that failed, a saved recording), in the sections System, General and Permissions:
/// above the form, so that it is seen wherever the thing that caused it is.
struct SectionMessage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let message = model.message {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(Look.quiet)
                    .accessibilityHidden(true)
                Text(message)
                    .foregroundStyle(Look.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Dismiss") { model.message = nil }
                    .buttonStyle(LookButtonStyle())
            }
            .padding(10)
            .lookCard(radius: 9)
            .padding(.horizontal, Look.pageMargin)
            .padding(.bottom, 4)
            .frame(maxWidth: Look.formWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The section System: the parts of macOS itself that Dexterity helps with, one page for each feature.
struct SystemSectionView: View {
    @ObservedObject var section: SystemSectionModel
    let app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            SectionHead(title: MainSection.system.title, pages: SystemPage.allCases, selected: section.page, name: { $0.title },
                        choose: { section.choose($0) }) { EmptyView() }
            SectionMessage()
            Form { page }
                .lookForm()
                .modifier(FansPresence(model: app.fans, on: section.page == .fans))
                // Each page begins at its top.
                .id(section.page)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Look.accentFill)
        .environmentObject(section.apps)
    }

    @ViewBuilder private var page: some View {
        switch section.page {
        case .keepAwake: KeepAwakeSettingsSections(model: app.keepAwake)
        case .macLoad: MacLoadSettingsSections(model: app.macLoad)
        case .fans: FansSettingsSections(model: app.fans)
        case .quickActions: QuickActionsSettingsSections(model: app.quickActions)
        case .radialMenu: RadialMenuSettingsSections(model: app.radialMenu)
        case .sound:
            AppVolumeSettingsSections(model: app.appVolume)
            MicrophoneSettingsSections(model: app.microphone)
        }
    }
}

/// The section General.
struct GeneralSectionView: View {
    let app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            SectionHead(title: MainSection.general.title)
            SectionMessage()
            Form {
                StartupSection()
                AppearanceSettingsSection()
                LanguageSettingsSection()
                UpdatesSettingsSection()
                DexSettingsSection()
                AppImportSection()
                UtilitiesSettingsSection()
                FilesSection()
            }
            .lookForm()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Look.accentFill)
        .environmentObject(app.language)
    }
}

private struct StartupSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let state = model.status.launchAtLogin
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
                .font(Look.noteFont)
                Button("Open Login Items Settings") { model.openLoginItemsSettings() }
            case .enabled, .disabled, .unavailable:
                Text("You can also change this in System Settings → General → Login Items.")
                    .font(Look.noteFont)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct FilesSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Files") {
            Text("Rules are also plain JSON files. Changes made there show up in the editor automatically.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            HStack {
                Button("Open Rules File") { model.openRulesFile() }
                Button("Open Config Folder") { model.openConfigFolder() }
            }
        }
    }
}

/// The section Permissions.
struct PermissionsSectionView: View {
    @ObservedObject var section: PermissionsSectionModel

    var body: some View {
        VStack(spacing: 0) {
            SectionHead(title: MainSection.permissions.title)
            SectionMessage()
            Form {
                AccessibilitySection()
                InputMonitoringSection(section: section)
            }
            .lookForm()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Look.accentFill)
    }
}

/// A permission's state. One that is not granted is a warning: only the sign has the colour.
private struct PermissionState: View {
    let granted: Bool
    let missing: Text

    var body: some View {
        LabeledContent("Status") {
            if granted {
                Text("granted")
            } else {
                WarningLabel { missing }
                    .foregroundStyle(Color.primary)
            }
        }
    }
}

private struct AccessibilitySection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Section(AccessibilityPane.current.name) {
            let single = model.status.accessibility == .someApps
            PermissionState(
                granted: model.status.accessibilityGranted && !single,
                missing: single ? Text("only single apps", comment: "Section Permissions: macOS allows Dexterity for single apps only, which is not enough.")
                    : Text("not granted"))
            Text("Needed for keyboard shortcuts, pressing keys, locking the screen, and closing, minimizing or moving windows. Trackpad gestures work without it.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            HStack {
                Button(String(localized: "Allow Access…", comment: "Button: asks macOS for the permission Dexterity needs, and shows how to give it.")) {
                    model.access.allow { openWindow(id: AccessWindow.id) }
                }
                Button("Open System Settings") { model.system.openPrivacySettings(.accessibility) }
            }
        }
    }
}

private struct InputMonitoringSection: View {
    @ObservedObject var section: PermissionsSectionModel
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Input Monitoring") {
            // No warning: nothing in Dexterity uses it today.
            LabeledContent("Status") { section.inputMonitoringGranted ? Text("granted") : Text("not granted") }
            Text("Not used yet. A later version may need it.", comment: "Section Permissions, under Input Monitoring: Dexterity works without this permission of macOS.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            HStack {
                Button("Request") { section.requestInputMonitoring() }
                Button("Open System Settings") { model.system.openPrivacySettings(.inputMonitoring) }
            }
        }
    }
}
