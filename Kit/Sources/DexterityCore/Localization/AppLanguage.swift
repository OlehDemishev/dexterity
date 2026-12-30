import Foundation

/// The language choice in the section General (#51, ADR-0013 amendment of 2026-12-17).
///
/// It is the same setting as the per-app language in System Settings → General → Language & Region →
/// Applications: the `AppleLanguages` array in the app's own defaults domain (app.dexterity). macOS reads it
/// at launch to pick the app's localization, so a choice made in either place shows in the other, and a
/// change takes effect after a restart. "Same as macOS" removes the app's value; the global list
/// (`AppleLanguages` of the global domain) is only ever read, never written.
///
/// An app preference, not part of the config folder (ADR-0004): it belongs to macOS's mechanism and must
/// stay where System Settings looks for it. Not a `Command` either: only the settings window changes it.
///
/// Pure logic only: the app reads and writes the defaults and passes the values in, so tests never touch the
/// real defaults of app.dexterity.
public enum LanguageChoice: Hashable, Sendable {
    /// No value of our own: the app follows the Mac's list of preferred languages.
    case system
    /// One of `Loc.languages`, e.g. "de".
    case language(String)
}

public enum AppLanguage {
    /// The key macOS uses, in the app's own domain for the per-app language and in the global domain for the
    /// Mac's list.
    public static let defaultsKey = "AppleLanguages"

    /// "Same as macOS" first, then every supported language, ordered by its own name. A new language in
    /// `Loc.languages` shows up here without new code.
    public static var choices: [LanguageChoice] {
        let languages = Loc.languages.sorted {
            displayName(of: $0).compare(displayName(of: $1), options: [.caseInsensitive], locale: Locale(identifier: "en")) == .orderedAscending
        }
        return [.system] + languages.map { .language($0) }
    }

    /// A language under its own name, as its speakers write it at the start of a line: "Deutsch",
    /// "Français", "Українська". Never translated, so people find their language whatever the app's.
    public static func displayName(of code: String) -> String {
        let locale = Locale(identifier: code)
        guard let name = locale.localizedString(forLanguageCode: code), !name.isEmpty else { return code }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// "de-DE" → "de", "zh-Hans-CN" → "zh", "ru" → "ru".
    static func languageCode(_ identifier: String) -> String? {
        Locale.Language(identifier: identifier).languageCode?.identifier
    }

    /// The choice that the app's own `AppleLanguages` value means: nil or empty is "Same as macOS";
    /// otherwise the first entry Dexterity has a translation for, whatever its region ("de-DE" is German).
    /// A list with none of Dexterity's languages (someone wrote only "pt-BR") is English: the app's list
    /// hides the Mac's, so that is what the app shows, and "Same as macOS" can then be chosen to remove it.
    public static func choice(stored: [String]?) -> LanguageChoice {
        for identifier in stored ?? [] {
            if let code = languageCode(identifier), Loc.languages.contains(code) { return .language(code) }
        }
        return stored?.isEmpty == false ? .language("en") : .system
    }

    /// What to write into the app's domain for `choice`: nil means remove the key ("Same as macOS").
    ///
    /// The same shape System Settings writes (checked on macOS 27): the chosen language with the Mac's
    /// region ("uk-DE" on a Mac whose region is Germany), followed by the Mac's own list without that
    /// language, so a text missing in one language falls back the way the user would expect.
    /// Unlike System Settings, choosing the Mac's first language keeps an explicit value, so the choice the
    /// user just made stays on screen; the language shown is the same either way.
    public static func storedValue(for choice: LanguageChoice, globalLanguages: [String], region: String?) -> [String]? {
        guard case .language(let code) = choice else { return nil }
        let first = region.map { "\(code)-\($0)" } ?? code
        return [first] + globalLanguages.filter { languageCode($0) != code }
    }

    /// The language Dexterity's texts are in when it starts with these preferences: the app's own value if
    /// there is one, else the Mac's list; English if none of them is translated.
    public static func launchLanguage(stored: [String]?, globalLanguages: [String]) -> String {
        let preferences = (stored?.isEmpty == false ? stored : nil) ?? globalLanguages
        return Bundle.preferredLocalizations(from: Loc.languages, forPreferences: preferences).first ?? "en"
    }

    /// Whether the texts on screen (`running`, the language of this launch) differ from the ones the next
    /// launch would show. True after a change here or in System Settings, false again if it is undone.
    public static func needsRestart(running: String, stored: [String]?, globalLanguages: [String]) -> Bool {
        launchLanguage(stored: stored, globalLanguages: globalLanguages) != running
    }
}

/// Restarting Dexterity so a new language takes effect (#51).
///
/// The app quits the normal way (`NSApp.terminate`: the engine stops, hidutil remaps are cleared, files are
/// saved). Only once termination is certain (`willTerminate`) it starts this small helper, which waits until
/// the old process has exited and then opens the same app bundle again. `open` without `-n` never starts
/// a second copy. macOS can refuse for a moment while it still clears up the old process, so a failed `open`
/// is tried again; if the path is gone (the app was moved, or ran from a temporary place macOS gives apps
/// opened in Downloads), the app is looked up by its bundle id. The bundle is the same file in the same
/// place, so macOS keeps its Accessibility and Input Monitoring grants. If the old process does not exit within the time limit, nothing is opened.
public enum AppRelaunch {
    /// How long the helper waits for the old process, in tenths of a second (30 s).
    public static let waitLimit = 300

    /// The helper's executable and arguments. The process id and the bundle path are passed as arguments,
    /// never pasted into the script, so a path with quotes or spaces cannot change what runs.
    public static func helper(pid: Int32, bundlePath: String, bundleID: String, opener: String = "/usr/bin/open") -> (executable: String, arguments: [String]) {
        let script = """
        pid="$1"; app="$2"; opener="$3"; i=0
        while kill -0 "$pid" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -gt \(waitLimit) ]; then exit 1; fi
          sleep 0.1
        done
        for i in 1 2 3 4 5; do
          "$opener" "$app" && exit 0
          [ -e "$app" ] || break
          sleep 0.5
        done
        exec "$opener" -b "$4"
        """
        return ("/bin/sh", ["-c", script, "dexterity-relaunch", String(pid), bundlePath, opener, bundleID])
    }
}
