import SwiftUI
import DexterityCore

/// "App volume" (roadmap step 6), for the section System. It only sends commands (ADR-0003).
final class AppVolumeModel: ObservableObject {
    @Published private(set) var state = AppVolumeState()

    private unowned let app: AppModel

    init(app: AppModel) { self.app = app }

    func load() {
        guard case .appVolumes(let next) = app.engine.execute(.getAppVolumes, from: .ui), next != state else { return }
        state = next
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: "appvolume", enabled: enabled))
        load()
    }

    func set(_ setting: AppVolumeSettings.App, for bundleID: String) {
        app.run(.setAppVolume(bundleID: bundleID, app: setting))
        load()
    }
}

struct AppVolumeSettingsSections: View {
    @ObservedObject var model: AppVolumeModel

    private var state: AppVolumeState { model.state }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { state.enabled }, set: { model.setEnabled($0) })) {
                Text("A volume for each app", comment: "Section System, page Sound: switch.")
                Text("macOS asks to record system audio when you first change an app. Nothing is kept or sent. If an app goes silent, allow Dexterity in System Settings → Privacy & Security → Screen & System Audio Recording.", comment: "Section System, page Sound: under the switch. Use macOS's names.")
            }
            if !state.supported {
                WarningLabel(String(localized: "This needs macOS 14.2 or later.", comment: "Section System, page Sound: warning."))
            }
        }
        if state.enabled, state.supported {
            Section {
                if state.apps.isEmpty {
                    Text("No app is playing sound.", comment: "Section System, page Sound: the list is empty.")
                }
                ForEach(state.apps) { app in
                    row(app)
                }
                Button { model.load() } label: {
                    Text("Refresh", comment: "Section System, page Sound: button that reads the list of apps again.")
                }
            } header: {
                Text("Apps", comment: "Section System, page Sound: heading of the list of apps.")
            }
        }
    }

    @ViewBuilder private func row(_ app: AudioApp) -> some View {
        let setting = state.settings.apps[app.bundleID] ?? AppVolumeSettings.App()
        LabeledContent {
            VolumeSlider(volume: setting.volume) { volume in
                model.set(.init(volume: volume, output: setting.output), for: app.bundleID)
            }
            Picker(selection: Binding(get: { setting.output ?? "" }, set: { uid in
                model.set(.init(volume: setting.volume, output: uid.isEmpty ? nil : uid), for: app.bundleID)
            })) {
                Text("The Mac’s output", comment: "Section System, page Sound: the app plays where the Mac plays.").tag("")
                ForEach(state.outputs) { output in Text(verbatim: output.name).tag(output.uid) }
                // Chosen earlier and not connected now.
                if let uid = setting.output, !state.outputs.contains(where: { $0.uid == uid }) {
                    Text("Not connected", comment: "Section System, page Sound: the chosen output is not there.").tag(uid)
                }
            } label: {
                Text("Output", comment: "Section System, page Sound: picker of where an app plays.")
            }
            .labelsHidden()
            .fixedSize()
        } label: {
            Text(verbatim: app.name)
        }
    }
}

/// Saved when it is let go, not at every step of the drag.
private struct VolumeSlider: View {
    let volume: Double
    let change: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        HStack {
            Slider(value: Binding(get: { dragged ?? volume }, set: { dragged = $0 }), in: 0...1) { editing in
                if !editing, let value = dragged {
                    change(value)
                    dragged = nil
                }
            }
            .frame(width: 160)
            Text(verbatim: (dragged ?? volume).formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
    }
}
