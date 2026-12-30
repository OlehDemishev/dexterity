import Combine
import Foundation
import DexterityCore

/// Keep awake (#172, ADR-0062), for the menu and the section System. It only sends commands (ADR-0003): `getKeepAwake` reads what
/// the engine has, `saveKeepAwake`, `holdAwake`, `releaseAwake` and `setModuleEnabled` change it.
final class KeepAwakeModel: ObservableObject {
    @Published private(set) var state = KeepAwakeState()

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []

    init(app: AppModel) {
        self.app = app
        // Something of it changed, or the module was switched elsewhere.
        app.$modules.removeDuplicates().map { _ in () }
            .merge(with: app.$status.map(\.keepAwakeRevision).removeDuplicates().map { _ in () })
            .dropFirst(2)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.load() } }
            .store(in: &cancellables)
        // From the first moment: a change made before would be made to empty settings and save those.
        load()
    }

    var settings: KeepAwakeSettings { state.settings }

    func load() {
        guard case .keepAwake(let next) = app.engine.execute(.getKeepAwake, from: .ui) else { return }
        if next != state { state = next }
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: "keepawake", enabled: enabled))
        load()
    }

    func change(_ edit: (inout KeepAwakeSettings) -> Void) {
        var next = settings
        edit(&next)
        guard next != settings else { return }
        app.run(.saveKeepAwake(settings: next))
        load()
    }

    func addApp(_ bundleID: String) {
        change { $0 = KeepAwakeSettings(whileOnPower: $0.whileOnPower, whileExternalDisplay: $0.whileExternalDisplay,
                                        whileApps: $0.whileApps + [bundleID], keepDisplayOn: $0.keepDisplayOn) }
    }

    func hold(_ duration: KeepAwakeDuration) {
        app.run(.holdAwake(duration: duration))
        load()
    }

    func release() {
        app.run(.releaseAwake)
        load()
    }

    /// What the menu says holds the Mac awake now, and how long still. `appName` turns a bundle id into the app's name.
    static func line(_ state: KeepAwakeState, now: Date, appName: (String) -> String) -> String {
        guard let reason = state.reason else {
            return String(localized: "The Mac sleeps as usual.", comment: "Menu, Keep Awake: nothing holds the Mac awake now.")
        }
        guard state.holds else {
            return String(localized: "macOS refused to keep the Mac awake.", comment: "Menu, Keep Awake: macOS did not accept the request that stops the Mac from going to sleep.")
        }
        switch reason {
        case .manual(until: nil):
            return String(localized: "Awake until you switch it off.", comment: "Menu, Keep Awake: the Mac is held awake by hand, with no end.")
        case .manual(until: let until?):
            let minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded(.up)))
            return String(localized: "Awake for \(minutes) more minutes.", comment: "Menu, Keep Awake: how long the Mac is still held awake. Plural.")
        case .power:
            return String(localized: "Awake: the Mac is on power.", comment: "Menu, Keep Awake: held awake because the Mac runs from its power adapter.")
        case .display:
            return String(localized: "Awake: an external display is connected.", comment: "Menu, Keep Awake: why the Mac is held awake.")
        case .app(let bundleID):
            return String(localized: "Awake: “\(appName(bundleID))” is running.", comment: "Menu, Keep Awake: held awake because a chosen app runs. The value is the app's name. Use the quotation marks of your language.")
        }
    }
}
