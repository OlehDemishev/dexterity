import XCTest
@testable import DexterityCore

/// Every action reads and writes exactly as before `switchWindows` (ADR-0004): the file format of the older
/// actions is pinned here, written out by hand.
final class ActionCodingTests: XCTestCase {
    private func json(_ action: Action) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(action), as: UTF8.self)
    }

    func testEveryOlderActionIsWrittenAsItAlwaysWas() throws {
        let cases: [(Action, String)] = [
            (.quitFrontApp, #"{"quitFrontApp":{}}"#),
            (.forceQuitFrontApp, #"{"forceQuitFrontApp":{}}"#),
            (.hideFrontApp, #"{"hideFrontApp":{}}"#),
            (.closeFrontWindow, #"{"closeFrontWindow":{}}"#),
            (.minimizeFrontWindow, #"{"minimizeFrontWindow":{}}"#),
            (.sendShortcut(combo: KeyCombo(key: "c", modifiers: [.cmd])), #"{"sendShortcut":{"combo":{"key":"c","modifiers":["cmd"]}}}"#),
            (.openApp(bundleID: "a.b"), #"{"openApp":{"bundleID":"a.b"}}"#),
            (.openURL(url: "https://x.y"), #"{"openURL":{"url":"https:\/\/x.y"}}"#),
            (.runShell(command: "ls"), #"{"runShell":{"command":"ls"}}"#),
            (.runAppleScript(source: "beep"), #"{"runAppleScript":{"source":"beep"}}"#),
            (.snapWindow(position: .leftHalf), #"{"snapWindow":{"position":"leftHalf"}}"#),
            (.system(command: .lockScreen), #"{"system":{"command":"lockScreen"}}"#),
            (.showHUD(text: "hi"), #"{"showHUD":{"text":"hi"}}"#),
            (.delay(seconds: 0.5), #"{"delay":{"seconds":0.5}}"#),
            (.adjustLevel(level: .volume), #"{"adjustLevel":{"level":"volume"}}"#),
            (.middleClick, #"{"middleClick":{}}"#)
        ]
        for (action, text) in cases {
            XCTAssertEqual(try json(action), text)
            XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(text.utf8)), action)
        }
    }

    func testAnActionWithTwoKeysOrNoneOrAnUnknownOneDoesNotRead() {
        for text in [#"{}"#, #"{"quitFrontApp":{},"hideFrontApp":{}}"#, #"{"teleport":{}}"#, #"{"delay":{}}"#,
                     #"{"delay":{"seconds":"x"}}"#, #"{"adjustLevel":{"level":"contrast"}}"#, #"{"quitFrontApp":3}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(Action.self, from: Data(text.utf8)), text)
        }
    }
}
