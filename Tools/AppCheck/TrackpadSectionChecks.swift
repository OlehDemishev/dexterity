import AppKit
import Combine
import SwiftUI
import DexterityCore
import DexterityEngine

/// The section Trackpad of the main window (#180, ADR-0064): its pages, when the levels are read, the ways in, and what its
/// buttons and sliders do.
private extension Harness {
    var trackpad: TrackpadSectionModel { app.trackpadSection }

    /// The main window with the sidebar, off screen and as accessibility sees it. Never on screen.
    func shownWindow() -> FreeWindow {
        let size = MainWindow.minimumSize
        let view = MainWindow(window: app.mainWindow)
            .environmentObject(app).environmentObject(editor).environmentObject(editor.apps)
            .frame(width: size.width, height: size.height)
        let window = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        pump(0.6)
        return window
    }

    func close(_ window: FreeWindow) {
        window.orderOut(nil)
        window.contentView = nil
    }

    /// SwiftUI's nodes answer the methods without conforming to the protocol.
    func elements(in window: FreeWindow, _ role: NSAccessibility.Role) -> [AnyObject] {
        accessibilityElements(window).filter { ($0.accessibilityRole?() ?? nil) == role }
    }

    func press(_ label: String, in window: FreeWindow) {
        let button = elements(in: window, .button).first { ($0.accessibilityLabel?() ?? nil) == label }
        expect(button != nil, "no button \(label)")
        _ = button?.accessibilityPerformPress?()
        pump(0.3)
    }
}

/// An app starts, or quits, as macOS would say it. Nothing is started.
@MainActor private func appChange(_ name: NSNotification.Name) {
    NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared)
}

