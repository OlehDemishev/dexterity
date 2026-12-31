import AppKit
import SwiftUI
import DexterityCore

/// The sections of the main window (#180, ADR-0064), in the order of the sidebar. Pure: AppCheck tests it.
enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case overview, rules, trackpad, keyboard, mouse, snippets, shortcuts, windows, system, general, permissions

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

    /// Where what a tile of Overview is about is.
    enum Destination: Equatable {
        /// The section, at the page it was left at.
        case here(MainSection)
        /// A page of the section Keyboard, Trackpad or System.
        case keyboard(KeyboardPage)
        case trackpad(TrackpadPage)
        case system(SystemPage)
    }

    var group: Group {
        switch self {
        case .overview, .rules: return .top
        case .trackpad, .keyboard, .snippets, .shortcuts: return .input
        case .windows, .system: return .mac
        case .mouse: return .input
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
        case .windows: return String(localized: "Windows", comment: "Section of the main window: windows of apps.")
        case .mouse: return String(localized: "Mouse", comment: "Section of the main window: a mouse.")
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
        case .windows: return "macwindow.on.rectangle"
        case .mouse: return "computermouse"
        case .system: return "desktopcomputer"
        case .general: return "gearshape"
        case .permissions: return "lock"
        }
    }

    /// Its colour in the styles that give each section one (ADR-0070).
    var hue: LookHue {
        switch self {
        case .overview, .trackpad, .mouse: return .blue
        case .rules, .shortcuts: return .purple
        case .keyboard, .windows: return .indigo
        case .snippets: return .pink
        case .system: return .orange
        case .general, .permissions: return .gray
        }
    }

    /// The help tag, the one the toolbar button of the Rules window had.
    var help: String? {
        switch self {
        case .keyboard: return String(localized: "Click a key and choose what it does.", comment: "Tooltip of the section Keyboard in the sidebar of the main window.")
        case .snippets: return String(localized: "Texts that are inserted when you type their abbreviation.", comment: "Tooltip of the Snippets button in the Rules window.")
        case .shortcuts: return String(localized: "Every keyboard shortcut of Dexterity and macOS, with conflicts.", comment: "Tooltip of the section Keyboard Shortcuts in the sidebar of the main window.")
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
    unowned let app: AppModel
    /// The main window is on screen or minimized: not closed. Read from the NSWindow (#31).
    private(set) var isWindowOpen = false
    private let tracker = SceneWindowTracker()
    /// The section Snippets is chosen and the window is open: its model holds the texts only then.
    private var snippetsOpen = false

    init(app: AppModel) {
        self.app = app
        tracker.onOpen = { [weak self] in self?.windowOpened() }
        tracker.onClose = { [weak self] in self?.windowClosed() }
    }

    // MARK: - The window

    /// The main window's NSWindow, once it has one. The section first, then the two editors: each follows the window itself.
    func attachWindow(_ window: NSWindow) {
        // Never restored by the system: the section Snippets shows texts that are kept nowhere but in snippets.json.
        window.isRestorable = false
        tracker.attach(window)
        app.editor.attachWindow(window)
        app.keyboard.editor.attachWindow(window)
    }

    func windowOpened() {
        isWindowOpen = true
        followSections()
    }

    func windowClosed() {
        isWindowOpen = false
        followSections()
    }

    /// The window became key or stopped being key (app inactive, window minimized, another window in front). Both editors hear
    /// it: each acts only for its own section.
    func windowActivityChanged(active: Bool) {
        app.editor.windowActivityChanged(active: active)
        app.keyboard.editor.windowActivityChanged(active: active)
        if active {
            app.trackpadSection.cameToFront()
            app.keyboardSection.cameToFront()
            app.systemSection.cameToFront()
            app.generalSection.cameToFront()
            app.permissionsSection.cameToFront()
            // macOS's settings may have changed meanwhile; nothing if the section is not open.
            app.shortcuts.refresh()
        }
    }

    /// A section is open exactly while it is chosen and the window is open.
    private func followSections() {
        app.trackpadSection.setOpen(isWindowOpen && section == .trackpad)
        app.keyboardSection.setOpen(isWindowOpen && section == .keyboard)
        app.systemSection.setOpen(isWindowOpen && section == .system)
        app.generalSection.setOpen(isWindowOpen && section == .general)
        app.permissionsSection.setOpen(isWindowOpen && section == .permissions)
        followSnippets()
        followShortcuts()
    }

    /// Opening reads the list and the installed apps; leaving drops the rows, the search and the filter.
    private func followShortcuts() {
        let open = isWindowOpen && section == .shortcuts
        guard open != app.shortcuts.isOpen else { return }
        if open {
            app.shortcuts.open()
            app.editor.apps.scan(extraBundleIDs: app.shortcuts.namedApps)
        } else {
            app.shortcuts.close()
        }
    }

    /// Opening reads the snippets and the installed apps; leaving drops the texts and an import under way. A draft with
    /// changes stays.
    private func followSnippets() {
        let open = isWindowOpen && section == .snippets
        guard open != snippetsOpen else { return }
        snippetsOpen = open
        if open {
            app.snippets.open()
            app.editor.apps.scan(extraBundleIDs: [])
        } else {
            app.snippetImport.cancel()
            app.snippets.close()
        }
    }

    /// Whoever opens the window to show rules, a list or one rule of it calls this first. Opening or fronting the window is the
    /// caller's.
    func showRules() { choose(.rules) }

    /// The menu's "Open Dexterity…".
    func showOverview() { choose(.overview) }

    /// "Settings…": the menu's gear and ⌘,. While a sheet (an import, the key remaps) is open over the window, the section stays:
    /// going away would end what the sheet is about.
    func showGeneral() {
        guard tracker.window?.attachedSheet == nil else { return }
        choose(.general)
    }

    /// The section Keyboard at one of its pages. Opening or fronting the window is the caller's.
    func showKeyboard(_ page: KeyboardPage) {
        app.keyboardSection.choose(page)
        choose(.keyboard)
    }

    /// The section Trackpad at one of its pages.
    func showTrackpad(_ page: TrackpadPage) {
        app.trackpadSection.choose(page)
        choose(.trackpad)
    }

    /// The section Snippets. `review`: at the snippets that wait for approval, asking first if a draft has changes.
    func showSnippets(review: Bool = false) {
        choose(.snippets)
        if review { app.snippets.request(.waiting) }
    }

    /// The section Keyboard Shortcuts.
    func showShortcuts() { choose(.shortcuts) }

    /// The section System at one of its pages.
    func showSystem(_ page: SystemPage) {
        app.systemSection.choose(page)
        choose(.system)
    }

    /// The section Trackpad's "Show Rules": the section Rules with the chip of trackpad rules, nothing searched for.
    func showTrackpadRules() {
        app.editor.clearFilter()
        app.editor.filter = .trackpad
        showRules()
    }

    /// Goes where a tile of Overview leads.
    func follow(_ destination: MainSection.Destination) {
        switch destination {
        case .here(let section): choose(section)
        case .keyboard(let page): showKeyboard(page)
        case .trackpad(let page): showTrackpad(page)
        case .system(let page): showSystem(page)
        }
    }

    func choose(_ next: MainSection) {
        guard next != section else { return }
        // Leaving Rules ends what only its screen may record (ADR-0064 point 6).
        if section == .rules { app.editor.endRecordings() }
        // Leaving Overview ends what only its screen reads.
        if section == .overview { app.overview.leave() }
        section = next
        // What the Rules screen reads as it appears, also when the window was already open.
        if next == .rules { app.editor.screenShown() }
        followSections()
    }
}
