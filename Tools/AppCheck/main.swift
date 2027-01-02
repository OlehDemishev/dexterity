import AppKit
import Foundation

// AppCheck (#134): drives the app's REAL models (the rule editor on an AppModel) on an engine with fakes in a temp folder. No window,
// no key, no permission; the real configuration, the keychain and the defaults domain are never touched. Runs in check.sh and CI.
//
//   AppCheck [name-filter]
//
// Adding a case (another branch): write a `Check` in a file of this folder (see RecordingChecks.swift) and add its list to
// `allChecks` below. A check gets a fresh `Harness`; `h.expect(condition, "what is wrong")` records a failure with a message.
// A command that is sent from inside itself over and over shows up as a failure too (`Harness.finish`), not as a crashed process.

// A list of lists, not a chain of +: CI's older compiler gives up on a long one.
let allChecks: [Check] = ([
    recordingChecks, complexRulesChecks, snippetChecks, shortcutChecks, shortcutSectionChecks, layoutChecks, keyboardChecks,
    keyboardReviewChecks, keyboardSectionChecks, accessChecks, cleaningChecks, mouseLayerChecks, macroChecks, keepAwakeChecks, macLoadChecks,
    quickActionsChecks, menuChecks, mainWindowChecks, overviewChecks, trackpadSectionChecks, snippetSectionChecks,
    settingsSectionChecks, outsideRunChecks, menuShortcutsChecks, lookStyleChecks,
    utilitiesChecks
] as [[Check]]).flatMap { $0 }

@MainActor
func runAll() -> Int32 {
    _ = NSApplication.shared
    NSApplication.shared.setActivationPolicy(.prohibited)
    // `-Key value` pairs are the defaults domain of the arguments (a language for --render), not a filter.
    var arguments: [String] = []
    var rest = CommandLine.arguments.dropFirst()
    while let next = rest.popFirst() {
        if next.hasPrefix("-"), !next.hasPrefix("--") { _ = rest.popFirst() } else { arguments.append(next) }
    }
    if arguments.first == "--render", arguments.count < 2 {
        print("--render needs a folder")
        return 1
    }
    if arguments.first == "--render", arguments.count > 1 {
        // `--render DIR styles` draws Overview, Rules, Trackpad, General and the menu in every style (ADR-0070).
        if arguments.dropFirst(2).first == "styles" { return renderStyles(into: arguments[1]) }
        // `--render DIR scale` draws every section and the menu at 100 % and the largest scale.
        if arguments.dropFirst(2).first == "scale" { return renderScale(into: arguments[1]) }
        // `--render DIR snippets` draws the section Snippets and the import sheet alone.
        if arguments.dropFirst(2).first == "snippets" {
            for dark in [false, true] { _ = renderSnippetWindows(into: arguments[1], dark: dark) }
            return 0
        }
        // `--render DIR shortcuts` draws the section Keyboard Shortcuts alone.
        if arguments.dropFirst(2).first == "shortcuts" {
            for dark in [false, true] { _ = renderShortcutsSection(into: arguments[1], dark: dark) }
            return 0
        }
        // `--render DIR keyboard` draws the section Keyboard alone.
        if arguments.dropFirst(2).first == "keyboard" {
            for dark in [false, true] { _ = renderKeyboardViews(into: arguments[1], dark: dark) }
            return 0
        }
        // `--render DIR trackpad` draws the section Trackpad alone.
        if arguments.dropFirst(2).first == "trackpad" {
            for dark in [false, true] { _ = renderTrackpadViews(into: arguments[1], dark: dark) }
            return 0
        }
        // `--render DIR utilities` draws the small windows, the radial menu and where they are reached from.
        if arguments.dropFirst(2).first == "utilities" {
            for dark in [false, true] { _ = renderUtilityViews(into: arguments[1], dark: dark) }
            return 0
        }
        // `--render DIR settings` draws the sections System, General and Permissions alone.
        if arguments.dropFirst(2).first == "settings" {
            for dark in [false, true] { _ = renderSettingsSections(into: arguments[1], dark: dark) }
            return 0
        }
        // `--render DIR menushortcuts` draws the page and the panel of menu shortcuts alone.
        if arguments.dropFirst(2).first == "menushortcuts" {
            for dark in [false, true] { _ = renderMenuShortcuts(into: arguments[1], dark: dark) }
            return 0
        }
        // `--render DIR window` draws the main window's pictures alone (#180).
        if arguments.dropFirst(2).first == "window" {
            for dark in [false, true] {
                _ = renderMainWindow(into: arguments[1], dark: dark)
                _ = renderOverview(into: arguments[1], dark: dark)
                _ = renderKeyboardViews(into: arguments[1], dark: dark)
                _ = renderTrackpadViews(into: arguments[1], dark: dark)
                _ = renderShortcutsSection(into: arguments[1], dark: dark)
                _ = renderSettingsSections(into: arguments[1], dark: dark)
            }
            return 0
        }
        for dark in [false, true] {
            _ = renderSnippetWindows(into: arguments[1], dark: dark)
            _ = renderShortcutsSection(into: arguments[1], dark: dark)
            _ = renderWarnings(into: arguments[1], dark: dark)
            _ = renderLayoutViews(into: arguments[1], dark: dark)
            _ = renderKeyboardViews(into: arguments[1], dark: dark)
            _ = renderAccessWindow(into: arguments[1], dark: dark)
            _ = renderCleaning(into: arguments[1], dark: dark)
            _ = renderQuitProtection(into: arguments[1], dark: dark)
            _ = renderMouseLayers(into: arguments[1], dark: dark)
            _ = renderMacroEditor(into: arguments[1], dark: dark)
            _ = renderKeepAwake(into: arguments[1], dark: dark)
            _ = renderMacLoad(into: arguments[1], dark: dark)
            _ = renderQuickActions(into: arguments[1], dark: dark)
            _ = renderMenu(into: arguments[1], dark: dark)
            _ = renderMainWindow(into: arguments[1], dark: dark)
            _ = renderOverview(into: arguments[1], dark: dark)
            _ = renderTrackpadViews(into: arguments[1], dark: dark)
            _ = renderSettingsSections(into: arguments[1], dark: dark)
            _ = renderMenuShortcuts(into: arguments[1], dark: dark)
            _ = renderUtilityViews(into: arguments[1], dark: dark)
        }
        return 0
    }
    let filter = arguments.first
    var failed = 0, ran = 0
    for check in allChecks where filter == nil || check.name.contains(filter!) {
        ran += 1
        let harness = Harness()
        check.body(harness)
        let problems = harness.finish()
        harness.tearDown()
        if problems.isEmpty {
            print("ok   \(check.name)")
        } else {
            failed += 1
            print("FAIL \(check.name)")
            for problem in problems { print("     - \(problem)") }
        }
    }
    // A filter that matches nothing checks nothing: that is not a success.
    guard ran > 0 else {
        print("AppCheck: FAIL, no check matches the filter")
        return 1
    }
    print(failed == 0 ? "AppCheck: \(ran) checks passed" : "AppCheck: \(failed) of \(ran) checks FAILED")
    return failed == 0 ? 0 : 1
}

exit(MainActor.assumeIsolated { runAll() })
