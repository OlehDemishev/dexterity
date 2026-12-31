import XCTest
@testable import DexterityCore

// Rule editor logic (#6): search, catalogues, drafts, validation, warnings, outside edits, recording.

final class CatalogSearchTests: XCTestCase {
    func testEveryWordMustStartSomeWord() {
        XCTAssertTrue(CatalogSearch.matches("4 tap", title: "4-finger tap"))
        XCTAssertTrue(CatalogSearch.matches("TAP 4", title: "4-finger tap"))
        XCTAssertTrue(CatalogSearch.matches("fing", title: "4-finger tap"))
        XCTAssertFalse(CatalogSearch.matches("ap", title: "4-finger tap"), "prefixes only, not substrings")
        XCTAssertFalse(CatalogSearch.matches("4 swipe", title: "4-finger tap"))
    }

    func testEmptyQueryMatchesEverything() {
        XCTAssertTrue(CatalogSearch.matches("", title: "anything"))
        XCTAssertTrue(CatalogSearch.matches("  ", title: "anything"))
    }

    func testKeywordsAndDiacritics() {
        XCTAssertTrue(CatalogSearch.matches("zoom", title: "2-finger pinch out", keywords: ["zoom in"]))
        XCTAssertTrue(CatalogSearch.matches("cafe", title: "Café"))
    }
}

final class TriggerCatalogTests: XCTestCase {
    func testListOffersExactlyWhatCanBeRecorded() {
        // And the one-finger tap (#55), which recording leaves out: a hand on the trackpad would make it. And
        // clicks (#56): recording never takes a click, the user clicks to get around the Rules window. And holds
        // with 2-5 fingers (#57): a hand resting while the user gets ready would record one. And slides with 3-5
        // fingers (#84, ADR-0044): armed while recording they would take every swipe. And turns and spreads (#86, #91).
        // And drawn shapes (#61, ADR-0046): picked from the list, with the way they begin chosen next to it.
        let listed = Set(TriggerCatalog.entries.map(\.trigger))
        XCTAssertEqual(listed, TriggerRecording.recordableTrackpadTriggers.union([.trackpadTap(fingers: 1)])
            .union((1...5).map { .trackpadClick(fingers: $0) })
            .union((2...5).map { .trackpadHold(fingers: $0) })
            .union(TriggerCatalog.slideTriggers)
            .union(TriggerCatalog.turnTriggers)
            .union(TriggerCatalog.spreadTriggers)
            .union(TriggerCatalog.shapeTriggers)
            // And a key pressed twice, two keys together (#106, ADR-0051): picked from the list, never recorded.
            .union(TriggerCatalog.keyPressTriggers)
            // And typing an abbreviation (#109, ADR-0054): picked from the list and filled in beside it, never recorded.
            .union([TriggerCatalog.defaultTypedTrigger])
            // And a mouse button (ADR-0067): picked from the list, never recorded.
            .union([TriggerCatalog.defaultMouseTrigger, TriggerCatalog.defaultEdgeTrigger])
            // And something the Mac does (ADR-0071): picked from the list, never recorded.
            .union([TriggerCatalog.defaultEventTrigger]))
        XCTAssertEqual(TriggerCatalog.shapeTriggers.count, 8, "the eight ready-made shapes")
        XCTAssertTrue(TriggerCatalog.shapeTriggers.isDisjoint(with: TriggerRecording.recordableTrackpadTriggers),
                      "a shape is picked from the list, never recorded")
        XCTAssertEqual(TriggerCatalog.turnTriggers.count, 4, "2, 3, 4 and 5 fingers")
        XCTAssertEqual(TriggerCatalog.spreadTriggers.count, 4, "2, 3, 4 and 5 fingers")
        XCTAssertTrue(TriggerCatalog.spreadTriggers.isDisjoint(with: TriggerRecording.recordableTrackpadTriggers),
                      "a spread is picked from the list, never recorded")
        XCTAssertTrue(TriggerCatalog.turnTriggers.isDisjoint(with: TriggerRecording.recordableTrackpadTriggers),
                      "a turn is picked from the list, never recorded")
        XCTAssertEqual(TriggerCatalog.slideTriggers.count, 6, "3, 4 and 5 fingers, both axes")
        XCTAssertTrue(TriggerCatalog.slideTriggers.isDisjoint(with: TriggerRecording.recordableTrackpadTriggers),
                      "a slide is picked from the list, never recorded")
        XCTAssertFalse(listed.contains { $0.isDoubleTap }, "double taps come from the checkbox next to a tap")
        XCTAssertEqual(Set(TriggerCatalog.entries.map(\.id)).count, TriggerCatalog.entries.count, "ids are unique")
    }

