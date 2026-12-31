import ApplicationServices
import AppKit
import DexterityCore

/// Who looks at the keyboard's events without any say in them (#113): the key tap tells it of each of the user's, and of being
/// blind. Called on the input thread; must return at once.
protocol KeyObserving: AnyObject {
    func saw(_ event: KeyEvent)
    /// macOS disabled the tap: events were missed.
    func tapFailed()
}

/// The menus of one app, read off main and off the input thread (ADR-0057 point 7). Both calls from main.
protocol MenuReading: AnyObject {
    /// `done` is called once, on the reader's queue, for the newest reading only; never for one that was cancelled.
    func read(pid: pid_t, appleMenu: Bool, done: @escaping (MenuShortcutList) -> Void)
    func cancel()
}

/// Reads nothing. The default: a test never asks a real app for its menus.
final class NoMenuReader: MenuReading {
    func read(pid: pid_t, appleMenu: Bool, done: @escaping (MenuShortcutList) -> Void) { done(MenuShortcutList()) }
    func cancel() {}
}

/// The app whose menus are asked for.
struct MenuApp: Equatable {
    var pid: pid_t
    var bundleID: String?
    var name: String
}

/// One one-shot timer. `set` replaces what was set; nil: none. `fire` comes on any thread, never from inside `set`.
protocol MenuShortcutsTimer: AnyObject {
    func set(_ delay: TimeInterval?, _ fire: @escaping () -> Void)
}

final class QueueMenuTimer: MenuShortcutsTimer {
    private let queue = DispatchQueue(label: "app.dexterity.menu-hold", qos: .userInteractive)
    private let lock = NSLock()
    private var source: DispatchSourceTimer?

    func set(_ delay: TimeInterval?, _ fire: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        source?.cancel()
        source = nil
        guard let delay else { return }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + max(0, delay), leeway: .milliseconds(10))
        timer.setEventHandler(handler: fire)
        source = timer
        timer.resume()
    }
}

/// What the module "Menu shortcuts" reaches the Mac through. The default reads nothing, so nothing opens by holding.
struct MenuShortcutsSystem {
    var reader: MenuReading = NoMenuReader()
    var timer: MenuShortcutsTimer = QueueMenuTimer()
    var pointer: PointerActivityReading = NoPointerActivity()
    /// The clock of the key events' times.
    var now: () -> TimeInterval = { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    var secureInputIsOn: () -> Bool = { false }
    /// Main thread.
    var frontApp: () -> MenuApp? = { nil }

    /// The real one (`EngineDependencies.live` only).
    static var live: MenuShortcutsSystem {
        MenuShortcutsSystem(reader: AXMenuReader(), pointer: SystemPointerActivity(), secureInputIsOn: { SecureInput.isOn },
                            frontApp: {
                                guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
                                return MenuApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: app.localizedName ?? "")
                            })
    }
}

/// What the engine gives the module. Main thread.
struct MenuShortcutsHost {
    /// Hands the keyboard's events to `observer`; nil: to nobody.
    var observe: (KeyObserving?) -> Void = { _ in }
    /// Whether the menus of the app with this bundle id may be shown now: not paused, asleep, recording, Secure Input, not
    /// Dexterity's own; `byHold` also not one of the apps Dexterity leaves alone.
    var mayShow: (_ bundleID: String?, _ byHold: Bool) -> Bool = { _, _ in false }
    var panel: (MenuPanelState) -> Void = { _ in }
    /// The action found nothing to show.
    var nothingToShow: () -> Void = {}
}

/// The hold, the reading and what is on screen (#113, ADR-0057). One lock guards the machine and what was read; events come on
/// the input thread, the timer on its queue, the ends and the panel on main. Nothing of the menus is kept after closing, and
/// nothing is logged.
final class MenuShortcutsController: KeyObserving {
    private let system: MenuShortcutsSystem
    private let lock = NSLock()
    private var machine = MenuHoldMachine()
    private var running = false
    private var read: (generation: Int, byHold: Bool, content: MenuPanelContent)?
    /// Main thread.
    private var shown: Int?
    /// The generation the reader was last asked for, until it is over. Main thread.
    private var asked: Int?
    var host = MenuShortcutsHost()

    init(system: MenuShortcutsSystem) {
        self.system = system
    }

    // MARK: - Main thread

