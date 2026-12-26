// The trial ADR-0059 asks for (#111). Not part of the app, and removed from this branch before it is merged.
// It sets one value, `HIDFKeyMode`, on keyboards that bring a map of media keys, asks for a few key presses in its own
// window and puts the value of System Settings back at the end. It reads F1 and F2 only, in its own window only, and
// writes no file. Its texts are in Russian because only the owner runs it.
//
//   swift trial.swift                  the trial
//   swift trial.swift --check          says which keyboards it would use; changes nothing, no window
//   swift trial.swift --pictures DIR   draws every step into PNGs with made-up answers; changes nothing, no window
import AppKit
import IOKit.hidsystem

let modeKey = "HIDFKeyMode" as CFString
let mapKey = "FnFunctionUsageMap" as CFString
let functionKeyCodes: Set<UInt16> = [122, 120] // F1, F2

final class Keyboards {
    private let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    let withMap: [IOHIDServiceClient]
    let keyboardCount: Int
    let numbers: Set<UInt64>

    init() {
        let all = (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient]) ?? []
        let keyboards = all.filter { IOHIDServiceClientConformsTo($0, 1, 6) != 0 }
        keyboardCount = keyboards.count
        numbers = Set(keyboards.compactMap { (IOHIDServiceClientGetRegistryID($0) as? NSNumber)?.uint64Value })
        withMap = keyboards.filter { service in
            guard let map = IOHIDServiceClientCopyProperty(service, mapKey) as? String else { return false }
            return !map.isEmpty
        }
    }

    func set(_ mode: Int) -> Bool {
        var taken = !withMap.isEmpty
        for service in withMap where !IOHIDServiceClientSetProperty(service, modeKey, mode as CFNumber) { taken = false }
        return taken
    }
}

/// What System Settings says now: 1 = F1, F2, … are standard function keys. Read only.
func systemMode() -> Int {
    let name = "com.apple.keyboard.fnState" as CFString
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
    return (CFPreferencesCopyAppValue(name, kCFPreferencesAnyApplication) as? Bool) == true ? 1 : 0
}

/// Which keyboard an event came from, by the number macOS gives the service (for #112: a time per keyboard, the built-in keyboard off).
/// Two functions Apple does not document, looked up by name; nil when they are missing or the event does not say.
func sender(of event: CGEvent) -> UInt64? {
    typealias Copy = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
    typealias Sender = @convention(c) (CFTypeRef) -> UInt64
    let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2)
    guard let copy = dlsym(anyLibrary, "CGEventCopyIOHIDEvent"), let ask = dlsym(anyLibrary, "IOHIDEventGetSenderID"),
          let source = unsafeBitCast(copy, to: Copy.self)(event)?.takeRetainedValue() else { return nil }
    return unsafeBitCast(ask, to: Sender.self)(source)
}

enum Step: Int, CaseIterable {
    case start, functionAlone, functionWithFn, mediaAlone, mediaWithFn, holdFunction, holdMedia, done

    var mode: Int? {
        switch self {
        case .functionAlone, .functionWithFn, .holdFunction: return 1
        case .mediaAlone, .mediaWithFn, .holdMedia: return 0
        case .start, .done: return nil
        }
    }

    var text: String {
        switch self {
        case .start:
            return "Проверим, может ли Dexterity переключать F1–F12.\n\nШесть коротких шагов. В конце всё вернётся, как было. "
                + "Системные настройки программа не меняет."
        case .functionAlone: return "Режим: обычные F-клавиши.\n\nНажми F1 один раз, без Fn."
        case .functionWithFn: return "Режим: обычные F-клавиши.\n\nНажми F1, удерживая Fn (глобус)."
        case .mediaAlone: return "Режим: яркость и громкость.\n\nНажми F1 один раз, без Fn."
        case .mediaWithFn: return "Режим: яркость и громкость.\n\nНажми F1, удерживая Fn (глобус)."
        case .holdFunction:
            return "Режим: обычные F-клавиши.\n\nНажми F1 и держи 3 секунды: за это время режим сменится. Потом отпусти и ответь."
        case .holdMedia:
            return "Режим: яркость и громкость.\n\nНажми кнопку «Начать», сразу зажми F1 и держи 4 секунды: за это время режим сменится. "
                + "Потом отпусти и ответь."
        case .done: return "Готово, всё возвращено, как было.\n\nНажми «Скопировать итог» и пришли его мне."
        }
    }