    func testGroupedKeyboardThenTapThenSwipeThenPinch() {
        let groups = TriggerCatalog.entries.map(\.group)
        XCTAssertEqual(groups, groups.sorted { TriggerCatalog.Group.allCases.firstIndex(of: $0)! < TriggerCatalog.Group.allCases.firstIndex(of: $1)! })
        // The keyboard is first (#149), then the taps.
        XCTAssertEqual(TriggerCatalog.entries.first?.group, .keyboard)
        let gestures = TriggerCatalog.entries.filter { $0.group != .keyboard }
        XCTAssertEqual(gestures.first?.trigger, .trackpadTap(fingers: 1))
        XCTAssertEqual(gestures.dropFirst().first?.trigger, .trackpadTap(fingers: 2))
    }

    func testSearch() {
        XCTAssertEqual(TriggerCatalog.search("4 tap").map(\.trigger), [.trackpadTap(fingers: 4)])
        // The slide of 3 fingers up and down sits in the swipe section and answers to "up" too (#84).
        XCTAssertEqual(Set(TriggerCatalog.search("3 swipe up").map(\.trigger)),
                       [.trackpadSwipe(fingers: 3, direction: .up), .trackpadSlide(fingers: 3, axis: .vertical)])
        XCTAssertEqual(TriggerCatalog.search("3 slide left").map(\.trigger), [.trackpadSlide(fingers: 3, axis: .horizontal)])
        // The spreads with 2-5 fingers (#91) sit in the pinch section and answer to "spread" too.
        XCTAssertEqual(Set(TriggerCatalog.search("spread").map(\.trigger)),
                       Set((2...5).map { Trigger.trackpadPinch(fingers: $0, direction: .outward) })
                        .union(TriggerCatalog.spreadTriggers))
        XCTAssertEqual(TriggerCatalog.search("").count, TriggerCatalog.entries.count)
        XCTAssertTrue(TriggerCatalog.search("nothing like this").isEmpty)
    }

    func testTapZoneHelpers() {
        let tap = Trigger.trackpadTap(fingers: 4)
        XCTAssertNil(tap.tapZone)
        XCTAssertTrue(tap.acceptsTapZone)
        XCTAssertEqual(tap.withTapZone(.upper), .trackpadTap(fingers: 4, zone: .upper))
        XCTAssertEqual(tap.withTapZone(.topLeft).tapZone, .topLeft)
        XCTAssertEqual(tap.withTapZone(.upper).withTapZone(nil), tap)
        let swipe = Trigger.trackpadSwipe(fingers: 3, direction: .up)
        XCTAssertFalse(swipe.acceptsTapZone)
        XCTAssertEqual(swipe.withTapZone(.upper), swipe)
        XCTAssertEqual(TriggerCatalog.tapZoneChoices.count, 1 + TapZone.allCases.count)
        XCTAssertNil(TriggerCatalog.tapZoneChoices.first!)
        XCTAssertEqual(TriggerCatalog.tapZoneTitle(nil), "Whole trackpad")
        XCTAssertEqual(TriggerCatalog.tapZoneTitle(.upper), "Upper part")
        XCTAssertEqual(TriggerCatalog.symbol(for: tap.withTapZone(.lower)), "hand.tap")
    }

    func testSymbolsAndGroups() {
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadSwipe(fingers: 3, direction: .left)), "arrow.left")
        XCTAssertEqual(TriggerCatalog.group(of: .keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd]))), .keyboard)
    }
}

final class ActionCatalogTests: XCTestCase {
    func testEveryKindRoundTripsThroughItsDefault() {
        for kind in ActionKind.allCases {
            XCTAssertEqual(kind.makeDefault().kind, kind)
        }
        XCTAssertEqual(Set(ActionCatalog.kinds), Set(ActionKind.allCases))
    }

    func testOnlyScriptsRunCode() {
        XCTAssertEqual(Set(ActionKind.allCases.filter(\.executesCode)), [.runShell, .runAppleScript])
    }

    func testSearch() {
        XCTAssertEqual(ActionCatalog.search("quit"), [.quitFrontApp, .forceQuitFrontApp])
        XCTAssertTrue(ActionCatalog.search("maximize").contains(.snapWindow))
        XCTAssertEqual(ActionCatalog.search("minimize"), [.minimizeFrontWindow])
        XCTAssertEqual(ActionKind.minimizeFrontWindow.category, .windows)
        XCTAssertNil(ActionCatalog.problem(in: .minimizeFrontWindow), "no parameters to fill in")
        XCTAssertTrue(ActionCatalog.search("windows").contains(.closeFrontWindow), "category title is searchable")
        XCTAssertEqual(ActionCatalog.search("").count, ActionKind.allCases.count)
    }

    func testDefaultsWithParametersAreIncomplete() {
        let incomplete = ActionKind.allCases.filter { ActionCatalog.problem(in: $0.makeDefault()) != nil }
        XCTAssertEqual(Set(incomplete), [.sendShortcut, .openApp, .openURL, .showHUD, .runShell, .runAppleScript,
                                         .pressKeys, .setVariable, .toggleVariable, .playMacro])
    }

