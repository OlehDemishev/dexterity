import DexterityCore

/// A sign while the microphone is off, and hold to talk (roadmap step 6). Off by default; holds no hook while stopped.
/// With a key chosen, the microphone is off until the key is held; stopping gives back what was before.
final class MicrophoneModule: DexterityModule {
    let id = "microphone"
    var title: String { Loc.string("Microphone", comment: "The name of the feature with the sign while muted and hold to talk.") }
    let requiredPermissions: [Permission] = [.accessibility]
    let enabledByDefault = false
    private(set) var isRunning = false

    /// True while the sign should be on screen.
    var onSign: ((Bool) -> Void)? {
        didSet { onSign?(showing) }
    }

    private let system: MicrophoneSystem
    private(set) var settings = MicrophoneSettings()
    private var showing = false
    private var mutedBefore: Bool?

    init(system: MicrophoneSystem) { self.system = system }

    func start(context: ModuleContext) -> Bool {
        begin(MicrophoneSettings(settings: context.settings))
        return true
    }

    func begin(_ settings: MicrophoneSettings) {
        isRunning = true
        system.watch { [weak self] in self?.update() }
        apply(settings)
    }

    func stop() {
        isRunning = false
        release()
        system.watch(nil)
        update()
    }

    func apply(_ settings: MicrophoneSettings) {
        self.settings = settings
        guard isRunning else { return }
        release()
        if settings.holdKey != .none {
            mutedBefore = system.isMuted()
            system.setMuted(true)
            system.watch(key: settings.holdKey) { [weak self] down in
                self?.system.setMuted(!down)
                self?.update()
            }
        }
        update()
    }

    private func release() {
        system.watch(key: .none, nil)
        if let mutedBefore { system.setMuted(mutedBefore) }
        mutedBefore = nil
    }

    private func update() {
        let show = isRunning && settings.sign && system.isMuted() == true
        guard show != showing else { return }
        showing = show
        onSign?(show)
    }
}
