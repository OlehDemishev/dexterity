import Foundation
import DexterityCore

/// The sections of the menu, in the order of the strip (#175, ADR-0063). A new one (Clipboard …) goes here, and only when
/// it does something.
enum MenuSection: CaseIterable {
    case now, keyboard, touches, mac

    /// The module a section belongs to; nil: always there. A module that is off has no section.
    var moduleID: String? {
        switch self {
        case .now: return nil
        case .keyboard: return "keyboard"
        case .touches: return "trackpad"
        case .mac: return "macload"
        }
    }

    /// While the engine has not said which modules there are, the section of a module that is on by itself is there.
    static func moduleOn(_ id: String?, _ modules: [ModuleInfo]) -> Bool {
        guard let id else { return true }
        return modules.first { $0.id == id }?.enabled ?? (id != "macload")
    }

    static func visible(_ modules: [ModuleInfo]) -> [MenuSection] {
        allCases.filter { moduleOn($0.moduleID, modules) }
    }
}

/// What the menu remembers while Dexterity runs: the chosen section. Not in a file and not in UserDefaults.
final class MenuModel: ObservableObject {
    @Published var section = MenuSection.now

    /// The section that is drawn: the chosen one, or Now if its module was switched off.
    func shown(_ modules: [ModuleInfo]) -> MenuSection {
        MenuSection.visible(modules).contains(section) ? section : .now
    }
}

/// One thing that needs the user. The one list behind the warning rows of Now and the dot on its icon, so that the two cannot
/// disagree. An update that waits, a mode that is on and a recording are not warnings.
enum MenuWarning: Hashable {
    case gestureCheckHoldsRules
    case accessMissing
    case keyboardNeedsAccess
    case keyRemaps(String)
    case configError(String)
    case unreadableRules([String])
    case waitingRules(Int)
    case waitingSnippets(Int)
    case crashReport
    case updatesFailed(String)
    /// The Mac or its display. Said in the Keep Awake card, not in a row of its own.
    case keepAwakeRefused
    case message(String)

    /// - Parameters:
    ///   - notice: the message that only says something went well (a saved recording): shown, but no warning.
    ///   - updaterFailure: why the updater could not start.
    static func list(status: EngineStatus, modules: [ModuleInfo], message: String?, notice: String?,
                     updaterFailure: String?) -> [MenuWarning] {
        var list: [MenuWarning] = []
        if status.rulesHeldByGestureCheck == true { list.append(.gestureCheckHoldsRules) }
        if !status.accessibilityGranted { list.append(.accessMissing) }
        // A keyboard module that the user switched off needs nothing.
        if !status.keyboardTapActive, MenuSection.moduleOn("keyboard", modules) { list.append(.keyboardNeedsAccess) }
        if let problem = status.keyRemapProblem { list.append(.keyRemaps(problem)) }
        if let error = status.configError { list.append(.configError(error)) }
        if !status.unreadableRules.isEmpty { list.append(.unreadableRules(status.unreadableRules)) }
        if status.waitingRules > 0 { list.append(.waitingRules(status.waitingRules)) }
        if let waiting = status.waitingSnippets, waiting > 0 { list.append(.waitingSnippets(waiting)) }
        if status.crashReportPending { list.append(.crashReport) }
        if let updaterFailure { list.append(.updatesFailed(updaterFailure)) }
        if status.keepAwake?.refused == true { list.append(.keepAwakeRefused) }
        if let message, message != notice { list.append(.message(message)) }
        return list
    }
}

/// What the Keep Awake card offers for a state.
enum KeepAwakeChoice {
    /// The length of the hold by hand that is on, if the hold says which it is. A rule that holds marks none.
    static func marked(_ state: KeepAwakeState, now: Date) -> KeepAwakeDuration? {
        state.hold?.standing(at: now)?.duration
    }

    /// Only a hold by hand can be ended from the menu; a rule that holds (power, display, app) is not ended by a button.
    static func offersEnd(_ state: KeepAwakeState) -> Bool { state.hold != nil }
}