    func testParameterProblems() {
        XCTAssertNil(ActionCatalog.problem(in: .openURL(url: "https://example.com")))
        XCTAssertNil(ActionCatalog.problem(in: .openURL(url: "raycast://extensions")))
        XCTAssertNotNil(ActionCatalog.problem(in: .openURL(url: "example.com")))
        XCTAssertNotNil(ActionCatalog.problem(in: .openURL(url: "   ")))
        XCTAssertNotNil(ActionCatalog.problem(in: .runShell(command: " \n ")))
        XCTAssertNil(ActionCatalog.problem(in: .runShell(command: "say hi")))
        XCTAssertNotNil(ActionCatalog.problem(in: .delay(seconds: 0)))
        XCTAssertNotNil(ActionCatalog.problem(in: .delay(seconds: 31)))
        XCTAssertNil(ActionCatalog.problem(in: .delay(seconds: 30)))
        XCTAssertNil(ActionCatalog.problem(in: .sendShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd]))))
    }

    func testReadableTitles() {
        let expected: [SnapPosition: String] = [
            .leftHalf: "Window left half", .rightHalf: "Window right half",
            .topHalf: "Window top half", .bottomHalf: "Window bottom half",
            .topLeft: "Window top left quarter", .topRight: "Window top right quarter",
            .bottomLeft: "Window bottom left quarter", .bottomRight: "Window bottom right quarter",
            .maximize: "Maximize window", .center: "Center window",
            .leftThird: "Window left third",
            .centerThird: "Window center third",
            .rightThird: "Window right third",
            .leftTwoThirds: "Window left two thirds",
            .rightTwoThirds: "Window right two thirds",
            .topLeftSixth: "Window top left sixth",
            .topCenterSixth: "Window top center sixth",
            .topRightSixth: "Window top right sixth",
            .bottomLeftSixth: "Window bottom left sixth",
            .bottomCenterSixth: "Window bottom center sixth",
            .bottomRightSixth: "Window bottom right sixth",
            .nextDisplay: "Window to the next display",
            .previousDisplay: "Window to the previous display",
            .restore: "Window back to its place"
        ]
        XCTAssertEqual(Set(expected.keys), Set(SnapPosition.allCases), "every position has a title")
        for position in SnapPosition.allCases {
            XCTAssertEqual(Action.snapWindow(position: position).title, expected[position])
        }
        XCTAssertEqual(Action.system(command: .missionControl).title, "Mission Control")
        XCTAssertEqual(Action.delay(seconds: 0.5).title, "Wait 0.5 s")
    }

    func testTitlesDoNotChangeTheJSON() throws {
        let data = try JSONEncoder().encode(Action.snapWindow(position: .leftHalf))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"snapWindow":{"position":"leftHalf"}}"#)
    }

    func testDelayIsRoundedToHundredths() {
        var action = Action.delay(seconds: 0.2)
        action = action.withSeconds((action.seconds ?? 0) + 0.1)
        XCTAssertEqual(action.seconds, 0.3)
        XCTAssertEqual(Action.delay(seconds: 1).withSeconds(1.23456).seconds, 1.23)
    }

    func testLinksAndBundleIDsAreSavedTrimmedScriptsAsTyped() {
        XCTAssertEqual(Action.openURL(url: "  https://example.com \n").trimmedForSaving, .openURL(url: "https://example.com"))
        XCTAssertEqual(Action.openApp(bundleID: " com.apple.Safari ").trimmedForSaving, .openApp(bundleID: "com.apple.Safari"))
        XCTAssertEqual(Action.runShell(command: "  echo hi\n").trimmedForSaving, .runShell(command: "  echo hi\n"))
        XCTAssertEqual(Action.runAppleScript(source: " beep ").trimmedForSaving, .runAppleScript(source: " beep "))
    }

    func testParameterAccessors() {
        XCTAssertEqual(Action.openApp(bundleID: "").withTextParameter("com.apple.Safari"), .openApp(bundleID: "com.apple.Safari"))
        XCTAssertEqual(Action.showHUD(text: "a").textParameter, "a")
        XCTAssertEqual(Action.quitFrontApp.withTextParameter("x"), .quitFrontApp, "no text: unchanged")
        XCTAssertNil(Action.quitFrontApp.textParameter)
        XCTAssertEqual(Action.delay(seconds: 1).withSeconds(2).seconds, 2)
        XCTAssertEqual(Action.snapWindow(position: .leftHalf).withSnapPosition(.center).snapPosition, .center)
        XCTAssertEqual(Action.system(command: .lockScreen).withSystemCommand(.sleepDisplay).systemCommand, .sleepDisplay)
        let combo = KeyCombo(key: "k", modifiers: [.cmd])
        XCTAssertEqual(ActionKind.sendShortcut.makeDefault().withKeyCombo(combo).keyCombo, combo)
        XCTAssertEqual(Action.hideFrontApp.withKeyCombo(combo), .hideFrontApp)
    }
}

