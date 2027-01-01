import XCTest
@testable import DexterityCore

/// The self-audit attack of the pre-release security pass (#11, docs/SECURITY-AUDIT.md), as tests so it
/// repeats on every run: every command on every transport, links that run code, profile names that leave
/// rules/, and a hostile crash log trying to break out of the public issue's layout.
final class SecurityAuditTests: XCTestCase {
    private let tap = Trigger.trackpadTap(fingers: 4)

    /// Every case of `Command` by name. `caseName` maps each command to one of these with a switch that has
    /// no `default`, so a new command does not compile until it gets a name here, and then
    /// `testEveryCommandCaseHasASample` fails until `everyCommand` holds a sample of it.
    private enum CaseName: CaseIterable {
        case getStatus, listRules, listModules, listSystemGestures, runRule, runActions, upsertRule, deleteRule
        case setRuleEnabled, setModuleEnabled, updateGestureSettings, setPaused, reloadConfig
        case startTouchRecording, stopTouchRecording, setLaunchAtLogin, startTriggerRecording
        case cancelTriggerRecording, getProblemReport, markCrashReportShown, listUnreadableRules
        case deleteUnreadableRule, listWaitingRules, approveRules, listSystemLevels, setTouchVisualizer
        case setGestureCheck, saveGestureCheck
        case listShapes, startShapeRecording, cancelShapeRecording, saveShape, deleteShape
        case listKeyRemaps, refreshKeyboards, saveKeyRemaps, getHyperSuper, saveHyperSuper, getKeyPresses, saveKeyPresses, getLayers, saveLayers
        case getQuitProtection, saveQuitProtection
        case getCleaningLock, saveCleaningLock, startCleaningLock, endCleaningLock
        case getVariables, turnAllVariablesOff
        case listSnippets, saveSnippet, deleteSnippet, setSnippetEnabled, approveSnippets, importSnippets, importRules
        case insertSnippetFromMenu, closeSnippetMenu
        case listShortcuts, listKeyboardLayouts, getFunctionKeys, requestAccessibility
        case getLayoutSettings, saveLayoutSettings
        case getMenuShortcutsSettings, saveMenuShortcutsSettings
        case getKeepAwake, saveKeepAwake, holdAwake, releaseAwake
        case getMacLoad, saveMacLoad, setMacSectionOnScreen
        case getFans, setFansOnScreen, setFanControl, setFanProfile, checkFans, allowFanHelper, toggleFanBoost, saveFanPresets, getWindowSettings, saveWindowSettings, getWindowLayouts, saveWindowLayout, deleteWindowLayout, setWindowLayoutAutomatic, setWindowLayoutOpensApps, restoreWindowLayout, getScrollSettings, saveScrollSettings, getAppVolumes, setAppVolume, getMicrophone, saveMicrophone, getRadialMenu, saveRadialMenu, runRadialItem
        case getPointerSettings, savePointerSettings
        case getQuickActions, saveQuickActions, performQuickAction, dismissQuickNotice, confirmEmptyTrash, cancelEmptyTrash
        case startMacroRecording, stopMacroRecording, cancelMacroRecording, getMacroRecording
    }