    var answers: [String] {
        switch self {
        case .start: return ["Начать"]
        case .functionAlone, .functionWithFn, .mediaAlone, .mediaWithFn: return ["Яркость изменилась", "Яркость не изменилась"]
        case .holdFunction: return ["Отпустил, всё тихо", "Клавиша залипла"]
        case .holdMedia: return ["Отпустил, всё тихо", "Яркость меняется сама"]
        case .done: return ["Скопировать итог", "Закрыть"]
        }
    }
}

final class Trial: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let keyboards: Keyboards
    let dry: Bool
    let modeBefore = systemMode()
    var step = Step.start
    var lines: [String] = []
    var downs = 0, repeats = 0, ups = 0
    var switchPlanned = false, waitingToStart = false, changed = false, restored = true
    var sources = (known: 0, unknown: 0, none: 0)
    var signals: [DispatchSourceSignal] = []

    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 330), styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
    let title = NSTextField(labelWithString: "")
    let body = NSTextField(wrappingLabelWithString: "")
    let seen = NSTextField(labelWithString: "")
    let buttons = NSStackView()

    init(keyboards: Keyboards, dry: Bool) {
        self.keyboards = keyboards
        self.dry = dry
        super.init()
        title.font = .boldSystemFont(ofSize: 15)
        body.font = .systemFont(ofSize: 15)
        body.preferredMaxLayoutWidth = 472
        seen.textColor = .secondaryLabelColor
        buttons.spacing = 10
        let stack = NSStackView(views: [title, body, seen, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        window.contentView = stack
        window.title = "Проба F1–F12"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let versions = ProcessInfo.processInfo.operatingSystemVersionString
        lines = ["macOS: \(versions)", "Клавиатур: \(keyboards.keyboardCount), с картой медиаклавиш: \(keyboards.withMap.count)",
                 "Режим в Системных настройках до пробы: \(modeBefore)"]
        show(.start)
    }

    func show(_ next: Step) {
        step = next
        (downs, repeats, ups, switchPlanned) = (0, 0, 0, false)
        waitingToStart = next == .holdMedia
        if let mode = next.mode { apply(mode) }
        if next == .done { finish() }
        title.stringValue = next == .start || next == .done ? "Проба F1–F12" : "Шаг \(next.rawValue) из 6"
        body.stringValue = next == .done && !restored
            ? "macOS не приняла возврат режима. Перезагрузи Mac, и он станет прежним.\n\nНажми «Скопировать итог» и пришли его мне."
            : next.text
        setButtons(waitingToStart ? ["Начать"] : next.answers)
        updateSeen()
    }

    func setButtons(_ names: [String]) {
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, name) in names.enumerated() {
            let button = NSButton(title: name, target: self, action: #selector(pressed(_:)))
            button.tag = index
            button.refusesFirstResponder = true
            buttons.addArrangedSubview(button)
        }
    }

    func updateSeen() {
        seen.stringValue = step == .start || step == .done ? " " : "F-клавиша дошла до окна: нажатий \(downs), отпусканий \(ups)"
    }

    func apply(_ mode: Int) {
        if dry { return }
        changed = true
        if !keyboards.set(mode) { lines.append("macOS не приняла режим \(mode)") }
    }

    func restore() {
        guard changed else { return }
        changed = false
        restored = keyboards.set(systemMode())
        lines.append("Режим возвращён: \(restored ? "да" : "НЕТ")")
    }

    func finish() {
        restore()
        lines.append("С какой клавиатуры нажато: известно \(sources.known), другая \(sources.unknown), неизвестно \(sources.none)")
        let now = systemMode()
        lines.append("Режим в Системных настройках после пробы: \(now)\(now == modeBefore ? " (не изменился)" : " (ИЗМЕНИЛСЯ)")")
        print(lines.joined(separator: "\n"))
    }

    /// A key of its own window. Everything but F1 and F2 is passed on and not looked at further.
    func key(_ code: UInt16, down: Bool, isRepeat: Bool) -> Bool {
        guard functionKeyCodes.contains(code), step.mode != nil else { return false }
        if down {
            if isRepeat { repeats += 1 } else { downs += 1 }
            if step == .holdFunction, !switchPlanned { planSwitch(to: 0, after: 1) }
        } else { ups += 1 }
        updateSeen()
        return true
    }

    func planSwitch(to mode: Int, after seconds: TimeInterval) {
        switchPlanned = true
        if dry { return }
        let planned = step
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.step == planned else { return }
            self.apply(mode)
        }
    }

    @objc func pressed(_ sender: NSButton) { answer(sender.tag) }

    func answer(_ index: Int) {
        if step == .done {
            if index == 1 { NSApp.terminate(nil); return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
            return
        }
        if waitingToStart {
            waitingToStart = false
            setButtons(step.answers)
            planSwitch(to: 1, after: 2)
            return
        }
        if step != .start {
            var line = "\(step.rawValue). \(step): \(step.answers[index]); нажатий \(downs), повторов \(repeats), отпусканий \(ups)"
            if step == .holdFunction || step == .holdMedia {
                let stuck = !dry && functionKeyCodes.contains { CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0)) }
                line += "; macOS считает клавишу \(stuck ? "НАЖАТОЙ" : "отпущенной"); режим сменён: \(switchPlanned ? "да" : "НЕТ")"
            }
            lines.append(line)
        }
        show(Step(rawValue: step.rawValue + 1) ?? .done)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let down = event.type == .keyDown
            if let self, functionKeyCodes.contains(event.keyCode), let cg = event.cgEvent {
                switch sender(of: cg) {
                case nil, 0?: self.sources.none += 1
                case let number?: if self.keyboards.numbers.contains(number) { self.sources.known += 1 } else { self.sources.unknown += 1 }
                }
            }
            return self?.key(event.keyCode, down: down, isRepeat: down && event.isARepeat) == true ? nil : event
        }
        // Ctrl+C, a closed Terminal window or a kill: the mode is put back too.
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) { restore() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func draw(to file: String) throws {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let keyboards = Keyboards()
if arguments.first == "--check" {
    print("keyboards: \(keyboards.keyboardCount), with a number: \(keyboards.numbers.count), with a map of media keys: \(keyboards.withMap.count), System Settings mode: \(systemMode())")
    exit(0)
}
let app = NSApplication.shared
if arguments.first == "--pictures", arguments.count == 2 {
    app.setActivationPolicy(.prohibited)
    app.appearance = NSAppearance(named: .aqua) // the picture has no background: dark text shows on white
    let trial = Trial(keyboards: keyboards, dry: true)
    while true {
        try trial.draw(to: "\(arguments[1])/step-\(trial.step.rawValue).png")
        if trial.step == .done { break }
        if trial.waitingToStart { trial.answer(0) }
        for down in [true, false] { _ = trial.key(122, down: down, isRepeat: false) }
        trial.answer(0)
    }
    exit(0)
}
guard !keyboards.withMap.isEmpty else {
    print("Не нашёл клавиатуры Apple с медиаклавишами. Ничего не менял. Пришли мне эту строку: клавиатур \(keyboards.keyboardCount), с картой 0.")
    exit(1)
}
app.setActivationPolicy(.regular)
let trial = Trial(keyboards: keyboards, dry: false)
app.delegate = trial
app.run()