    func start(_ settings: MenuShortcutsSettings) {
        lock.lock()
        running = true
        // Counted on from the run before: an answer that is still on its way to main belongs to none of this one's.
        machine = MenuHoldMachine(settings: settings, generation: machine.generation + 1)
        lock.unlock()
    }

    func stop() {
        // In one piece: a key seen meanwhile must not begin a hold that nobody ends.
        lock.lock()
        _ = machine.end()
        running = false
        read = nil
        system.timer.set(nil) {}
        lock.unlock()
        cancelOldReading()
        refresh()
    }

    func change(_ settings: MenuShortcutsSettings) {
        var effects: [MenuHoldEffect] = []
        step { if $0.settings != settings { effects = $0.change(settings) }; return effects }
    }

    /// The action "Show menu shortcuts": opens a list that stays, or closes the open one.
    func action() {
        let now = system.now()
        step { $0.action(now: now) }
    }

    /// Every end from outside comes here: it closes the list, stops the reading and lets go of what was read. Safe at any time
    /// and any number of times.
    func end() {
        step { $0.end() }
    }

    // MARK: - Any thread

    func saw(_ event: KeyEvent) {
        step { $0.see(event) }
    }

    func tapFailed() {
        end()
    }

    /// Whether the list is, or is about to be, on screen.
    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return machine.isOpen
    }

    /// Whether what was read is still held (tests: nothing is, after closing).
    var holdsList: Bool {
        lock.lock()
        defer { lock.unlock() }
        return read != nil
    }

    private func fired() {
        lock.lock()
        let due = running && machine.deadline.map { system.now() + 1e-9 >= $0 } ?? false
        let codes = machine.codesToAsk
        lock.unlock()
        // A timer that was replaced as it fired: the new one comes.
        guard due else { return }
        // Asked outside the lock, which the input thread takes too: the event state may take a moment.
        let down = codes.filter(system.pointer.isKeyDown)
        let surroundings = MenuHoldSurroundings(secondsSinceActivity: system.pointer.secondsSinceActivity(),
                                                secureInput: system.secureInputIsOn(),
                                                isKeyDown: { down.contains($0) || !codes.contains($0) })
        let now = system.now()
        step { $0.tick(now: now, surroundings) }
    }

    /// Every change of the machine goes through here: the timer follows it, and what it asks for is done.
    private func step(_ change: (inout MenuHoldMachine) -> [MenuHoldEffect]) {
        lock.lock()
        guard running else {
            lock.unlock()
            return
        }
        let before = machine.deadline
        let effects = change(&machine)
        if effects.contains(.close) { read = nil }
        let deadline = machine.deadline
        if deadline != before {
            system.timer.set(deadline.map { max(0, $0 - system.now()) }) { [weak self] in self?.fired() }
        }
        lock.unlock()
        for effect in effects {
            switch effect {
            case .read(let generation, let byHold):
                onMain { [weak self] in self?.beginReading(generation, byHold: byHold) }
            case .open:
                onMain { [weak self] in self?.refresh() }
            case .close:
                onMain { [weak self] in
                    self?.cancelOldReading()
                    self?.refresh()
                }
            }
        }
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    // MARK: - Main thread

    private func isCurrent(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running && machine.generation == generation
    }

    /// A close can come here after the next opening has begun: that one's reading goes on.
    private func cancelOldReading() {
        guard let asked, !isCurrent(asked) else { return }
        self.asked = nil
        system.reader.cancel()
    }

    private func beginReading(_ generation: Int, byHold: Bool) {
        lock.lock()
        let current = running && machine.generation == generation
        let settings = machine.settings
        lock.unlock()
        guard current else { return }
        guard let app = system.frontApp(), app.pid != ProcessInfo.processInfo.processIdentifier,
              !(byHold && app.bundleID.map(settings.isException) == true),
              host.mayShow(app.bundleID, byHold) else {
            end()
            if !byHold { host.nothingToShow() }
            return
        }
        asked = generation
        system.reader.read(pid: app.pid, appleMenu: settings.showAppleMenu) { [weak self] list in
            DispatchQueue.main.async { self?.arrived(list, generation: generation, byHold: byHold, appName: app.name) }
        }
    }

    /// An answer for a reading that is over is dropped.
    private func arrived(_ list: MenuShortcutList, generation: Int, byHold: Bool, appName: String) {
        guard isCurrent(generation) else { return }
        guard !list.isEmpty else {
            end()
            if !byHold { host.nothingToShow() }
            return
        }
        lock.lock()
        if machine.generation == generation {
            read = (generation, byHold, MenuPanelContent(appName: appName, list: list))
        }
        lock.unlock()
        refresh()
    }

    /// Puts on screen what the machine and the reading say, and nothing else.
    private func refresh() {
        lock.lock()
        let wanted = machine.isOpen && read?.generation == machine.generation ? read : nil
        lock.unlock()
        guard wanted?.generation != shown else { return }
        shown = wanted?.generation
        host.panel(wanted.map { .open($0.content) } ?? .closed)
    }
}

