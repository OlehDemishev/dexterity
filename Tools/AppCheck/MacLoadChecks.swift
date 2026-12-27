import AppKit
import DexterityCore
import DexterityEngine

/// Mac load (#172): the menu's and Settings' model on the engine with a made-up Mac, the rows, the menu bar numbers, the
/// notifications (never a real one) and how the menu's section learns that it is on screen.
private final class FakeNotifications: NotificationSending {
    var answer = NotificationPermission.allowed
    private(set) var requests = 0
    private(set) var sent: [(id: String, title: String, body: String)] = []

    func permission(_ done: @escaping (NotificationPermission) -> Void) { done(answer) }
    func request(_ done: @escaping (NotificationPermission) -> Void) {
        requests += 1
        done(answer)
    }
    func send(id: String, title: String, body: String) { sent.append((id, title, body)) }
}

/// Says it is visible or not without ever being ordered on screen.
private final class StubWindow: NSWindow {
    var shown = false
    override var isVisible: Bool { shown }
}

let macLoadChecks: [Check] = [
    Check(name: "mac load: off until switched on; read only while the section is on screen") { h in
        let model = h.app.macLoad
        h.expect(!model.state.enabled, "the module is on by itself")
        h.expect(!MenuSection.visible(h.app.modules).contains(.mac), "the menu has its section while it is off")
        model.sectionVisible(true)
        h.pump(0.2)
        h.expect(h.fake.macLoadReads == 0, "read while off")
        model.sectionVisible(false)
        model.setEnabled(true)
        h.pump(0.2)
        h.expect(MenuSection.visible(h.app.modules).contains(.mac), "no section")
        h.expect(h.fake.macLoadReads == 0 && h.fake.macLoadDelay == nil, "read with nothing asking")
        model.sectionVisible(true)
        h.expect(h.fake.macLoadReads == 1 && h.fake.macLoadDelay == 2, "not read at once: \(h.fake.macLoadReads)")
        h.pump(0.3)
        h.expect(model.state.snapshot?.memoryUsed == 9 << 30, "the reading did not arrive")
        h.expect(model.state.processes.map(\.name) == ["made-up"], "no processes")
        h.expect(model.menuBarText == nil, "numbers in the menu bar without being asked")
        model.sectionVisible(false)
        h.expect(h.fake.macLoadDelay == nil, "the timer is left after the section went")
        h.pump(0.2)
        h.expect(model.state.snapshot == nil && model.state.processes.isEmpty, "the readings are kept")
        h.expect(h.app.message == nil, "an error: \(h.app.message ?? "")")
    },
    Check(name: "mac load: numbers in the menu bar, only by choice") { h in
        let model = h.app.macLoad
        model.setEnabled(true)
        model.change { $0.menuBarMemory = true }
        h.expect(h.fake.macLoadDelay != nil, "nothing reads for the menu bar")
        h.pump(0.3)
        h.expect(model.menuBarText == MacLoadText.memory(9 << 30), "memory: \(model.menuBarText ?? "nil")")
        model.change { $0.menuBarProcessor = true }
        h.pump(0.3)
        h.expect(model.menuBarText == "— · \(MacLoadText.memory(9 << 30))", "both: \(model.menuBarText ?? "nil")")
        model.setEnabled(false)
        h.pump(0.3)
        h.expect(model.menuBarText == nil && h.fake.macLoadDelay == nil, "switched off, it still shows or reads")
        // The width stays from reading to reading, so the icon does not move.
        func width(_ load: Double, _ used: UInt64) -> CGFloat {
            let state = MacLoadState(enabled: true, settings: MacLoadSettings(menuBarProcessor: true, menuBarMemory: true),
                                     snapshot: MacSnapshot(processor: load, memoryUsed: used))
            return MenuBarGlyph.numbers(MacLoadText.menuBar(state) ?? "", symbol: "hand.tap", awake: false).size.width
        }
        h.expect(width(9.4, 12 << 30) == width(9.6, (12 << 30) + (350 << 20)), "9 % and 10 %, 12.0 and 12.3 GB")
        let image = MenuBarGlyph.numbers("12 % · 9.4 GB", symbol: "hand.tap", awake: false)
        let wider = MenuBarGlyph.numbers("88 % · 9.4 GB", symbol: "hand.tap", awake: false)
        h.expect(image.isTemplate && image.size.width > 40, "the image: \(image.size)")
        h.expect(image.size.width == wider.size.width, "digits of different widths")
        h.expect((image.accessibilityDescription ?? "").contains("12 % · 9.4 GB"), "VoiceOver does not say the numbers")
    },
    Check(name: "mac load: rows say what is known, a dash for what is not, and what is high in words") { h in
        func rows(_ snapshot: MacSnapshot?) -> [MacRow] { MacRow.rows(MacLoadState(enabled: true, snapshot: snapshot)) }
        let empty = rows(nil)
        h.expect(empty.map(\.id) == [.processor, .memory, .disk, .network], "rows without a reading: \(empty.map(\.id))")
        h.expect(empty.allSatisfy { $0.value == MacLoadText.dash && $0.share == nil && !$0.high }, "not a dash")
        h.expect(empty.allSatisfy { !$0.spoken.contains(MacLoadText.dash) && !$0.spoken.contains("0") }, "VoiceOver")
        let calm = rows(MacSnapshot(processor: 12, memoryUsed: 8 << 30, memoryTotal: 16 << 30, pressure: .normal, graphics: 5,
                                    diskFree: 100_000_000_000, diskTotal: 500_000_000_000, received: 0, sent: 1000,
                                    battery: MacBattery(percent: 80, charging: false, onAC: false, minutesLeft: 200)))
        h.expect(calm.map(\.id) == [.processor, .memory, .graphics, .disk, .network, .battery], "\(calm.map(\.id))")
        h.expect(calm.allSatisfy { !$0.high && !$0.spoken.isEmpty }, "something is high")
        let busy = rows(MacSnapshot(processor: 95, memoryUsed: 15 << 30, memoryTotal: 16 << 30, pressure: .critical, graphics: 99,
                                    diskFree: 1_000_000_000, diskTotal: 500_000_000_000,
                                    battery: MacBattery(percent: 9, charging: false, onAC: false)))
        let high = busy.filter(\.high)
        h.expect(high.map(\.id) == [.processor, .memory, .graphics, .disk, .battery], "high: \(high.map(\.id))")
        h.expect(high.allSatisfy { row in row.note.map { row.spoken.contains($0) } ?? false }, "colour only")
    },
    Check(name: "mac load: notifications go on only if macOS allows them, and are sent as told") { h in
        let sender = FakeNotifications()
        h.app.macLoad.setEnabled(true)
        let model = MacLoadModel(app: h.app, notifications: sender)
        h.expect(sender.requests == 0, "asked before the user did")
        sender.answer = .denied
        model.setNotifications(true)
        h.expect(sender.requests == 1 && !model.settings.notifications && model.permission == .denied, "it claims to work")
        sender.answer = .allowed
        model.setNotifications(true)
        h.expect(model.settings.notifications && model.permission == .allowed, "not on")
        model.alert(.disk(free: 8_000_000_000))
        model.alert(.battery(percent: 10))
        h.expect(sender.sent.map(\.id) == ["app.dexterity.mac-load.disk", "app.dexterity.mac-load.battery"], "\(sender.sent.map(\.id))")
        h.expect(sender.sent.allSatisfy { !$0.title.isEmpty && !$0.body.isEmpty }, "empty texts")
        // Refused later in System Settings: the switch goes off when Settings are looked at.
        sender.answer = .denied
        model.refreshPermission()
        h.expect(!model.settings.notifications, "still on")
        model.setNotifications(false)
        h.expect(sender.requests == 2, "switching off asked")
        // On in the file, but this Mac was never asked: no claim to work.
        sender.answer = .notAsked
        model.change { $0.notifications = true }
        model.refreshPermission()
        h.expect(!model.settings.notifications && sender.requests == 2, "on without a permission")
    },
    Check(name: "mac load: the section is told when its window is shown and ordered out") { h in
        var said: [Bool] = []
        let tracker = VisibilityTracker { said.append($0) }
        let window = StubWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        tracker.attach(window)
        h.expect(said == [], "a window not shown: \(said)")
        @MainActor func tell(_ name: Notification.Name) {
            NotificationCenter.default.post(name: name, object: window)
            h.pump(0.05)
        }
        window.shown = true
        tell(NSWindow.didBecomeKeyNotification)
        window.shown = false
        tell(NSWindow.didChangeOcclusionStateNotification)
        window.shown = true
        tell(NSWindow.didChangeOcclusionStateNotification)
        tell(NSWindow.willCloseNotification)
        tell(NSWindow.didBecomeKeyNotification)
        // Another section: the view leaves the window.
        tracker.attach(nil)
        h.expect(said == [true, false, true, false, true, false], "\(said)")
        // The window goes and macOS says nothing of it.
        said = []
        let silent = VisibilityTracker(interval: 0.05) { said.append($0) }
        window.shown = true
        silent.attach(window)
        window.shown = false
        h.pump(0.3)
        h.expect(said == [true, false], "a window that went without a word: \(said)")
    }
]
