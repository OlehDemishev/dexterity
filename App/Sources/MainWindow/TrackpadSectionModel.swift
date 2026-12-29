import AppKit
import Combine
import DexterityCore

/// The section Trackpad (#180, ADR-0064): the chosen page, and what is read while it is on screen. Only the page with the edges
/// reads something: which levels can change on this Mac.
final class TrackpadSectionModel: SectionPages<TrackpadPage> {
    /// Read on coming to the page, when the window comes to the front and when an app starts or quits: an app that answers the
    /// brightness keys may come or go (ADR-0038).
    @Published private(set) var levels: [SystemLevelInfo] = []
    private var appChanges: AnyCancellable?

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        super.init(page: .edges)
    }

    private var readsLevels: Bool { isOpen && page == .edges }

    /// Subscribed only while the levels are on screen.
    override func follow() {
        guard readsLevels != (appChanges != nil) else { return }
        guard readsLevels else { return appChanges = nil }
        let center = NSWorkspace.shared.notificationCenter
        appChanges = center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .sink { [weak self] _ in self?.read() }
    }

    override func show() { read() }
    override func cameBack() { read() }

    private func read() {
        guard readsLevels else { return }
        levels = app.systemLevels()
    }

    /// The rule shown for an edge: one that works in every app if there is one, else the first that is on.
    static func rule(for edge: TrackpadEdge, in rules: [Rule]) -> Rule? {
        let on = rules.filter { $0.enabled && $0.trigger == .trackpadEdgeSlide(edge: edge) && $0.followedLevel != nil }
        return on.first { ($0.onlyInApps ?? []).isEmpty } ?? on.first
    }
}
