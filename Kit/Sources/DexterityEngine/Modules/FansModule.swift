import DexterityCore
import Foundation

/// What the module "Fans" uses from the engine. Main thread.
struct FansHost {
    /// Whether the page that shows the fans is on screen, and whether the Mac or its display sleeps, as the module starts.
    var onScreen: Bool
    var asleep: Bool
    /// A new reading, or none any more. Never called while the module stops.
    var changed: () -> Void
}

/// The module "Fans" (ADR-0065), the part that reads: speeds and temperatures, every 2 s while they are on screen, on a queue of
/// its own. Off until the user switches it on; otherwise no timer and nothing read. Nothing here writes to a fan.
final class FansModule: DexterityModule {
    static let moduleID = "fans"
    static let interval: TimeInterval = 2

    let id = FansModule.moduleID
    var title: String { Loc.string("Fans", comment: "Name of the feature that shows the Mac's fan speeds and temperatures: in a tile of the Overview and as a page of the section System.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false
    /// The newest reading, main thread.
    private(set) var latest: FanHardwareReading?

    let queue = DispatchQueue(label: "app.dexterity.fans", qos: .utility)
    private let system: FanReading
    private var timer: DispatchSourceTimer?
    private var host: FansHost?
    private var onScreen = false
    private var asleep = false
    /// Which run of the reading is current: set on main, read on the queue, so nothing of an earlier one arrives.
    private let generation = Atomic(0)

    init(system: FanReading = NoFanReading()) {
        self.system = system
    }

    var isReading: Bool { timer != nil }

    func start(context: ModuleContext) -> Bool {
        guard let host = context.fans else { return false }
        self.host = host
        onScreen = host.onScreen
        asleep = host.asleep
        isRunning = true
        update()
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        host = nil
        update()
    }

    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {}

    func setOnScreen(_ active: Bool) {
        onScreen = active
        update()
    }

    func setAsleep(_ sleeping: Bool) {
        asleep = sleeping
        update()
    }

    private func update() {
        let wanted = isRunning && onScreen && !asleep
        guard wanted != (timer != nil) else { return }
        let run = generation.value + 1
        generation.set(run)
        if wanted {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self, system, generation] in
                guard generation.value == run else { return }
                let reading = system.read()
                DispatchQueue.main.async {
                    guard let self, generation.value == run else { return }
                    self.latest = reading
                    self.host?.changed()
                }
            }
            self.timer = timer
            timer.resume()
        } else {
            timer?.cancel()
            timer = nil
            // Shown and forgotten.
            latest = nil
            host?.changed()
        }
    }
}
