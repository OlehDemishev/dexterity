import SwiftUI
import DexterityCore

/// The sections of the main window (#180, ADR-0064), in the order of the sidebar. Pure: AppCheck tests it. A section that is not yet
/// in this window opens what it was.
enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case overview, rules, trackpad, keyboard, snippets, shortcuts, system, general, permissions

    var id: String { rawValue }

    enum Group: CaseIterable {
        case top, input, mac, dexterity

        /// nil: the first entries have no heading.
        var title: String? {
            switch self {
            case .top: return nil
            case .input: return String(localized: "Input", comment: "Heading of a group of sections in the sidebar: trackpad, keyboard, snippets, shortcuts. A noun.")
            case .mac: return "Mac"
            case .dexterity: return "Dexterity"
            }
        }
    }

    /// Where a section that is not in this window is.
    enum Destination: Equatable {
        case here
        case window(String)
        case settings(SettingsTab)
    }

    var group: Group {
        switch self {
        case .overview, .rules: return .top
        case .trackpad, .keyboard, .snippets, .shortcuts: return .input
        case .system: return .mac
        case .general, .permissions: return .dexterity
        }
    }

    var title: String {
        switch self {
        case .overview: return String(localized: "Overview", comment: "Section of the main window: a tile for every feature.")
        case .rules: return String(localized: "Rules")
        case .trackpad: return String(localized: "Trackpad")
        case .keyboard: return String(localized: "Keyboard")
        case .snippets: return String(localized: "Snippets")
        case .shortcuts: return String(localized: "Keyboard Shortcuts")
        case .system: return String(localized: "System")
        case .general: return String(localized: "General")
        case .permissions: return String(localized: "Permissions")
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .rules: return "list.bullet"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .keyboard: return "keyboard"
        case .snippets: return "text.quote"
        case .shortcuts: return "command"
        case .system: return "desktopcomputer"
        case .general: return "gearshape"
        case .permissions: return "lock"
        }
    }

    var destination: Destination {
        switch self {
        case .overview, .rules: return .here
        case .keyboard: return .window(KeyboardWindow.id)
        case .snippets: return .window(SnippetsWindow.id)
        case .shortcuts: return .window(ShortcutsWindow.id)
        case .trackpad: return .settings(.gestures)
        case .system: return .settings(.system)
        case .general: return .settings(.general)
        case .permissions: return .settings(.permissions)
        }
    }

    /// The help tag, the one the toolbar button of the Rules window had.
    var help: String? {
        switch self {
        case .keyboard: return String(localized: "Click a key and choose what it does.", comment: "Tooltip of the Keyboard button in the Rules window.")
        case .snippets: return String(localized: "Texts that are inserted when you type their abbreviation.", comment: "Tooltip of the Snippets button in the Rules window.")
        case .shortcuts: return String(localized: "Every keyboard shortcut of Dexterity and macOS, with conflicts.", comment: "Tooltip of the Shortcuts button in the Rules window.")
        default: return nil
        }
    }
}

/// Which section the main window shows: Overview the first time after launch, later the last one shown. Lives as long as the app.
final class MainWindowModel: ObservableObject {
    @Published private(set) var section = MainSection.overview
    /// How wide the list of rules is, as dragged.
    @Published var listWidth: CGFloat = MainWindowModel.listWidths.lowerBound + 56

    static let listWidths: ClosedRange<CGFloat> = 280...440
    /// The sections that are in this window; the others open their old place.
    let ready: Set<MainSection>
    unowned let app: AppModel

    init(app: AppModel, ready: Set<MainSection> = [.overview, .rules]) {
        self.app = app
        self.ready = ready
    }

    var sections: [MainSection] { MainSection.allCases.filter { $0 != .overview || ready.contains($0) } }

    /// Whoever opens the window to show rules, a list or one rule of it calls this first. Opening or fronting the window is the
    /// caller's.
    func showRules() { _ = choose(.rules) }

    /// The menu's "Open Dexterity…".
    func showOverview() { _ = choose(.overview) }

    /// nil: the section is shown here now. Otherwise the view opens what is returned.
    func choose(_ next: MainSection) -> MainSection.Destination? {
        guard ready.contains(next) else { return next.destination }
        guard next != section else { return nil }
        // Leaving Rules ends what only its screen may record (ADR-0064 point 6).
        if section == .rules { app.editor.endRecordings() }
        // Leaving Overview ends what only its screen reads.
        if section == .overview { app.overview.leave() }
        section = next
        // What the Rules screen reads as it appears, also when the window was already open.
        if next == .rules { app.editor.rulesShown() }
        return nil
    }
}