final class AppCatalogTests: XCTestCase {
    private let catalog = AppCatalog(apps: [
        InstalledApp(bundleID: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app"),
        InstalledApp(bundleID: "com.apple.finder", name: "Finder"),
        InstalledApp(bundleID: "com.apple.Safari", name: "Safari (old copy)"),
        InstalledApp(bundleID: "", name: "Broken"),
        InstalledApp(bundleID: "com.example.zed", name: "Zed")
    ])

    func testDuplicatesKeepTheFirstAndSortByName() {
        XCTAssertEqual(catalog.apps.map(\.name), ["Finder", "Safari", "Zed"])
    }

    func testNotInstalledAppShowsItsBundleID() {
        XCTAssertEqual(catalog.displayName(for: "com.apple.safari"), "Safari", "bundle IDs are case-insensitive")
        XCTAssertEqual(catalog.displayName(for: "com.gone.App"), "com.gone.App")
        XCTAssertFalse(catalog.isInstalled("com.gone.App"))
    }

    func testMissingAndAdding() {
        XCTAssertEqual(catalog.missing(["com.apple.safari", "com.new.App", "COM.NEW.APP", ""]), ["com.new.App"])
        let more = catalog.adding([InstalledApp(bundleID: "com.new.App", name: "New"),
                                   InstalledApp(bundleID: "com.apple.Safari", name: "Other Safari")])
        XCTAssertEqual(more.displayName(for: "com.new.app"), "New")
        XCTAssertEqual(more.displayName(for: "com.apple.Safari"), "Safari", "known apps stay as they are")
    }

    func testBundleIDsInRules() {
        let rules = [
            Rule(name: "a", trigger: .trackpadTap(fingers: 3), onlyInApps: ["x"], exceptApps: ["y"], actions: [.openApp(bundleID: " z ")]),
            Rule(name: "b", trigger: .trackpadTap(fingers: 4), actions: [.quitFrontApp])
        ]
        XCTAssertEqual(AppCatalog.bundleIDs(in: rules), ["x", "y", "z"])
    }

    func testSearchByNameOrBundleIDLeavingOutChosen() {
        XCTAssertEqual(catalog.search("saf").map(\.name), ["Safari"])
        XCTAssertEqual(catalog.search("apple").map(\.name), ["Finder", "Safari"])
        XCTAssertEqual(catalog.search("apple", excluding: ["COM.APPLE.FINDER"]).map(\.name), ["Safari"])
    }
}

final class RuleDraftTests: XCTestCase {
    private let combo = KeyCombo(key: "k", modifiers: [.cmd, .shift])

    func testTapZoneSurvivesLoadingAndSaving() throws {
        for zone in TapZone.allCases {
            let rule = Rule(name: "z", trigger: .trackpadTap(fingers: 4, zone: zone), actions: [.minimizeFrontWindow])
            // Loaded from the file, edited, saved, written again: the zone stays.
            let loaded = try JSONDecoder().decode(Rule.self, from: Data(RuleJSON.string(for: rule).utf8))
            var draft = RuleDraft(rule: loaded)
            XCTAssertEqual(draft.trigger?.tapZone, zone)
            draft.name = "renamed"
            let saved = try XCTUnwrap(draft.rule)
            XCTAssertEqual(saved.trigger, .trackpadTap(fingers: 4, zone: zone))
            XCTAssertTrue(RuleJSON.string(for: saved).contains("\"zone\" : \"\(zone.rawValue)\""))
        }
        let whole = Rule(name: "w", trigger: .trackpadTap(fingers: 4), actions: [.quitFrontApp])
        XCTAssertFalse(RuleJSON.string(for: RuleDraft(rule: whole).rule!).contains("zone"), "no zone key for the whole trackpad")
    }

    func testRecordedTapStartsOnTheWholeTrackpad() {
        let rule = Rule(name: "z", trigger: .trackpadTap(fingers: 4, zone: .upper), actions: [.quitFrontApp])
        var session = RuleEditorSession(rules: [rule])
        session.apply(.recorded(.trackpadTap(fingers: 3)), to: .trigger(ruleID: rule.id))
        XCTAssertEqual(session.draft(for: rule.id)?.trigger, .trackpadTap(fingers: 3))
        XCTAssertNil(session.draft(for: rule.id)?.trigger?.tapZone)
    }

    func testSavedRuleRoundTripsThroughADraft() {
        for rule in RuleFile.defaultRules.rules {
            XCTAssertEqual(RuleDraft(rule: rule).rule, rule)
            XCTAssertTrue(RuleDraft(rule: rule).sameContent(as: rule))
        }
    }

    func testOnlyAndExceptTogetherBecomeOnlyMinusExcept() {
        let rule = Rule(name: "r", trigger: .trackpadTap(fingers: 3), onlyInApps: ["a", "b"], exceptApps: ["b"], actions: [.hideFrontApp])
        let draft = RuleDraft(rule: rule)
        XCTAssertEqual(draft.scope, .onlyIn)
        XCTAssertEqual(draft.apps, ["a"])
        XCTAssertEqual(draft.rule?.onlyInApps, ["a"])
        XCTAssertNil(draft.rule?.exceptApps)
    }

