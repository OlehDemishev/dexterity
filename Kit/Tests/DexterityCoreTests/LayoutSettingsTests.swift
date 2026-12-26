import XCTest
@testable import DexterityCore

/// Keyboard layouts per app and the label (#110, ADR-0055 points 5 to 7): the settings, the decider, the names and the geometry.
final class LayoutSettingsTests: XCTestCase {
    private let all: Set<String> = ["us", "de", "uk"]

    func testDefaultsAndLenientDecoding() throws {
        XCTAssertEqual(LayoutModuleSettings(settings: ModuleSettings()),
                       LayoutModuleSettings(apps: [], otherApps: nil, remember: false, labelPlace: .textCursor, labelSeconds: 0.8))
        var module = ModuleSettings()
        module.options["layouts"] = #"{"apps":[{"app":"a.b","layout":"de"},7,{"app":"c.d"}],"labelPlace":"moon","labelSeconds":60}"#
        let read = LayoutModuleSettings(settings: module)
        XCTAssertEqual(read.apps, [AppLayout(app: "a.b", layout: "de"), AppLayout(app: "c.d", layout: "")])
        XCTAssertEqual(read.labelPlace, .textCursor)
        XCTAssertEqual(read.labelSeconds, 3)
        XCTAssertEqual(LayoutModuleSettings(labelSeconds: 0).labelSeconds, 0.3)
        XCTAssertEqual(LayoutModuleSettings(labelSeconds: .nan).labelSeconds, 0.8)
        module.options["layouts"] = "not json"
        XCTAssertEqual(LayoutModuleSettings(settings: module), LayoutModuleSettings())
    }

    func testWritingAndReadingBack() {
        let settings = LayoutModuleSettings(apps: [AppLayout(app: "a.b", layout: "de")], otherApps: "us", remember: true,
                                            labelPlace: .middle, labelSeconds: 1.5)
        var module = ModuleSettings()
        module.options["kept"] = "1"
        settings.write(into: &module)
        XCTAssertEqual(LayoutModuleSettings(settings: module), settings)
        LayoutModuleSettings().write(into: &module)
        XCTAssertEqual(module.options, ["kept": "1"])
    }

    func testWhichLayout() {
        var settings = LayoutModuleSettings(apps: [AppLayout(app: "Editor", layout: "de"), AppLayout(app: "editor", layout: "uk"),
                                                   AppLayout(app: "gone", layout: "fr")])
        XCTAssertEqual(settings.layout(for: "editor", remembered: [:], available: all), "de", "the first line")
        XCTAssertNil(settings.layout(for: "chat", remembered: ["chat": "uk"], available: all), "remember is off")
        settings.otherApps = "us"
        XCTAssertEqual(settings.layout(for: "chat", remembered: [:], available: all), "us")
        XCTAssertNil(settings.layout(for: "gone", remembered: ["gone": "uk"], available: all), "listed, its layout is gone")
        settings.remember = true
        XCTAssertEqual(settings.layout(for: "chat", remembered: ["chat": "uk"], available: all), "uk")
        XCTAssertEqual(settings.layout(for: "chat", remembered: ["chat": "fr"], available: all), "us", "the remembered one is gone")
        XCTAssertEqual(settings.layout(for: "editor", remembered: ["editor": "uk"], available: all), "de", "listed comes first")
        settings.otherApps = "fr"
        XCTAssertNil(settings.layout(for: "mail", remembered: [:], available: all))
    }

    func testAnIncompleteLineDoesNotHideTheCompleteOne() {
        let settings = LayoutModuleSettings(apps: [AppLayout(app: "editor", layout: ""), AppLayout(app: "editor", layout: "uk")])
        XCTAssertEqual(settings.layout(for: "editor", remembered: [:], available: all), "uk")
        XCTAssertEqual(settings.problems(available: all), [.incomplete])
    }

    func testProblems() {
        let settings = LayoutModuleSettings(apps: [AppLayout(app: "a", layout: "de"), AppLayout(app: "A", layout: "uk"),
                                                   AppLayout(app: "a", layout: "us"), AppLayout(app: "b", layout: "fr"),
                                                   AppLayout(app: "c", layout: "")], otherApps: "fr")
        XCTAssertEqual(settings.problems(available: all),
                       [.listedTwice(app: "A"), .layoutMissing(app: "b"), .incomplete, .otherLayoutMissing])
        XCTAssertEqual(settings.problems(available: []), [.listedTwice(app: "A"), .incomplete], "nothing is known to be gone")
    }