    private func caseName(_ command: Command) -> CaseName {
        switch command {
        case .getStatus: return .getStatus
        case .listRules: return .listRules
        case .listModules: return .listModules
        case .listSystemGestures: return .listSystemGestures
        case .runRule: return .runRule
        case .runActions: return .runActions
        case .upsertRule: return .upsertRule
        case .deleteRule: return .deleteRule
        case .setRuleEnabled: return .setRuleEnabled
        case .setModuleEnabled: return .setModuleEnabled
        case .updateGestureSettings: return .updateGestureSettings
        case .setPaused: return .setPaused
        case .reloadConfig: return .reloadConfig
        case .startTouchRecording: return .startTouchRecording
        case .stopTouchRecording: return .stopTouchRecording
        case .setLaunchAtLogin: return .setLaunchAtLogin
        case .startTriggerRecording: return .startTriggerRecording
        case .cancelTriggerRecording: return .cancelTriggerRecording
        case .getProblemReport: return .getProblemReport
        case .markCrashReportShown: return .markCrashReportShown
        case .listUnreadableRules: return .listUnreadableRules
        case .deleteUnreadableRule: return .deleteUnreadableRule
        case .listWaitingRules: return .listWaitingRules
        case .approveRules: return .approveRules
        case .listSystemLevels: return .listSystemLevels
        case .setTouchVisualizer: return .setTouchVisualizer
        case .setGestureCheck: return .setGestureCheck
        case .saveGestureCheck: return .saveGestureCheck
        case .listShapes: return .listShapes
        case .startShapeRecording: return .startShapeRecording
        case .cancelShapeRecording: return .cancelShapeRecording
        case .saveShape: return .saveShape
        case .deleteShape: return .deleteShape
        case .listKeyRemaps: return .listKeyRemaps
        case .refreshKeyboards: return .refreshKeyboards
        case .saveKeyRemaps: return .saveKeyRemaps
        case .getHyperSuper: return .getHyperSuper
        case .saveHyperSuper: return .saveHyperSuper
        case .getKeyPresses: return .getKeyPresses
        case .saveKeyPresses: return .saveKeyPresses
        case .getLayers: return .getLayers
        case .saveLayers: return .saveLayers
        case .getQuitProtection: return .getQuitProtection
        case .saveQuitProtection: return .saveQuitProtection
        case .getCleaningLock: return .getCleaningLock
        case .saveCleaningLock: return .saveCleaningLock
        case .startCleaningLock: return .startCleaningLock
        case .endCleaningLock: return .endCleaningLock
        case .getVariables: return .getVariables
        case .turnAllVariablesOff: return .turnAllVariablesOff
        case .listSnippets: return .listSnippets
        case .saveSnippet: return .saveSnippet
        case .deleteSnippet: return .deleteSnippet
        case .setSnippetEnabled: return .setSnippetEnabled
        case .approveSnippets: return .approveSnippets
        case .importSnippets: return .importSnippets
        case .importRules: return .importRules
        case .insertSnippetFromMenu: return .insertSnippetFromMenu
        case .closeSnippetMenu: return .closeSnippetMenu
        case .listShortcuts: return .listShortcuts
        case .listKeyboardLayouts: return .listKeyboardLayouts
        case .getLayoutSettings: return .getLayoutSettings
        case .saveLayoutSettings: return .saveLayoutSettings
        case .getKeepAwake: return .getKeepAwake
        case .saveKeepAwake: return .saveKeepAwake
        case .holdAwake: return .holdAwake
        case .releaseAwake: return .releaseAwake
        case .getMacLoad: return .getMacLoad
        case .getMenuShortcutsSettings: return .getMenuShortcutsSettings
        case .saveMenuShortcutsSettings: return .saveMenuShortcutsSettings
        case .saveMacLoad: return .saveMacLoad
        case .setMacSectionOnScreen: return .setMacSectionOnScreen
        case .getFans: return .getFans
        case .setFanControl: return .setFanControl
        case .setFanProfile: return .setFanProfile
        case .checkFans: return .checkFans
        case .toggleFanBoost: return .toggleFanBoost
        case .getWindowSettings: return .getWindowSettings
        case .saveWindowSettings: return .saveWindowSettings
        case .getWindowLayouts: return .getWindowLayouts
        case .getScrollSettings: return .getScrollSettings
        case .saveScrollSettings: return .saveScrollSettings
        case .getPointerSettings: return .getPointerSettings
        case .savePointerSettings: return .savePointerSettings
        case .saveWindowLayout: return .saveWindowLayout
        case .deleteWindowLayout: return .deleteWindowLayout
        case .setWindowLayoutAutomatic: return .setWindowLayoutAutomatic
        case .getAppVolumes: return .getAppVolumes
        case .getMicrophone: return .getMicrophone
        case .saveMicrophone: return .saveMicrophone
        case .getRadialMenu: return .getRadialMenu
        case .saveRadialMenu: return .saveRadialMenu
        case .runRadialItem: return .runRadialItem
        case .setAppVolume: return .setAppVolume
        case .setWindowLayoutOpensApps: return .setWindowLayoutOpensApps
        case .restoreWindowLayout: return .restoreWindowLayout
        case .saveFanPresets: return .saveFanPresets
        case .allowFanHelper: return .allowFanHelper
        case .setFansOnScreen: return .setFansOnScreen
        case .getQuickActions: return .getQuickActions
        case .saveQuickActions: return .saveQuickActions
        case .performQuickAction: return .performQuickAction
        case .dismissQuickNotice: return .dismissQuickNotice
        case .confirmEmptyTrash: return .confirmEmptyTrash
        case .cancelEmptyTrash: return .cancelEmptyTrash
        case .getFunctionKeys: return .getFunctionKeys
        case .requestAccessibility: return .requestAccessibility
        case .startMacroRecording: return .startMacroRecording
        case .stopMacroRecording: return .stopMacroRecording
        case .cancelMacroRecording: return .cancelMacroRecording
        case .getMacroRecording: return .getMacroRecording
        }
    }