    func testExceptIsSubtractedIgnoringCase() {
        let rule = Rule(name: "r", trigger: .trackpadTap(fingers: 3), onlyInApps: ["com.A", "b"], exceptApps: ["COM.a"], actions: [.hideFrontApp])
        XCTAssertEqual(RuleDraft(rule: rule).apps, ["b"])
    }

    func testSavesWhatWasValidated() {
        var draft = RuleDraft(trigger: .trackpadTap(fingers: 3))
        draft.actions = [DraftAction(action: .openURL(url: " https://example.com ")),
                         DraftAction(action: .runShell(command: " ls "))]
        XCTAssertEqual(draft.rule?.actions, [.openURL(url: "https://example.com"), .runShell(command: " ls ")])
        // The saved, trimmed rule counts as the same content, so the draft is clean after saving.
        XCTAssertTrue(draft.sameContent(as: draft.rule))
    }

    func testDisplayName() {
        var draft = RuleDraft()
        XCTAssertEqual(draft.displayName(isNew: true), "New rule")
        draft.addAction(.hideFrontApp)
        XCTAssertEqual(draft.displayName(isNew: true), "New rule", "nothing typed yet")
        XCTAssertEqual(draft.displayName(isNew: false), "Hide app")
        draft.name = "Mine"
        XCTAssertEqual(draft.displayName(isNew: true), "Mine")
    }

    func testNewDraftExplainsWhatIsMissing() {
        var draft = RuleDraft()
        XCTAssertEqual(draft.problems, [.noTrigger, .noActions])
        XCTAssertNil(draft.rule)

        draft.trigger = .trackpadTap(fingers: 3)
        let id = draft.addAction(.openURL)
        XCTAssertEqual(draft.problems.count, 1)
        guard case .action(let problemID, 1, _) = draft.problems.first else { return XCTFail("\(draft.problems)") }
        XCTAssertEqual(problemID, id)
        XCTAssertTrue(draft.problems[0].message.hasPrefix("Action 1: "))

        draft.updateAction(id: id) { $0.withTextParameter("https://example.com") }
        XCTAssertTrue(draft.canSave)
        XCTAssertEqual(draft.rule?.actions, [.openURL(url: "https://example.com")])
    }

    func testOnlyInNeedsApps() {
        var draft = RuleDraft(trigger: .trackpadTap(fingers: 3), scope: .onlyIn)
        draft.addAction(.hideFrontApp)
        XCTAssertEqual(draft.problems, [.noApps])
        draft.addApp("com.apple.Safari")
        draft.addApp("COM.APPLE.SAFARI")
        draft.addApp("  ")
        XCTAssertEqual(draft.apps, ["com.apple.Safari"])
        XCTAssertTrue(draft.canSave)
    }

    func testAnyAppKeepsTheListButDoesNotSaveIt() {
        var draft = RuleDraft(trigger: .trackpadTap(fingers: 3), scope: .except, apps: ["com.apple.finder"])
        draft.addAction(.hideFrontApp)
        XCTAssertEqual(draft.rule?.exceptApps, ["com.apple.finder"])
        draft.scope = .anyApp
        XCTAssertNil(draft.rule?.exceptApps)
        XCTAssertEqual(draft.apps, ["com.apple.finder"], "switching back loses nothing")
    }

    func testNameFallsBackToActions() {
        var draft = RuleDraft(name: "  ", trigger: .trackpadTap(fingers: 3))
        XCTAssertEqual(draft.effectiveName, "Untitled")
        draft.addAction(.hideFrontApp)
        draft.addAction(.closeFrontWindow)
        XCTAssertEqual(draft.rule?.name, "Hide app, then Close window")
        draft.name = " Mine "
        XCTAssertEqual(draft.rule?.name, "Mine")
    }

    func testReorderingActions() {
        var draft = RuleDraft()
        let a = draft.addAction(.hideFrontApp)
        let b = draft.addAction(.closeFrontWindow)
        let c = draft.addAction(.quitFrontApp)
        draft.moveAction(id: c, by: -1)
        XCTAssertEqual(draft.actions.map(\.id), [a, c, b])
        draft.moveAction(id: a, by: -1)
        XCTAssertEqual(draft.actions.map(\.id), [a, c, b], "nothing above the first")
        draft.moveActions(fromOffsets: [0], toOffset: 3)
        XCTAssertEqual(draft.actions.map(\.id), [c, b, a])
        draft.moveActions(fromOffsets: [2], toOffset: 0)
        XCTAssertEqual(draft.actions.map(\.id), [a, c, b])
        draft.removeAction(id: c)
        XCTAssertEqual(draft.actions.map(\.id), [a, b])
    }

