import DexterityCore
import Foundation

// Adapted from AI Hub Bar (AIHubBar/Services/KeepAwake.swift), MIT, Copyright (c) 2026 Oleh Demishev.

/// What the module "Keep Awake" uses from the engine. Main thread.
struct KeepAwakeHost {
    /// Where the hold by hand is kept (`ConfigFolderStore.keepAwakeHoldURL`): state, not configuration.
    var holdURL: URL
    /// Something the windows show changed. Never called while the module stops.
    var changed: () -> Void
}

/// The hold by hand on disk, so that it survives a restart.
struct KeepAwakeHoldStore {
    let url: URL

    /// The stored hold as it stands at `now`. One that is over, unreadable or too large is removed.
    func load(now: Date) -> KeepAwakeHold? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let hold = (try? ConfigFolderStore.readCapped(url))
            .flatMap { try? JSONDecoder().decode(KeepAwakeHold.self, from: $0) }?.standing(at: now)
        save(hold)
        return hold
    }

    func save(_ hold: KeepAwakeHold?) {
        guard let hold, let data = try? JSONEncoder().encode(hold) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? data.write(to: url, options: .atomic)
    }
}

/// The module "Keep Awake" (#172, ADR-0062 point 4): a power assertion while the hold by hand or a rule of its settings says so.
/// Off until the user switches it on; stopped, it holds nothing and observes nothing. Dexterity's Pause does not touch it. Main
/// thread only. Which apps were chosen is never logged, stored elsewhere or put in the status.
final class KeepAwakeModule: DexterityModule {
    static let moduleID = "keepawake"

    let id = KeepAwakeModule.moduleID
    var title: String { Loc.string("Keep awake", comment: "Action: keep the Mac from going to sleep by itself, for a time or until switched off. Also the feature's name. Use the macOS word for sleep.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false

    private let system: KeepAwakeSystem
    private var host: KeepAwakeHost?
    private var settings = KeepAwakeSettings()
    private var hold: KeepAwakeHold?
    private var reason: KeepAwakeReason?
    private var assertions: [KeepAwakeAssertion: UInt32] = [:]
    private var refused: Set<KeepAwakeAssertion> = []
    private var observing: Set<KeepAwakeEvent> = []
    private var published: KeepAwakeState?

    init(system: KeepAwakeSystem = NoKeepAwakeSystem()) {
        self.system = system
    }

    func start(context: ModuleContext) -> Bool {
        guard let host = context.keepAwake else { return false }
        self.host = host
        settings = KeepAwakeSettings(settings: context.settings)
        hold = KeepAwakeHoldStore(url: host.holdURL).load(now: system.now)
        published = nil
        isRunning = true
        look()
        return true
    }

    /// Lets go of everything. The stored hold stays, for the next start after Quit; the engine removes it when the module is
    /// switched off.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        for event in observing { system.observe(event, nil) }
        observing = []
        system.setTimer(nil) {}
        drop(.display)
        drop(.system)
        refused = []
        hold = nil
        reason = nil
        host = nil
        published = nil
    }

    /// The settings were saved, or the file changed. What still holds is not let go in between.
    func update(_ moduleSettings: ModuleSettings) {
        guard isRunning else { return }
        let next = KeepAwakeSettings(settings: moduleSettings)
        guard next != settings else { return }
        settings = next
        look()
    }

    func holdAwake(_ duration: KeepAwakeDuration) {
        guard isRunning, let host else { return }
        hold = .starting(duration, at: system.now)
        KeepAwakeHoldStore(url: host.holdURL).save(hold)
        look()
    }

    func releaseHold() {
        guard isRunning, let host else { return }
        hold = nil
        KeepAwakeHoldStore(url: host.holdURL).save(nil)
        look()
    }

    func perform(_ request: KeepAwakeRequest) {
        if let duration = request.duration { return holdAwake(duration) }
        if request == .toggle, hold?.standing(at: system.now) == nil { return holdAwake(.untilOff) }
        releaseHold()
    }

    var hasBattery: Bool { system.hasBattery }

    /// Whether a hold by hand stands and macOS refused it. The display alone refused is said in the menu.
    var holdIsRefused: Bool { hold != nil && refused.contains(.system) }

    var status: KeepAwakeStatus {
        let refused: Bool? = self.refused.isEmpty ? nil : true
        guard assertions[.system] != nil, let reason else { return KeepAwakeStatus(refused: refused) }
        if case .manual(let until) = reason { return KeepAwakeStatus(holds: true, kind: .manual, until: until, refused: refused) }
        return KeepAwakeStatus(holds: true, kind: reason.kind, refused: refused)
    }

    var state: KeepAwakeState {
        KeepAwakeState(enabled: isRunning, settings: settings, hold: hold, reason: reason, holds: assertions[.system] != nil,
                       holdsDisplay: assertions[.display] != nil, systemRefused: refused.contains(.system),
                       displayRefused: refused.contains(.display), hasBattery: hasBattery)
    }

    /// Looks at everything again: called at the start, on every event and after every change.
    private func look() {
        guard isRunning, let host else { return }
        let now = system.now
        if let current = hold {
            let standing = current.standing(at: now)
            if standing != current {
                hold = standing
                KeepAwakeHoldStore(url: host.holdURL).save(standing)
            }
        }
        let next = KeepAwakeRules.nextLook(hold: hold, now: now)
        // Observed before it is read, so that no change falls between the two.
        var wanted: Set<KeepAwakeEvent> = []
        if settings.whileOnPower { wanted.insert(.power) }
        if settings.whileExternalDisplay { wanted.insert(.displays) }
        if !settings.whileApps.isEmpty { wanted.insert(.apps) }
        if !wanted.isEmpty || next != nil { wanted.insert(.wakeAndClock) }
        for event in KeepAwakeEvent.allCases where wanted.contains(event) != observing.contains(event) {
            system.observe(event, wanted.contains(event) ? { [weak self] in self?.look() } : nil)
        }
        observing = wanted

        let situation = KeepAwakeSituation(
            onPower: settings.whileOnPower && system.onPower(),
            externalDisplay: settings.whileExternalDisplay && system.hasExternalDisplay(),
            runningApps: settings.whileApps.isEmpty ? [] : system.runningApps())
        reason = KeepAwakeRules.reason(hold: hold, settings: settings, situation: situation, now: now)
        system.setTimer(next) { [weak self] in self?.look() }

        if reason == nil {
            drop(.display)
            drop(.system)
            refused = []
        } else {
            take(.system)
            if settings.keepDisplayOn, assertions[.system] != nil {
                take(.display)
            } else {
                drop(.display)
                refused.remove(.display)
            }
        }
        let new = state
        guard new != published else { return }
        published = new
        host.changed()
    }

    /// At most one of each kind.
    private func take(_ kind: KeepAwakeAssertion) {
        guard assertions[kind] == nil else { return }
        if let id = system.take(kind) {
            assertions[kind] = id
            refused.remove(kind)
        } else {
            refused.insert(kind)
        }
    }

    private func drop(_ kind: KeepAwakeAssertion) {
        if let id = assertions.removeValue(forKey: kind) { system.release(id) }
    }
}
