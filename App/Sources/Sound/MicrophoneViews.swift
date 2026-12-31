import AppKit
import SwiftUI
import DexterityCore

/// "Microphone" (roadmap step 6, microphone tools), for the page Sound. It only sends commands (ADR-0003).
final class MicrophoneModel: ObservableObject {
    @Published private(set) var state = MicrophoneState()

    private unowned let app: AppModel

    init(app: AppModel) { self.app = app }

    func load() {
        guard case .microphone(let next) = app.engine.execute(.getMicrophone, from: .ui), next != state else { return }
        state = next
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: "microphone", enabled: enabled))
        load()
    }

    func save(_ settings: MicrophoneSettings) {
        app.run(.saveMicrophone(settings))
        load()
    }
}

struct MicrophoneSettingsSections: View {
    @ObservedObject var model: MicrophoneModel

    private var state: MicrophoneState { model.state }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { state.enabled }, set: { model.setEnabled($0) })) {
                Text("Microphone tools", comment: "Section System, page Sound: switch.")
            }
            if state.enabled {
                Toggle(isOn: Binding(get: { state.settings.sign }, set: { sign in
                    model.save(.init(sign: sign, holdKey: state.settings.holdKey))
                })) {
                    Text("Show a sign while the microphone is off", comment: "Section System, page Sound: switch.")
                }
                Picker(selection: Binding(get: { state.settings.holdKey }, set: { key in
                    model.save(.init(sign: state.settings.sign, holdKey: key))
                })) {
                    Text("Off", comment: "Section System, page Sound: no key for hold to talk.").tag(MicrophoneSettings.HoldKey.none)
                    Text("Right ⌘", comment: "Section System, page Sound: the right Command key.").tag(MicrophoneSettings.HoldKey.rightCommand)
                    Text("Right ⌥", comment: "Section System, page Sound: the right Option key.").tag(MicrophoneSettings.HoldKey.rightOption)
                    Text("fn / 🌐", comment: "Section System, page Sound: the Fn (Globe) key.").tag(MicrophoneSettings.HoldKey.function)
                } label: {
                    Text("Hold to talk", comment: "Section System, page Sound: picker of the key.")
                    Text("The microphone stays off and comes on while you hold the key.", comment: "Section System, page Sound: under the picker Hold to talk.")
                }
            }
        }
    }
}

/// The sign that the microphone is off: a small panel at the top right, over every app. It takes no click and no focus.
@MainActor
enum MicrophoneSignPanel {
    private static var panel: HintPanel?

    static func show(_ muted: Bool) {
        guard muted else {
            panel?.orderOut(nil)
            return
        }
        guard let screen = SequenceHintPanel.activeScreen() else { return }
        let panel = self.panel ?? HintPanel()
        self.panel = panel
        let area = screen.visibleFrame
        let fitted = PanelSizing.fit(MicrophoneSignView(), limit: NSSize(width: floor(area.width * 0.5), height: 80))
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel,
                          wrap: { SequenceHintPanel.makeBackground(around: $0, size: fitted.size) },
                          origin: { CGPoint(x: area.maxX - $0.width - 12, y: area.maxY - $0.height - 12) })
        panel.orderFrontRegardless()
    }
}

struct MicrophoneSignView: View {
    var body: some View {
        Label {
            Text("Microphone off", comment: "The sign on screen while the microphone is muted.")
        } icon: {
            Image(systemName: "mic.slash.fill").foregroundStyle(.red)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .fixedSize()
    }
}