    func testDuplicateIsOffWithANewID() {
        let rule = RuleFile.defaultRules.rules[0]
        let copy = RuleDraft(rule: rule).duplicated()
        XCTAssertNotEqual(copy.id, rule.id)
        XCTAssertFalse(copy.enabled)
        XCTAssertEqual(copy.name, rule.name + " copy")
        XCTAssertEqual(copy.rule?.trigger, rule.trigger)
        XCTAssertTrue(Set(copy.actions.map(\.id)).isDisjoint(with: RuleDraft(rule: rule).actions.map(\.id)))
    }

    func testDraftsOfTheSameRuleAgreeOnActionIdentities() {
        let rule = Rule(name: "r", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp, .hideFrontApp])
        let one = RuleDraft(rule: rule), two = RuleDraft(rule: rule)
        XCTAssertEqual(one.actions.map(\.id), two.actions.map(\.id))
        XCTAssertEqual(Set(one.actions.map(\.id)).count, 2)
        XCTAssertFalse(one.actions.map(\.id).contains(rule.id))
    }

    func testSameContentIgnoresActionIdentities() {
        let rule = Rule(name: "r", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])
        var draft = RuleDraft(rule: rule)
        draft.actions = [DraftAction(action: .hideFrontApp)]
        XCTAssertTrue(draft.sameContent(as: rule))
        draft.trigger = .keyboardShortcut(combo: combo)
        XCTAssertFalse(draft.sameContent(as: rule))
        XCTAssertFalse(draft.sameContent(as: nil))
    }

    func testSentenceUsesAppNames() {
        var draft = RuleDraft(trigger: .trackpadTap(fingers: 4), scope: .except, apps: ["com.apple.finder", "x"])
        draft.addAction(.quitFrontApp)
        draft.actions.append(DraftAction(action: .openApp(bundleID: "com.apple.finder")))
        let names = ["com.apple.finder": "Finder"]
        let sentence = RuleSentence(draft) { names[$0] ?? $0 }
        XCTAssertEqual(sentence.text, "When 4-finger tap in any app except Finder or x, do Quit app, then Open Finder")
        XCTAssertEqual(RuleSentence(RuleDraft()).text, "When … in any app, do …")
    }

    func testJSONIsWhatTheFileHolds() throws {
        let rule = RuleFile.defaultRules.rules[0]
        let json = RuleJSON.string(for: rule)
        XCTAssertTrue(json.contains("\"trackpadTap\""))
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: Data(json.utf8)), rule)
    }
}

final class RuleWarningsTests: XCTestCase {
    private func rule(_ name: String, enabled: Bool = true, only: [String]? = nil, except: [String]? = nil,
                      trigger: Trigger = .trackpadTap(fingers: 3)) -> Rule {
        Rule(name: name, enabled: enabled, trigger: trigger, onlyInApps: only, exceptApps: except, actions: [.hideFrontApp])
    }

    private func draft(only: [String]? = nil, except: [String]? = nil, trigger: Trigger = .trackpadTap(fingers: 3)) -> RuleDraft {
        var d = RuleDraft(rule: rule("draft", only: only, except: except, trigger: trigger))
        d.id = UUID()
        return d
    }

    private func conflicts(_ d: RuleDraft, _ rules: [Rule]) -> [String] {
        RuleWarnings.check(d, against: rules).compactMap {
            if case .sameTrigger(_, let name) = $0 { return name }
            return nil
        }
    }

    func testSameTriggerEverywhereConflicts() {
        XCTAssertEqual(conflicts(draft(), [rule("a")]), ["a"])
        XCTAssertEqual(conflicts(draft(except: ["x"]), [rule("a", except: ["y"])]), ["a"])
    }

    func testDifferentTriggerOrDisabledOrSelfDoesNot() {
        XCTAssertEqual(conflicts(draft(), [rule("a", trigger: .trackpadTap(fingers: 4))]), [])
        XCTAssertEqual(conflicts(draft(), [rule("a", enabled: false)]), [])
        let saved = rule("me")
        XCTAssertEqual(conflicts(RuleDraft(rule: saved), [saved]), [], "a rule does not conflict with its saved self")
    }

    func testTapsInDifferentZonesAreNotDuplicates() {
        // The most specific zone wins (Trigger.lessSpecific), so these rules work together.
        let whole = rule("whole", trigger: .trackpadTap(fingers: 4))
        let upper = rule("upper", trigger: .trackpadTap(fingers: 4, zone: .upper))
        let topLeft = rule("topLeft", trigger: .trackpadTap(fingers: 4, zone: .topLeft))
        XCTAssertEqual(conflicts(draft(trigger: .trackpadTap(fingers: 4, zone: .lower)), [whole, upper, topLeft]), [])
        XCTAssertEqual(conflicts(draft(trigger: .trackpadTap(fingers: 4, zone: .upper)), [whole, upper, topLeft]), ["upper"])
        XCTAssertEqual(conflicts(draft(trigger: .trackpadTap(fingers: 4)), [whole, upper, topLeft]), ["whole"])
        XCTAssertEqual(conflicts(draft(only: ["a"], trigger: .trackpadTap(fingers: 4, zone: .upper)),
                                 [rule("upper in b", only: ["b"], trigger: .trackpadTap(fingers: 4, zone: .upper))]), [],
                       "same zone, apps do not overlap")
    }

