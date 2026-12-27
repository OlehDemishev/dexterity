import XCTest
@testable import DexterityCore

/// Quick actions (#172, ADR-0062): which volumes are ejected, what a script's end means, the settings, the rules' new commands
/// and who may ask for the Trash.
final class QuickActionsTests: XCTestCase {
    private let startup: Set<String> = ["disk3", "device:internal"]

    private func volume(_ path: String, local: Bool? = true, ejectable: Bool? = false, removable: Bool? = false,
                        internal isInternal: Bool? = false, browsable: Bool? = true, devices: Set<String>? = nil) -> MountedVolume {
        MountedVolume(path: path, name: String(path.split(separator: "/").last ?? "Macintosh HD"), isLocal: local,
                      isEjectable: ejectable, isRemovable: removable, isInternal: isInternal, isBrowsable: browsable,
                      devices: devices ?? [path])
    }

    private var root: MountedVolume { volume("/", internal: true, devices: startup) }

    private func chosen(_ volumes: [MountedVolume], protected: [String] = []) -> [String] {
        EjectChoice.choose([root] + volumes, protected: protected).map(\.path)
    }

    func testOnlyLocalEjectableRemovableOrExternalVolumes() {
        XCTAssertEqual(chosen([
            volume("/Volumes/USB", ejectable: true, removable: true, internal: nil),
            volume("/Volumes/SSD"),
            volume("/Volumes/Card", removable: true, internal: true),
            volume("/Volumes/Image", ejectable: true, internal: nil),
            volume("/Volumes/Second", internal: true),
            volume("/Volumes/Unknown", internal: nil),
            volume("/Volumes/Share", local: false, ejectable: true, internal: nil),
            volume("/Volumes/WhoKnows", local: nil, ejectable: true),
            volume("/Volumes/Hidden", ejectable: true, browsable: false),
            volume("/Volumes/Maybe", ejectable: true, browsable: nil),
        ]), ["/Volumes/USB", "/Volumes/SSD", "/Volumes/Card", "/Volumes/Image"])
    }

    func testNeverTheStartupDiskNorADiskThatHoldsTheAppOrTheConfigFolder() {
        // Booted from an external disk: everything on it looks external.
        let boot = volume("/", ejectable: true, devices: startup)
        let beside = volume("/Volumes/Other system", devices: ["disk7", "device:internal"])
        let same = volume("/Volumes/Another volume", devices: ["disk3", "x"])
        let apps = volume("/Volumes/Apps", devices: ["disk4", "device:apps"])
        let sibling = volume("/Volumes/Apps partition", devices: ["disk4"])
        let config = volume("/Volumes/Apps/Home", devices: ["disk5"])
        let free = volume("/Volumes/Free", devices: ["disk6"])
        let volumes = [boot, beside, same, apps, sibling, config, free]
        XCTAssertEqual(EjectChoice.choose(volumes, protected: ["/Volumes/Apps/Dexterity.app", "/Volumes/Apps/Home/Library/x"])
            .map(\.path), ["/Volumes/Free"])
        // A path on the startup volume protects only that.
        XCTAssertEqual(EjectChoice.choose(volumes, protected: ["/volumes/apps/dexterity.app"]),
                       EjectChoice.choose(volumes, protected: ["/Volumes/Apps/Dexterity.app"]), "written in another case")
        XCTAssertEqual(EjectChoice.choose(volumes, protected: ["/Applications/Dexterity.app"]).map(\.path),
                       ["/Volumes/Apps", "/Volumes/Apps partition", "/Volumes/Apps/Home", "/Volumes/Free"])
        // A name that only begins alike is another volume.
        XCTAssertEqual(chosen([volume("/Volumes/A"), volume("/Volumes/A 1")], protected: ["/Volumes/A 1/x"]), ["/Volumes/A"])
    }

    func testTheWholeDiskOfABSDName() {
        XCTAssertEqual(EjectChoice.wholeDisk("/dev/disk3s1s1"), "disk3")
        XCTAssertEqual(EjectChoice.wholeDisk("/dev/disk12"), "disk12")
        XCTAssertNil(EjectChoice.wholeDisk("//user@server/share"))
        XCTAssertNil(EjectChoice.wholeDisk("/dev/diskette"))
    }

    func testReadingAScriptsEnd() {
        func read(_ status: Int32?, _ errors: String = "", timedOut: Bool = false) -> QuickScriptFailure? {
            QuickScriptFailure.read(QuickScriptRun(status: status, errorOutput: errors, timedOut: timedOut))
        }
        XCTAssertNil(read(0))
        XCTAssertEqual(read(1, "execution error: Not authorised to send Apple events to Finder. (-1743)\n"), .notAllowed)
        XCTAssertNil(read(1, "execution error: Finder got an error: User canceled. (-128)\n"))
        XCTAssertEqual(read(1, "execution error: something (-10000)"), .failed)
        XCTAssertEqual(read(nil), .failed)
        XCTAssertEqual(read(nil, timedOut: true), .timedOut)
    }