    func testShortNames() {
        func short(_ language: String?, _ name: String) -> String { KeyboardLayoutInfo(id: "x", name: name, language: language).shortName }
        XCTAssertEqual(short("de", "German"), "DE")
        XCTAssertEqual(short("uk", "Ukrainian"), "UK")
        XCTAssertEqual(short("zh-Hans", "Pinyin"), "ZH")
        XCTAssertEqual(short("yue", "Cantonese"), "YUE")
        XCTAssertEqual(short(nil, "Colemak"), "CO")
        XCTAssertEqual(short("", "U.S."), "US")
        XCTAssertEqual(short("mis-x", "ß"), "MIS")
        XCTAssertEqual(short(nil, "ßß"), "SSS")
        XCTAssertEqual(short(nil, "⌨"), "⌨")
        XCTAssertEqual(short(nil, "  "), "?")
    }

    // MARK: - The label's place

    private typealias Screen = LayoutLabelPlacement.Screen
    private let primary = Screen(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 50, width: 1000, height: 725))
    /// Left of the primary and lower: negative coordinates.
    private let left = Screen(frame: CGRect(x: -800, y: -200, width: 800, height: 600), visible: CGRect(x: -800, y: -200, width: 800, height: 575))
    private let size = CGSize(width: 40, height: 30)

    private func origin(_ place: LayoutLabelPlace = .textCursor, caret: CGRect? = nil, field: CGRect? = nil,
                        pointer: CGPoint = CGPoint(x: 500, y: 400)) -> CGPoint? {
        LayoutLabelPlacement.origin(of: LayoutLabel(text: "DE", place: place, caret: caret, field: field, seconds: 1), size: size,
                                    screens: [primary, left], pointer: pointer)
    }

    func testUnderTheTextCursorOrAboveItAtTheBottom() {
        // Accessibility: 100 from the top of the primary screen, 16 high: Cocoa 684...700.
        XCTAssertEqual(origin(caret: CGRect(x: 200, y: 100, width: 0, height: 16)), CGPoint(x: 200, y: 684 - 4 - 30))
        // At the bottom of the visible screen: above.
        XCTAssertEqual(origin(caret: CGRect(x: 200, y: 730, width: 1, height: 16)), CGPoint(x: 200, y: 70 + 4))
        // At the right edge: kept inside.
        XCTAssertEqual(origin(caret: CGRect(x: 995, y: 100, width: 0, height: 16))?.x, 960)
    }

    func testTheSecondScreenWithNegativeCoordinates() {
        // Cocoa y = 800 - (700 + 16) = 84.
        XCTAssertEqual(origin(caret: CGRect(x: -500, y: 700, width: 0, height: 16)), CGPoint(x: -500, y: 84 - 4 - 30))
    }

    func testNonsenseGoesToTheFieldThenToThePointer() {
        let atPointer = CGPoint(x: 512, y: 400 - 12 - 30)
        let field = CGRect(x: 100, y: 200, width: 300, height: 24)
        let atField = CGPoint(x: 100, y: 576 - 4 - 30)
        for caret in [nil, CGRect(x: 0, y: 800, width: 0, height: 0), CGRect(x: 5000, y: 100, width: 0, height: 16),
                      CGRect(x: 200, y: 100, width: 600, height: 16), CGRect(x: 200, y: 100, width: 2, height: 900),
                      CGRect(x: CGFloat.nan, y: 100, width: 2, height: 16), CGRect(x: 200, y: 100, width: CGFloat.infinity, height: 16)] {
            XCTAssertEqual(origin(caret: caret, field: field), atField, "\(String(describing: caret))")
            XCTAssertEqual(origin(caret: caret), atPointer, "\(String(describing: caret))")
        }
        for field in [CGRect(x: 100, y: 200, width: 0, height: 0), CGRect(x: 0, y: 0, width: 4000, height: 20),
                      CGRect(x: 100, y: -9000, width: 300, height: 24), CGRect(x: 0, y: 0, width: 900, height: 9000)] {
            XCTAssertEqual(origin(field: field), atPointer, "\(field)")
        }
    }

    func testPointerMiddleAndOff() {
        XCTAssertEqual(origin(.pointer, caret: CGRect(x: 200, y: 100, width: 0, height: 16)), CGPoint(x: 512, y: 358))
        XCTAssertEqual(origin(.pointer, pointer: CGPoint(x: 999, y: 51)), CGPoint(x: 960, y: 50))
        XCTAssertEqual(origin(.pointer, pointer: CGPoint(x: -790, y: 390)), CGPoint(x: -778, y: 345))
        XCTAssertEqual(origin(.middle), CGPoint(x: 480, y: 397.5))
        XCTAssertEqual(origin(.middle, pointer: CGPoint(x: -400, y: 0)), CGPoint(x: -420, y: 72.5))
        XCTAssertNil(origin(.off))
        XCTAssertNil(LayoutLabelPlacement.origin(of: LayoutLabel(text: "DE", place: .pointer, seconds: 1), size: size, screens: [],
                                                 pointer: .zero))
    }
}