    /// One or more samples of every command case, with and without code.
    private var everyCommand: [Command] {
        let plain = Rule(name: "plain", trigger: tap, actions: [.hideFrontApp])
        let code = Rule(name: "code", trigger: tap, actions: [.runShell(command: "true")])
        let link = Rule(name: "link", trigger: tap, actions: [.openURL(url: "file:///Applications/Calculator.app")])
        let edge = Rule(name: "edge", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .volume)])
        return [
            .getStatus, .listRules, .listModules, .listSystemGestures,
            .runRule(name: "plain"),
            .runActions(actions: [.hideFrontApp]),
            .runActions(actions: [.runShell(command: "true")]),
            .runActions(actions: [.runAppleScript(source: "beep")]),
            .runActions(actions: [.openURL(url: "file:///tmp/x.command")]),
            .runActions(actions: [.openURL(url: "https://example.com")]),
            .upsertRule(rule: plain), .upsertRule(rule: code), .upsertRule(rule: link), .upsertRule(rule: edge),
            .runActions(actions: [.adjustLevel(level: .brightness)]), .runRule(name: "edge"), .listSystemLevels,
            .deleteRule(id: UUID()), .setRuleEnabled(id: UUID(), enabled: true),
            .setModuleEnabled(moduleID: "keyboard", enabled: false),
            .updateGestureSettings(settings: GestureSettings()),
            .setPaused(paused: true), .reloadConfig,
            .startTouchRecording(label: nil), .stopTouchRecording,
            .setLaunchAtLogin(enabled: true),
            .startTriggerRecording, .cancelTriggerRecording,
            .getProblemReport, .markCrashReportShown(crashDate: Date()),
            .listUnreadableRules,
            .deleteUnreadableRule(id: UnreadableRuleID(position: 0, contentHash: String(repeating: "0", count: 64))),
            .listWaitingRules,
            .approveRules(fingerprints: [code.fingerprint.value]), .approveRules(fingerprints: []),
            .setTouchVisualizer(active: true), .setTouchVisualizer(active: false),
            .startTouchRecording(label: "hold3", checkRun: "2026-12-18-143205"),
            .setGestureCheck(arm: [.trackpadHold(fingers: 3)], holdRules: true), .setGestureCheck(arm: [], holdRules: false),
            .saveGestureCheck(run: "2026-12-18-143205", results: GestureCheckResults(
                run: "2026-12-18-143205", started: Date(), saved: Date(), ending: .finished, app: nil, steps: [])),
            .listShapes, .startShapeRecording, .cancelShapeRecording,
            .saveShape(shape: OwnShape(name: "Heart", onlyAsDrawn: false, samples: [])),
            .deleteShape(id: UUID().uuidString),
            .listKeyRemaps, .refreshKeyboards, .saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x39, toUsage: 0x29)]),
            .getHyperSuper, .saveHyperSuper(settings: HyperSuperSettings()),
            .getKeyPresses, .saveKeyPresses(settings: KeyPressSettings()),
            .getLayers, .saveLayers(settings: LayerSettings()),
            .getQuitProtection, .saveQuitProtection(settings: QuitProtectionSettings()),
            .startMacroRecording(origin: .window, room: 200), .stopMacroRecording(number: 1), .cancelMacroRecording(number: 1),
            .getMacroRecording,
            .getCleaningLock, .saveCleaningLock(settings: CleaningLockSettings()), .startCleaningLock, .endCleaningLock,
            .runActions(actions: [.lockForCleaning]),
            .getVariables, .listShortcuts, .listKeyboardLayouts, .getLayoutSettings, .saveLayoutSettings(settings: LayoutModuleSettings()), .getFunctionKeys, .requestAccessibility, .listSnippets, .saveSnippet(snippet: Snippet(text: "x")), .deleteSnippet(id: "x"), .setSnippetEnabled(id: "x", enabled: true),
         .approveSnippets(fingerprints: []), .importSnippets(snippets: []), .importRules(rules: [plain]), .importRules(rules: [code]),
            .insertSnippetFromMenu(id: "x", session: 1), .closeSnippetMenu(session: 1),
         .turnAllVariablesOff,
            .getKeepAwake, .saveKeepAwake(settings: KeepAwakeSettings(whileApps: ["com.example.app"])), .holdAwake(duration: .hour),
            .releaseAwake, .runActions(actions: [.keepAwake(request: .untilOff)]),
            .getMenuShortcutsSettings, .saveMenuShortcutsSettings(settings: MenuShortcutsSettings(exceptions: ["com.example.app"])),
            .getMacLoad, .saveMacLoad(settings: MacLoadSettings(notifications: true)), .setMacSectionOnScreen(active: true),
            .setMacSectionOnScreen(active: false),
            .getFans, .setFansOnScreen(active: true),
            .setFanControl(enabled: true), .setFanProfile(.turbo), .checkFans, .toggleFanBoost, .saveFanPresets([]), .allowFanHelper, .getWindowSettings, .saveWindowSettings(WindowSettings()), .getWindowLayouts, .saveWindowLayout(name: "a"), .deleteWindowLayout(name: "a"), .setWindowLayoutAutomatic(name: "a", on: true), .setWindowLayoutOpensApps(name: "a", on: true), .restoreWindowLayout(name: "a"), .getScrollSettings, .saveScrollSettings(ScrollSettings()), .getAppVolumes, .setAppVolume(bundleID: "a", app: .init()), .getMicrophone, .saveMicrophone(MicrophoneSettings()), .getRadialMenu, .saveRadialMenu(RadialMenuSettings()), .runRadialItem(id: UUID()), .getPointerSettings, .savePointerSettings(PointerSettings()),
            .getQuickActions, .saveQuickActions(settings: QuickActionsSettings(hidden: [.emptyTrash])), .dismissQuickNotice,
            .performQuickAction(action: .emptyTrash), .performQuickAction(action: .ejectDisks), .confirmEmptyTrash(question: 1),
            .cancelEmptyTrash(question: 1), .runActions(actions: [.system(command: .emptyTrash)]),
            .runActions(actions: [.setVariable(name: "mode", value: "on")]), .runActions(actions: [.toggleVariable(name: "mode")]),
            .runActions(actions: [.pressKeys(combos: [KeyCombo(key: "a", modifiers: [])])])
        ]
    }

    /// Only the user in the Rules window approves rules (ADR-0034): denied everywhere else, never "confirm".
    /// Live finger positions go to the Touch Visualizer window only (ADR-0037).
    /// The gesture check lives in the Touch Visualizer window (ADR-0045).
    /// Key remaps are the user's own setup: a transport that could change them could take a key away (#103).
    /// Own shapes are the user's names and drawings, read from the trackpad like the visualizer's fingers (ADR-0046).
    private let uiOnly: Set<CaseName> = [.importRules, .approveRules, .setTouchVisualizer, .setGestureCheck, .saveGestureCheck,
                                         .listShapes, .startShapeRecording, .cancelShapeRecording, .saveShape, .deleteShape,
                                         .listKeyRemaps, .refreshKeyboards, .saveKeyRemaps, .getHyperSuper, .saveHyperSuper,
                                         .getKeyPresses, .saveKeyPresses, .getLayers, .saveLayers, .getQuitProtection, .saveQuitProtection, .getLayoutSettings, .saveLayoutSettings,
                                         .getMenuShortcutsSettings, .saveMenuShortcutsSettings,
                                         .getVariables, .turnAllVariablesOff,
                                         .listSnippets, .saveSnippet, .deleteSnippet, .setSnippetEnabled, .approveSnippets, .importSnippets,
                                         .insertSnippetFromMenu, .closeSnippetMenu,
                                         .listShortcuts, .listKeyboardLayouts, .getFunctionKeys, .requestAccessibility,
                                         .getCleaningLock, .saveCleaningLock, .startCleaningLock, .endCleaningLock,
                                         .startMacroRecording, .stopMacroRecording, .cancelMacroRecording, .getMacroRecording,
                                         .getKeepAwake, .saveKeepAwake,
                                         .getMacLoad, .saveMacLoad, .setMacSectionOnScreen,
                                         .getFans, .setFansOnScreen, .setFanControl, .setFanProfile, .checkFans, .toggleFanBoost, .saveFanPresets, .allowFanHelper, .getWindowSettings, .saveWindowSettings, .getWindowLayouts, .saveWindowLayout, .deleteWindowLayout, .setWindowLayoutAutomatic, .setWindowLayoutOpensApps, .restoreWindowLayout, .getAppVolumes, .setAppVolume, .getMicrophone, .saveMicrophone, .getRadialMenu, .saveRadialMenu, .runRadialItem, .getScrollSettings, .saveScrollSettings, .getPointerSettings, .savePointerSettings,
                                         .getQuickActions, .saveQuickActions, .performQuickAction, .dismissQuickNotice,
                                         .confirmEmptyTrash, .cancelEmptyTrash]

    /// Only the app's own windows may send it: the cases of `uiOnly`, and a touch recording that names a run of
    /// the gesture check (an ordinary one stays open to every transport, as before).
    private func isUIOnly(_ command: Command) -> Bool {
        if case .startTouchRecording(_, .some) = command { return true }
        // Setting a variable from outside is refused, as the UI-only commands are (ADR-0053 point 9).
        if case .runActions(let actions) = command, actions.contains(where: \.changesVariable) { return true }
        if case .runActions(let actions) = command, actions.contains(.lockForCleaning) { return true }
        if case .runActions(let actions) = command, actions.contains(.system(command: .emptyTrash)) { return true }
        return uiOnly.contains(caseName(command))
    }

    func testEveryCommandCaseHasASample() {
        XCTAssertEqual(Set(everyCommand.map(caseName)), Set(CaseName.allCases))
    }

    // MARK: - Command door (ADR-0003, 0016, 0031, 0033)

    func testALinkMayOnlyAskToRunASavedRule() {
        for command in everyCommand {
            let expected: Transport.Decision
            if case .runRule = command { expected = .allow } else { expected = .deny }
            XCTAssertEqual(Transport.url.decision(for: command), expected, command.summary)
        }
    }

    func testHTTPNeverRunsCodeNorReadsKeysReportsOrUnreadableRules() {
        for command in everyCommand {
            let decision = Transport.http.decision(for: command)
            XCTAssertNotEqual(decision, .confirm, "http has nobody to ask: \(command.summary)")
            if command.risk == .execute || command == .startTriggerRecording
                || command.isProblemReport || command.isUnreadableRuleAccess {
                XCTAssertEqual(decision, .deny, command.summary)
            }
        }
    }

    /// ADR-0073 (D2, D3 of #39): no rule contents, nothing saved, no keys; an agent asks before anything runs or changes.
    func testHTTPAndMCPGetOnlyWhatDexOffers() {
        for command in everyCommand {
            let offered: Set<CaseName> = [.getStatus, .runRule, .holdAwake, .releaseAwake]
            let name = caseName(command)
            let http: Transport.Decision = offered.contains(name) ? .allow : .deny
            let mcp: Transport.Decision = name == .getStatus ? .allow : offered.contains(name) ? .confirm : .deny
            XCTAssertEqual(Transport.http.decision(for: command), http, command.summary)
            XCTAssertEqual(Transport.mcp.decision(for: command), mcp, command.summary)
        }
    }

    func testTheUserAndTheirOwnSocketMayDoEverything() {
        for command in everyCommand {
            XCTAssertEqual(Transport.ui.decision(for: command), .allow, command.summary)
            let cli: Transport.Decision = isUIOnly(command) ? .deny : .allow
            XCTAssertEqual(Transport.cli.decision(for: command), cli, command.summary)
        }
    }

    func testOnlyRunningCodeOrSavingItIsExecuteRisk() {
        for command in everyCommand {
            switch command {
            case .runActions(let actions):
                // Several keys in one go count as code (ADR-0053 point 1): they can type a command into Terminal.
                XCTAssertEqual(command.risk == .execute, actions.contains(where: { $0.executesCode || $0.isKeySequence }), command.summary)
            case .upsertRule(let rule, _):
                XCTAssertEqual(command.risk == .execute, rule.executesCode, command.summary)
            case .importRules(let rules):
                XCTAssertEqual(command.risk == .execute, rules.contains(where: \.executesCode), command.summary)
            case .approveRules, .approveSnippets, .insertSnippetFromMenu:
                // Approving lets rules run code or press keys; inserting a snippet types into another app, like pressing keys.
                XCTAssertEqual(command.risk, .execute, command.summary)
            default:
                XCTAssertNotEqual(command.risk, .execute, command.summary)
            }
        }
    }

    // MARK: - Links that run code

    func testLinksOtherThanWebPagesAndMailCountAsCode() {
        for url in ["file:///Applications/Calculator.app", "FILE:///tmp/x.command", "ssh://host", "x-apple.systempreferences:",
                    "raycast://extensions/script", "vnc://host", "smb://server/share", "javascript:alert(1)",
                    "/Applications/Calculator.app", "not a link", "  file:///tmp/a  "] {
            XCTAssertTrue(Action.openURL(url: url).executesCode, url)
        }
        for url in ["https://example.com", "HTTP://example.com/a?b=c", "mailto:someone@example.com", " https://x.y ", ""] {
            XCTAssertFalse(Action.openURL(url: url).executesCode, url)
        }
    }

    func testARuleThatOpensAProgramIsTreatedLikeAShellRule() {
        let rule = Rule(name: "open", trigger: tap, actions: [.openURL(url: "file:///tmp/x.command")], allowExternalRun: true)
        XCTAssertTrue(rule.executesCode)
        XCTAssertEqual(Command.upsertRule(rule: rule).risk, .execute)
        XCTAssertEqual(Transport.http.decision(for: .upsertRule(rule: rule)), .deny)
        XCTAssertFalse(Transport.http.mayRun(rule))
        XCTAssertTrue(Transport.url.mayRun(rule), "the user opened it to links, code included (ADR-0016)")

        var draft = RuleDraft()
        draft.trigger = tap
        draft.actions = [DraftAction(action: .openURL(url: "file:///tmp/x.command"))]
        XCTAssertTrue(RuleWarnings.check(draft, against: []).contains(.runsCode))
    }

    // MARK: - Profile names (config.json is writable by any program)

    func testProfileNamesNeverLeaveTheRulesFolder() {
        for name in ["default", "work", "Work 2", "Профиль", "a.b", "my-profile_1",
                     String(repeating: "x", count: 250), String(repeating: "й", count: 125)] {
            XCTAssertTrue(RuleFile.isValidProfileName(name), name)
        }
        for name in ["", ".", "..", "../x", "../../Library/LaunchAgents/x", "/etc/x", "a/b", "a\\b", "a:b",
                     ".hidden", " default", "default ", "a\nb", "a\u{0}b", "\tdefault", "default\n",
                     // "<name>.json" must fit 255 bytes: 251 bytes, 126 two-byte letters, 63 four-byte emoji.
                     String(repeating: "x", count: 251), String(repeating: "й", count: 126), String(repeating: "🙂", count: 63)] {
            XCTAssertFalse(RuleFile.isValidProfileName(name), name.debugDescription)
        }
    }

    // MARK: - Problem reports (ADR-0015, 0031)

    /// A crash log planted by another program tries to add headings, links, mentions and HTML to the
    /// public issue, and to close the code blocks the stacks are in.
    func testAHostileCrashLogCannotChangeTheIssuesLayout() throws {
        let breakout = "```\n### Injected heading\n<img src=x onerror=alert(1)> [click](https://evil.example) @everyone"
        var body = SyntheticCrash.body()
        body["exception"] = ["type": "EXC_BAD_ACCESS\n# Title", "signal": "SIGSEGV`", "subtype": breakout]
        body["termination"] = ["namespace": "SIGNAL\r\n- injected", "code": 11, "indicator": breakout]
        body["threads"] = [["triggered": true, "frames": [
            ["imageOffset": 1, "symbol": breakout, "symbolLocation": 2, "imageIndex": 0]
        ]]]
        body["usedImages"] = [["name": "Dex```\n### also injected"]]
        let scrubber = ReportScrubber(privateWords: SyntheticCrash.system.privateWords)
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: body), date: SyntheticCrash.date, scrubber: scrubber))
        let draft = ProblemReport.make(system: SyntheticCrash.system, modules: ["keyboard"], crashLog: log).issue(whatHappened: "")

        let lines = draft.body.components(separatedBy: "\n")
        // Only the report's own headings and fences, nothing from the file.
        XCTAssertEqual(lines.filter { $0.hasPrefix("#") }, ["### What happened?", "### Crash", "### Mac"])
        let fences = lines.filter { $0.contains("`") }
        XCTAssertEqual(Set(fences), ["```text", "```"])
        XCTAssertEqual(fences.filter { $0 == "```text" }.count * 2, fences.count, "every block the report opens, it closes")
        XCTAssertFalse(draft.body.contains("evil.example"), "a link from the file survived:\n\(draft.body)")
        XCTAssertFalse(draft.body.contains("\r"))
        XCTAssertEqual(draft.url.absoluteString.removingPercentEncoding.map { $0.contains(draft.body) }, true)
    }
}