    func testAppListsDecideOverlap() {
        XCTAssertEqual(conflicts(draft(only: ["a"]), [rule("r", only: ["b"])]), [])
        XCTAssertEqual(conflicts(draft(only: ["a", "b"]), [rule("r", only: ["B"])]), ["r"])
        XCTAssertEqual(conflicts(draft(only: ["a"]), [rule("r", except: ["a"])]), [], "the other rule skips the only app")
        XCTAssertEqual(conflicts(draft(except: ["a"]), [rule("r", only: ["a"])]), [])
        XCTAssertEqual(conflicts(draft(except: ["a"]), [rule("r", only: ["a", "b"])]), ["r"])
        XCTAssertEqual(conflicts(draft(only: ["a", "b"]), [rule("r", only: ["a", "b"], except: ["a", "b"])]), [])
    }

    func testNoConflictWhileOnlyInHasNoApps() {
        var d = draft()
        d.scope = .onlyIn
        d.apps = []
        XCTAssertEqual(conflicts(d, [rule("a")]), [])
        d.apps = ["x"]
        XCTAssertEqual(conflicts(d, [rule("a")]), ["a"])
    }

    func testPlainKeyAndCodeWarnings() {
        let plain = draft(trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.shift])))
        XCTAssertTrue(RuleWarnings.check(plain, against: []).contains(.plainKey))
        let withCmd = draft(trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])))
        XCTAssertFalse(RuleWarnings.check(withCmd, against: []).contains(.plainKey))
        let fKey = draft(trigger: .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: [])))
        XCTAssertFalse(RuleWarnings.check(fKey, against: []).contains(.plainKey))

        var code = draft()
        XCTAssertFalse(RuleWarnings.check(code, against: []).contains(.runsCode))
        code.actions.append(DraftAction(action: .runShell(command: "ls")))
        XCTAssertTrue(RuleWarnings.check(code, against: []).contains(.runsCode))
    }
}