/// The real reader. Its own queue: never main, never the input thread. At most one reading is under way; a cancelled one stops
/// before its next question, and each question waits at most `timeout`.
final class AXMenuReader: MenuReading {
    /// Seconds an AX call may wait for the app.
    static let timeout: Float = 0.25
    /// Seconds the whole reading may take.
    static let budget: TimeInterval = 1

    private let queue = DispatchQueue(label: "app.dexterity.menus", qos: .userInitiated)
    private let number = Atomic(0)

    func read(pid: pid_t, appleMenu: Bool, done: @escaping (MenuShortcutList) -> Void) {
        let mine = number.value + 1
        number.set(mine)
        // Accessibility calls to the own process run on the calling thread, and AppKit is not for this one.
        guard pid != ProcessInfo.processInfo.processIdentifier else { return done(MenuShortcutList()) }
        queue.async { [number] in
            guard number.value == mine else { return }
            let end = DispatchTime.now().uptimeNanoseconds + UInt64(Self.budget * 1e9)
            let list = MenuWalker.read(AXMenuSource(pid: pid), appleMenu: appleMenu,
                                       isCancelled: { number.value != mine },
                                       shouldStop: { DispatchTime.now().uptimeNanoseconds >= end })
            if number.value == mine { done(list) }
        }
    }

    func cancel() {
        number.set(number.value + 1)
    }
}

/// Accessibility, read only: attributes are copied, nothing is pressed or set.
struct AXMenuSource: MenuSource {
    let pid: pid_t

    private static let attributes = [
        kAXMenuItemCmdCharAttribute, kAXMenuItemCmdVirtualKeyAttribute, kAXMenuItemCmdGlyphAttribute,
        kAXMenuItemCmdModifiersAttribute, kAXEnabledAttribute, kAXChildrenAttribute
    ] as CFArray

    /// The value; nil when there is none. A silent app ends the reading.
    private func value(_ element: AXUIElement, _ attribute: String) throws -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, AXMenuReader.timeout)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        if AXHelpers.isFatal(error) { throw MenuSourceDead() }
        return error == .success ? value : nil
    }

    private func children(_ element: AXUIElement) throws -> [AXUIElement] {
        (try value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    func barItems() throws -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        guard let bar = try value(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        return try children(bar as! AXUIElement)
    }

    func menu(ofBarItem node: AXUIElement) throws -> AXUIElement? { try children(node).first }

    func items(of menu: AXUIElement) throws -> [AXUIElement] { try children(menu) }

    func facts(of item: AXUIElement) throws -> MenuItemFacts<AXUIElement>? {
        AXUIElementSetMessagingTimeout(item, AXMenuReader.timeout)
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(item, Self.attributes, AXCopyMultipleAttributeOptions(), &values)
        if AXHelpers.isFatal(error) { throw MenuSourceDead() }
        guard error == .success, let answers = values as? [AnyObject], answers.count == 6 else { return nil }
        // An attribute the item does not have comes as an error value: every cast of it fails.
        let keys = MenuKeyFacts(character: answers[0] as? String, virtualKey: (answers[1] as? NSNumber)?.intValue,
                                glyph: (answers[2] as? NSNumber)?.intValue, modifiers: (answers[3] as? NSNumber)?.intValue ?? 0)
        return MenuItemFacts(keys: keys, enabled: (answers[4] as? NSNumber)?.boolValue ?? true,
                             submenu: (answers[5] as? [AXUIElement])?.first)
    }

    func title(of node: AXUIElement) throws -> String? { try value(node, kAXTitleAttribute) as? String }
}