    func testTheScriptsAreFixed() {
        XCTAssertEqual(QuickScript.allCases.map(\.source), [
            "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode",
            "tell application \"Finder\" to empty trash"
        ])
    }

    func testSettingsAreLenientAndShowEverythingByDefault() throws {
        XCTAssertEqual(QuickActionsSettings().shown, QuickAction.allCases)
        func read(_ text: String) -> QuickActionsSettings {
            var settings = ModuleSettings()
            settings.options[QuickActionsSettings.optionKey] = text
            return QuickActionsSettings(settings: settings)
        }
        XCTAssertEqual(read("{}"), QuickActionsSettings())
        XCTAssertEqual(read("nonsense"), QuickActionsSettings())
        XCTAssertEqual(read(#"{"hidden":["emptyTrash","somethingNew"],"more":1}"#).shown, [.darkMode, .lockScreen, .displayOff, .ejectDisks])
        var written = ModuleSettings()
        QuickActionsSettings(hidden: [.ejectDisks]).write(into: &written)
        XCTAssertEqual(QuickActionsSettings(settings: written), QuickActionsSettings(hidden: [.ejectDisks]))
        XCTAssertEqual(ModuleOptions.unreadable(in: written), [])
        written.options[QuickActionsSettings.optionKey] = "["
        XCTAssertEqual(ModuleOptions.unreadable(in: written), [QuickActionsSettings.optionKey])
        QuickActionsSettings().write(into: &written)
        XCTAssertNil(written.options[QuickActionsSettings.optionKey])
    }

    func testTheNewCommandsOfARule() throws {
        for command in [SystemCommand.toggleDarkMode, .ejectDisks, .emptyTrash] {
            let action = Action.system(command: command)
            let data = try JSONEncoder().encode(action)
            XCTAssertEqual(try JSONDecoder().decode(Action.self, from: data), action)
            XCTAssertTrue(action.isQuickAction)
            XCTAssertFalse(action.executesCode)
            XCTAssertEqual(action.needsApproval, command == .emptyTrash, command.rawValue)
            XCTAssertFalse(command.title.isEmpty)
        }
        XCTAssertFalse(Action.system(command: .lockScreen).isQuickAction)
        XCTAssertEqual(Set(QuickAction.allCases.map(\.command)),
                       [.toggleDarkMode, .lockScreen, .sleepDisplay, .ejectDisks, .emptyTrash])
        // An older version does not know the word: the rule is unreadable there, and kept.
        XCTAssertThrowsError(try JSONDecoder().decode(Action.self, from: Data(#"{"system":{"command":"emptyTrashNow"}}"#.utf8)))
    }

    func testOnlyTheAppStartsEmptyingTheTrash() {
        let trash = Action.system(command: .emptyTrash)
        let rule = Rule(name: "Trash", trigger: .trackpadTap(fingers: 5), actions: [.hideFrontApp, trash], allowExternalRun: true)
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertEqual(transport.decision(for: .runActions(actions: [trash])), .deny, "\(transport)")
            XCTAssertEqual(transport.decision(for: .performQuickAction(action: .emptyTrash)), .deny, "\(transport)")
            XCTAssertEqual(transport.decision(for: .confirmEmptyTrash(question: 1)), .deny, "\(transport)")
            XCTAssertFalse(transport.mayRun(rule), "\(transport)")
        }
        XCTAssertEqual(Transport.ui.decision(for: .runActions(actions: [trash])), .allow)
        XCTAssertTrue(Transport.ui.mayRun(rule))
    }

    func testNoticesSaySomething() {
        let notices: [QuickNotice] = [.ejected(count: 2), .nothingToEject, .notEjected(names: ["A", "B\u{202E}"]),
                                      .notAllowed(.toggleDarkMode), .notAllowed(.emptyTrash), .timedOut(.toggleDarkMode),
                                      .timedOut(.emptyTrash), .failed(.toggleDarkMode), .failed(.emptyTrash)]
        Loc.$override.withValue("en") {
            XCTAssertEqual(Set(notices.map(\.text)).count, notices.count)
            XCTAssertTrue(notices[2].text.contains("A, B"))
            XCTAssertFalse(notices[2].text.contains("\u{202E}"), "a name cannot reorder the sentence")
        }
        XCTAssertEqual(notices.filter { !$0.isFailure }, [.ejected(count: 2), .nothingToEject])
    }
}
