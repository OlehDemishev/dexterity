import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The language choice in Settings → General (#51, ADR-0013 amendment). The logic (choice ↔ stored value,
/// regions, "does this need a restart?") is `AppLanguage` in DexterityCore; this file only reads and
/// writes the defaults and shows the section.
///
/// UI-only, like updates: not a `Command`, so no url, http or mcp transport can change the language.
/// The value is `AppleLanguages` in the app's own defaults domain, where System Settings → General →
/// Language & Region → Applications keeps the per-app language: one setting, two places to change it.
@MainActor
final class LanguageModel: ObservableObject {
    @Published private(set) var choice: LanguageChoice = .system
    /// The texts on screen are not in the language the next launch would use.
    @Published private(set) var restartNeeded = false

    private let key = AppLanguage.defaultsKey as CFString
    private let domain = kCFPreferencesCurrentApplication

    init() {
        refresh()
    }

    /// Reads the value again: it may have been changed in System Settings while Dexterity runs.
    func refresh() {
        CFPreferencesAppSynchronize(domain)
        let stored = storedValue()
        let newChoice = AppLanguage.choice(stored: stored)
        let newRestart = AppLanguage.needsRestart(running: Loc.appLanguage, stored: stored, globalLanguages: globalLanguages())
        if newChoice != choice { choice = newChoice }
        if newRestart != restartNeeded { restartNeeded = newRestart }
    }

    func choose(_ newChoice: LanguageChoice) {
        let value = AppLanguage.storedValue(for: newChoice, globalLanguages: globalLanguages(),
                                            region: Locale.autoupdatingCurrent.region?.identifier)
        // Only the app's own domain. "Same as macOS" removes our value; the global list is never written.
        CFPreferencesSetValue(key, value as CFArray?, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesAppSynchronize(domain)
        refresh()
    }

    /// The app's own value only, never the global one it falls back to.
    private func storedValue() -> [String]? {
        CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
    }

    /// The Mac's list of preferred languages (System Settings → General → Language & Region).
    private func globalLanguages() -> [String] {
        CFPreferencesCopyValue(key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            as? [String] ?? []
    }
}

/// Quits Dexterity the normal way and opens it again (#51). See `AppRelaunch`.
@MainActor
enum AppRestart {
    private static var observer: NSObjectProtocol?

    static func now(model: AppModel) {
        model.prepareForRestart()
        let pid = ProcessInfo.processInfo.processIdentifier
        let bundlePath = Bundle.main.bundleURL.path
        // One helper at most, even if an earlier try did not quit.
        if let observer { NotificationCenter.default.removeObserver(observer) }
        // Started only once quitting is certain, so a cancelled quit never leaves a helper behind.
        // `queue: nil`: runs on the posting (main) thread, before the app exits.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            let spec = AppRelaunch.helper(pid: pid, bundlePath: bundlePath,
                                          bundleID: Bundle.main.bundleIdentifier ?? "app.dexterity")
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: spec.executable)
            helper.arguments = spec.arguments
            helper.standardInput = FileHandle.nullDevice
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            do {
                try helper.run()
            } catch {
                dexLog("Dexterity: could not start the relaunch helper: \(error.localizedDescription)")
            }
        }
        // The engine stops on the same notification (AppModel): hidutil remaps cleared, taps closed.
        NSApp.terminate(nil)
        // Still here: something stopped the quit. A later, ordinary Quit must not open Dexterity again.
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

/// The "Language" section of Settings → General.
struct LanguageSettingsSection: View {
    @EnvironmentObject var language: LanguageModel
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    /// What a restart would lose, while the question is shown.
    @State private var loss: RestartLoss?

    /// Work the user has not saved, found before restarting (#51). Never thrown away without a question.
    struct RestartLoss: Equatable {
        /// A rule in the Rules window with unsaved changes, a new rule never saved included.
        var ruleDraft: UUID?
        /// Words typed in the open Report a Problem window.
        var reportText = false
    }

    var body: some View {
        Section("Language") {
            Picker("Language", selection: Binding(
                get: { language.choice },
                set: { language.choose($0) }
            )) {
                ForEach(AppLanguage.choices, id: \.self) { choice in
                    switch choice {
                    case .system:
                        Text("Same as macOS", comment: "Language picker entry: no language of its own, Dexterity follows the Mac's language.")
                            .tag(choice)
                    case .language(let code):
                        // Each language under its own name, so people find theirs whatever the app's language.
                        Text(verbatim: AppLanguage.displayName(of: code))
                            .tag(choice)
                    }
                }
            }
            Text("You can also change this in System Settings → General → Language & Region → Applications.",
                 comment: "Under the language picker. Use the macOS names of these settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if language.restartNeeded {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "arrow.clockwise.circle")
                        .foregroundStyle(.secondary)
                    Text("Dexterity uses the new language after a restart. Your rules and permissions stay as they are.",
                         comment: "Shown after the language was changed. Texts are loaded at launch.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Restart Dexterity") { restart() }
                }
            }
        }
        .confirmationDialog(
            Text("Discard unsaved changes and restart?", comment: "Question before restarting Dexterity when a rule or a problem report has unsaved changes."),
            isPresented: Binding(get: { loss != nil }, set: { if !$0 { loss = nil } }),
            titleVisibility: .visible,
            presenting: loss
        ) { loss in
            Button("Discard Changes and Restart", role: .destructive) {
                // After the question's sheet is gone: AppKit may refuse to quit while one is open.
                DispatchQueue.main.async { AppRestart.now(model: model) }
            }
            if let id = loss.ruleDraft {
                Button("Show Rule") {
                    model.mainWindow.showRules()
                    model.editor.selection = id
                    self.loss = nil
                    openWindow(id: MainWindow.id)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        } message: { loss in
            // Everything that would be lost, each in a sentence of its own.
            let rule = Text("A rule in the Rules window has unsaved changes. A restart discards them.")
            let report = Text("The Report a Problem window has text you typed. A restart discards it.",
                     comment: "Message of the question before restarting Dexterity while a problem report is being written.")
            if loss.ruleDraft != nil && loss.reportText {
                rule + Text(verbatim: "\n") + report
            } else if loss.reportText {
                report
            } else {
                rule
            }
        }
        // On open, on switching back to this tab and after a change in System Settings.
        .onAppear { language.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            language.refresh()
        }
    }

    private func restart() {
        let found = RestartLoss(ruleDraft: model.editor.session.rows.first(where: { $0.state.hasUnsavedChanges })?.id,
                                reportText: model.problemReport.hasTypedText)
        if found == RestartLoss() {
            AppRestart.now(model: model)
        } else {
            loss = found
        }
    }
}
