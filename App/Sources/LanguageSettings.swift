import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Where the language value is kept. `stored` and `write` are the app's own value, `global` the Mac's list (only read).
struct LanguageStore {
    var stored: () -> [String]?
    var global: () -> [String]
    var write: ([String]?) -> Void

    /// In memory, for the checks: the Mac's preferences are neither read nor written.
    static func inMemory(_ value: [String]? = nil) -> LanguageStore {
        var kept = value
        return LanguageStore(stored: { kept }, global: { ["en"] }, write: { kept = $0 })
    }

    /// The app's own defaults domain. "Same as macOS" removes our value; the global list is never written.
    static var live: LanguageStore {
        let key = AppLanguage.defaultsKey as CFString
        return LanguageStore(
            stored: {
                CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
                // The app's own value only, never the global one it falls back to.
                return CFPreferencesCopyValue(key, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser,
                                              kCFPreferencesAnyHost) as? [String]
            },
            global: {
                // The Mac's list of preferred languages (System Settings → General → Language & Region).
                CFPreferencesCopyValue(key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                    as? [String] ?? []
            },
            write: { value in
                CFPreferencesSetValue(key, value as CFArray?, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser,
                                      kCFPreferencesAnyHost)
                CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
            })
    }
}

/// The language choice in the section General (#51, ADR-0013 amendment). The logic (choice ↔ stored value,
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

    private let store: LanguageStore

    init(store: LanguageStore) {
        self.store = store
        refresh()
    }

    /// Reads the value again: it may have been changed in System Settings while Dexterity runs.
    func refresh() {
        let stored = store.stored()
        let newChoice = AppLanguage.choice(stored: stored)
        let newRestart = AppLanguage.needsRestart(running: Loc.appLanguage, stored: stored, globalLanguages: store.global())
        if newChoice != choice { choice = newChoice }
        if newRestart != restartNeeded { restartNeeded = newRestart }
    }

    func choose(_ newChoice: LanguageChoice) {
        store.write(AppLanguage.storedValue(for: newChoice, globalLanguages: store.global(),
                                            region: Locale.autoupdatingCurrent.region?.identifier))
        refresh()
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

/// Work the user has not saved, found before restarting (#51). Never thrown away without a question.
struct RestartLoss: Equatable {
    /// A rule of the section Rules with unsaved changes, a new rule never saved included.
    var ruleDraft: UUID?
    /// A key of Keyboard → Keys whose actions were not saved.
    var key: UInt32?
    /// A snippet with unsaved changes, in the section Snippets.
    var snippet = false
    /// Words typed in the open Report a Problem window.
    var reportText = false

    static func find(_ model: AppModel) -> RestartLoss {
        RestartLoss(ruleDraft: model.editor.session.rows.first(where: { $0.state.hasUnsavedChanges })?.id,
                    key: model.keyboard.unsavedKeys.first,
                    snippet: model.snippets.isDirty,
                    reportText: model.problemReport.hasTypedText)
    }

    /// Everything that would be lost, each in a sentence of its own.
    var sentences: [Text] {
        var sentences: [Text] = []
        if ruleDraft != nil {
            sentences.append(Text("A rule has unsaved changes. A restart discards them.",
                                  comment: "Message of the question before restarting Dexterity: a rule was edited and not saved."))
        }
        if key != nil {
            sentences.append(Text("A key in Keyboard → Keys has unsaved actions. A restart discards them.",
                                  comment: "Message of the question before restarting Dexterity. “Keyboard → Keys” is a section of Dexterity's window and its page."))
        }
        if snippet {
            sentences.append(Text("A snippet has unsaved changes. A restart discards them.",
                                  comment: "Message of the question before restarting Dexterity: a snippet was edited and not saved."))
        }
        if reportText {
            sentences.append(Text("The Report a Problem window has text you typed. A restart discards it.",
                                  comment: "Message of the question before restarting Dexterity while a problem report is being written."))
        }
        return sentences
    }
}

/// The "Language" section of the section General.
struct LanguageSettingsSection: View {
    @EnvironmentObject var language: LanguageModel
    @EnvironmentObject var model: AppModel
    /// What a restart would lose, while the question is shown.
    @State private var loss: RestartLoss?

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
                .font(Look.noteFont)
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
            Text("Discard unsaved changes and restart?", comment: "Question before restarting Dexterity when a rule, a key, a snippet or a problem report has unsaved changes."),
            isPresented: Binding(get: { loss != nil }, set: { if !$0 { loss = nil } }),
            titleVisibility: .visible,
            presenting: loss
        ) { loss in
            Button("Discard Changes and Restart", role: .destructive) {
                // After the question's sheet is gone: AppKit may refuse to quit while one is open.
                DispatchQueue.main.async { model.system.restart(model) }
            }
            if let id = loss.ruleDraft {
                Button("Show Rule") {
                    self.loss = nil
                    model.editor.selection = id
                    model.mainWindow.showRules()
                }
            }
            if let key = loss.key {
                Button(String(localized: "Show Key", comment: "Button of the question before a restart: goes to the key whose actions were not saved.")) {
                    self.loss = nil
                    model.mainWindow.showKeyboard(.keys)
                    model.keyboard.selection = key
                }
            }
            if loss.snippet {
                Button(String(localized: "Show Snippet", comment: "Button of the question before a restart: goes to the snippet that was not saved.")) {
                    self.loss = nil
                    model.mainWindow.showSnippets()
                }
            }
        } message: { loss in
            loss.sentences.dropFirst().reduce(loss.sentences.first ?? Text(verbatim: "")) { $0 + Text(verbatim: "\n") + $1 }
        }
    }

    private func restart() {
        let found = RestartLoss.find(model)
        if found == RestartLoss() {
            model.system.restart(model)
        } else {
            loss = found
        }
    }
}