final class RuleEditorSessionTests: XCTestCase {
    private let base = Rule(name: "Quit", trigger: .trackpadTap(fingers: 4), actions: [.quitFrontApp])
    private let other = Rule(name: "Hide", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])

    private func edited(_ session: inout RuleEditorSession) {
        session.updateDraft(base.id) { $0.name = "Quit it" }
    }

    func testUntouchedRuleIsClean() {
        let session = RuleEditorSession(rules: [base, other])
        XCTAssertEqual(session.state(of: base.id), .clean)
        XCTAssertEqual(session.draft(for: base.id)?.rule, base)
        XCTAssertNil(session.state(of: UUID()))
        XCTAssertEqual(session.rows.map(\.id), [base.id, other.id])
        XCTAssertFalse(session.hasUnsavedChanges)
    }

    func testEditingMarksModifiedAndUndoingMakesItCleanAgain() {
        var session = RuleEditorSession(rules: [base])
        edited(&session)
        XCTAssertEqual(session.state(of: base.id), .modified)
        XCTAssertTrue(session.hasUnsavedChanges)
        session.updateDraft(base.id) { $0.name = "Quit" }
        XCTAssertEqual(session.state(of: base.id), .clean)
    }

    func testOutsideEditFollowsAnUnchangedDraft() {
        var session = RuleEditorSession(rules: [base])
        session.updateDraft(base.id) { _ in }  // opened, not changed
        var changed = base
        changed.actions = [.hideFrontApp]
        session.update(rules: [changed])
        XCTAssertEqual(session.state(of: base.id), .clean)
        XCTAssertEqual(session.draft(for: base.id)?.rule, changed)
    }

    func testOutsideEditNeverClobbersAChangedDraft() {
        var session = RuleEditorSession(rules: [base])
        edited(&session)
        var changed = base
        changed.actions = [.hideFrontApp]
        session.update(rules: [changed])
        XCTAssertEqual(session.state(of: base.id), .changedElsewhere)
        XCTAssertEqual(session.draft(for: base.id)?.name, "Quit it", "the user's edit is kept")
        XCTAssertEqual(session.draft(for: base.id)?.rule?.actions, [.quitFrontApp])

        // Saving wins (their version is overwritten knowingly): the reload makes the draft clean.
        let saved = session.draft(for: base.id)!.rule!
        session.update(rules: [saved])
        XCTAssertEqual(session.state(of: base.id), .clean)
    }

    func testDiscardTakesTheSavedVersion() {
        var session = RuleEditorSession(rules: [base])
        edited(&session)
        var changed = base
        changed.name = "Renamed elsewhere"
        session.update(rules: [changed])
        session.discardChanges(base.id)
        XCTAssertEqual(session.state(of: base.id), .clean)
        XCTAssertEqual(session.draft(for: base.id)?.name, "Renamed elsewhere")
    }

    func testOutsideDelete() {
        var session = RuleEditorSession(rules: [base, other])
        session.updateDraft(other.id) { _ in }
        edited(&session)
        session.update(rules: [])
        XCTAssertEqual(session.state(of: base.id), .deletedElsewhere)
        XCTAssertNil(session.state(of: other.id), "an unchanged draft goes with its rule")
        XCTAssertEqual(session.rows.map(\.id), [base.id], "the changed draft stays reachable; the unchanged one goes")
        XCTAssertEqual(session.rows.first?.state, .deletedElsewhere)

        // Saving it again brings the rule back as a saved one, listed once.
        session.update(rules: [other, session.draft(for: base.id)!.rule!])
        XCTAssertEqual(session.rows.map(\.id), [other.id, base.id])
        XCTAssertEqual(session.state(of: base.id), .clean)
    }

    func testDeletedElsewhereDraftsFollowTheSavedRulesInOrder() {
        var session = RuleEditorSession(rules: [base, other])
        let fresh = session.newDraft()
        edited(&session)
        session.update(rules: [other])
        XCTAssertEqual(session.rows.map(\.id), [other.id, fresh, base.id])
        session.discardChanges(base.id)
        XCTAssertEqual(session.rows.map(\.id), [other.id, fresh])
    }

    func testOwnSaveLandsClean() {
        var session = RuleEditorSession(rules: [base])
        edited(&session)
        let actionIDs = session.draft(for: base.id)!.actions.map(\.id)
        session.update(rules: [session.draft(for: base.id)!.rule!])
        XCTAssertEqual(session.state(of: base.id), .clean)
        XCTAssertEqual(session.draft(for: base.id)!.actions.map(\.id), actionIDs, "identities survive the save")
    }

    func testNewRuleLifecycle() {
        var session = RuleEditorSession(rules: [base])
        let id = session.newDraft()
        XCTAssertEqual(session.state(of: id), .new)
        XCTAssertEqual(session.rows.map(\.id), [base.id, id])
        session.updateDraft(id) { draft in
            draft.trigger = .trackpadTap(fingers: 3)
            draft.addAction(.hideFrontApp)
        }
        let rule = session.draft(for: id)!.rule!
        session.update(rules: [base, rule])
        XCTAssertEqual(session.state(of: id), .clean)
        XCTAssertEqual(session.rows.map(\.id), [base.id, id], "listed once")

        let dropped = session.newDraft()
        session.discardChanges(dropped)
        XCTAssertNil(session.state(of: dropped))
        XCTAssertNil(session.draft(for: dropped))
    }

    func testListSwitchIsNotMistakenForAnOutsideChange() {
        var session = RuleEditorSession(rules: [base])
        edited(&session)
        session.noteEnabledChange(base.id, enabled: false)
        var off = base
        off.enabled = false
        session.update(rules: [off])
        XCTAssertEqual(session.state(of: base.id), .modified)
        XCTAssertEqual(session.draft(for: base.id)?.enabled, false)
    }

    func testRecordingOutcomes() {
        var session = RuleEditorSession(rules: [base])
        let target = RuleEditorSession.RecordingTarget.trigger(ruleID: base.id)
        let combo = KeyCombo(key: "k", modifiers: [.cmd])

        XCTAssertEqual(session.apply(.cancelled, to: target), .cancelled)
        XCTAssertEqual(session.apply(.timedOut, to: target), .timedOut(seconds: 10))
        XCTAssertEqual(session.state(of: base.id), .clean)

        XCTAssertNil(session.apply(.recorded(.keyboardShortcut(combo: combo)), to: target))
        XCTAssertEqual(session.draft(for: base.id)?.trigger, .keyboardShortcut(combo: combo))
        XCTAssertEqual(session.state(of: base.id), .modified, "recorded into the draft, not saved")

        let actionID = session.draft(for: base.id)!.actions[0].id
        session.updateDraft(base.id) { $0.actions[0].action = ActionKind.sendShortcut.makeDefault() }
        let keys = RuleEditorSession.RecordingTarget.keys(ruleID: base.id, actionID: actionID)
        XCTAssertEqual(session.apply(.recorded(.trackpadTap(fingers: 3)), to: keys), .notAKeyCombo)
        XCTAssertNil(session.apply(.recorded(.keyboardShortcut(combo: combo)), to: keys))
        XCTAssertEqual(session.draft(for: base.id)?.actions[0].action, .sendShortcut(combo: combo))

        XCTAssertNil(session.apply(.recorded(.trackpadTap(fingers: 3)), to: .trigger(ruleID: UUID())), "gone: nothing to do")
    }

    func testNoticesNeverContainKeys() {
        let notices: [RuleEditorSession.RecordingNotice] = [.cancelled, .timedOut(seconds: 10), .notAKeyCombo]
        for notice in notices {
            XCTAssertFalse(notice.message.contains("⌘"))
        }
    }
}