let trackpadSectionChecks: [Check] = [
    Check(name: "trackpad section: the pages and their order") { h in
        h.expect(TrackpadPage.allCases == [.edges, .sensitivity, .palm], "pages: \(TrackpadPage.allCases)")
        h.expect(Set(TrackpadPage.allCases.map(\.title)).count == TrackpadPage.allCases.count, "two pages with one name")
        h.expect(h.trackpad.page == .edges, "the section does not begin with the edges")
    },
    Check(name: "trackpad section: the levels are read only while the page with the edges is on screen") { h in
        let window = h.app.mainWindow
        @MainActor func reads(_ expected: Int, _ what: String, _ act: () -> Void) {
            let before = h.fake.levelReads
            act()
            h.pump(0.05)
            h.expect(h.fake.levelReads - before == expected, "\(what): read \(h.fake.levelReads - before) times, not \(expected)")
        }
        @MainActor func everythingChanges() {
            appChange(NSWorkspace.didLaunchApplicationNotification)
            appChange(NSWorkspace.didTerminateApplicationNotification)
            window.windowActivityChanged(active: false)
            window.windowActivityChanged(active: true)
        }
        reads(0, "with the window closed") {
            _ = window.choose(.trackpad)
            everythingChanges()
        }
        reads(1, "as the window opens") { window.windowOpened() }
        reads(1, "an app starts") { appChange(NSWorkspace.didLaunchApplicationNotification) }
        reads(1, "an app quits") { appChange(NSWorkspace.didTerminateApplicationNotification) }
        reads(0, "the window goes back") { window.windowActivityChanged(active: false) }
        reads(1, "the window comes to the front") { window.windowActivityChanged(active: true) }
        reads(0, "on another page") {
            h.trackpad.choose(.sensitivity)
            everythingChanges()
            h.trackpad.choose(.palm)
            everythingChanges()
        }
        reads(1, "back on the page") { h.trackpad.choose(.edges) }
        reads(0, "in another section") {
            _ = window.choose(.rules)
            everythingChanges()
        }
        reads(1, "back in the section") { _ = window.choose(.trackpad) }
        reads(0, "after closing") {
            window.windowClosed()
            everythingChanges()
        }
    },
    Check(name: "trackpad section: what was read is shown, and shown anew as it changes") { h in
        h.app.mainWindow.windowOpened()
        var changes = 0
        let watch = h.trackpad.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        _ = h.app.mainWindow.choose(.trackpad)
        h.expect(h.trackpad.levels.first { $0.level == .volume }?.unavailable == .noOutput, "\(h.trackpad.levels)")
        changes = 0
        h.fake.setLevelReading(.volume, .available(value: 0.5, muted: false, target: 1))
        appChange(NSWorkspace.didLaunchApplicationNotification)
        h.expect(h.trackpad.levels.first { $0.level == .volume }?.unavailable == nil && changes > 0, "not said: \(changes)")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "trackpad section: an edge shows the rule that works in every app, and none that is off") { h in
        let edge = Trigger.trackpadEdgeSlide(edge: .left)
        let some = Rule(name: "a", trigger: edge, onlyInApps: ["com.example.app"], actions: [.adjustLevel(level: .brightness)])
        let all = Rule(name: "b", trigger: edge, actions: [.adjustLevel(level: .volume)])
        let off = Rule(name: "c", enabled: false, trigger: edge, actions: [.adjustLevel(level: .brightness)])
        h.expect(TrackpadSectionModel.rule(for: .left, in: [off, some, all])?.name == "b", "not the one for every app")
        h.expect(TrackpadSectionModel.rule(for: .left, in: [off, some])?.name == "a", "not the one for some apps")
        h.expect(TrackpadSectionModel.rule(for: .left, in: [off]) == nil, "a rule that is off")
        h.expect(TrackpadSectionModel.rule(for: .right, in: [all]) == nil, "the other edge")
    },
    Check(name: "trackpad section: the sidebar and the tile of Overview lead to it") { h in
        let window = h.app.mainWindow
        window.windowOpened()
        h.expect(MainSection.trackpad.destination == .here(.trackpad), "the sidebar's entry leads elsewhere")
        h.expect(window.ready.contains(.trackpad), "it still has the arrow of another window")
        h.expect(window.choose(.trackpad) == nil && window.section == .trackpad && h.trackpad.isOpen, "the sidebar")
        h.trackpad.choose(.palm)
        window.showOverview()
        h.expect(window.choose(.trackpad) == nil && h.trackpad.page == .palm, "the page was not remembered")
        window.showOverview()
        h.expect(OverviewTile.trackpad.destination == .trackpad(.edges), "the tile leads elsewhere")
        if let destination = OverviewTile.trackpad.destination {
            h.expect(window.follow(destination) == nil && window.section == .trackpad && h.trackpad.page == .edges, "the tile")
        }
        window.windowClosed()
    },
    Check(name: "trackpad section: Show Rules lands on Rules with the trackpad chip") { h in
        h.app.mainWindow.windowOpened()
        _ = h.app.mainWindow.choose(.trackpad)
        h.editor.search = "nothing like this"
        h.editor.filter = .keyboard
        let window = h.shownWindow()
        defer { h.close(window) }
        h.press("Show Rules", in: window)
        h.expect(h.app.mainWindow.section == .rules, "not in Rules: \(h.app.mainWindow.section)")
        h.expect(h.editor.filter == .trackpad && h.editor.search.isEmpty, "filter \(h.editor.filter), search \(h.editor.search)")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "trackpad section: a changed step reaches the engine and is still shown after leaving and coming back") { h in
        h.app.mainWindow.windowOpened()
        h.app.mainWindow.showTrackpad(.sensitivity)
        let window = h.shownWindow()
        defer { h.close(window) }
        @MainActor func taps() -> AnyObject? { h.elements(in: window, .slider).first }
        @MainActor func value() -> String? {
            (taps() as? NSObject)?.value(forKey: "accessibilityValue").map { "\($0)" }
        }
        h.expect(taps() != nil, "no slider")
        _ = taps()?.accessibilityPerformIncrement?()
        h.pump(0.3)
        h.expect(h.fake.engine.settings.gestures.sensitivity[.taps] == 1, "the engine has \(h.fake.engine.settings.gestures.sensitivity)")
        let shown = value()
        _ = h.app.mainWindow.choose(.rules)
        h.pump(0.2)
        _ = h.app.mainWindow.choose(.trackpad)
        h.pump(0.5)
        let again = value()
        h.expect(h.trackpad.page == .sensitivity && shown == "1" && again == "1", "shown \(shown ?? "nothing"), then \(again ?? "nothing")")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "trackpad section: a recording of touches goes on after leaving") { outer in
        // A harness with a trackpad module; what it finds is the check's.
        let h = Harness(trackpad: true)
        defer {
            for problem in h.finish() { outer.expect(false, problem) }
            h.tearDown()
        }
        h.app.mainWindow.windowOpened()
        _ = h.app.mainWindow.choose(.trackpad)
        let window = h.shownWindow()
        defer { h.close(window) }
        h.press("Record touches", in: window)
        h.expect(h.fake.recordsTouches && h.app.status.recordingTouches, "nothing records")
        h.trackpad.choose(.palm)
        _ = h.app.mainWindow.choose(.rules)
        h.app.mainWindow.windowClosed()
        h.pump(0.2)
        h.expect(h.fake.recordsTouches && h.app.status.recordingTouches, "leaving ended the recording")
    }
]
