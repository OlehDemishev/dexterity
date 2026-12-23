import AppKit
import DexterityCore
import SwiftUI

/// What the "Show snippets" panel holds while it is open (#109, ADR-0054 point 9): the listed snippets, what is typed in the
/// search field and the selected row. All of it is dropped when the panel closes: nothing is stored, logged or shown elsewhere.
@MainActor
final class SnippetMenuModel: ObservableObject {
    let session: Int
    private let entries: [SnippetMenuEntry]
    @Published var query = "" {
        didSet { if query != oldValue { search() } }
    }
    @Published private(set) var results: [SnippetMenuEntry]
    @Published private(set) var selection = 0

    private var choose: ((Int, String) -> Void)?
    private var dismiss: ((Int) -> Void)?
    /// Return went down: the choice is made as it comes up, so neither it nor its repeats reach the app the text goes to.
    private var returnDown = false

    init(session: Int, entries: [SnippetMenuEntry], choose: @escaping (Int, String) -> Void, dismiss: @escaping (Int) -> Void) {
        self.session = session
        self.entries = entries
        results = entries
        self.choose = choose
        self.dismiss = dismiss
    }

    var isEmpty: Bool { entries.isEmpty }

    private func search() {
        results = SnippetMenu.filter(entries, query: query)
        selection = 0
    }

    func move(by step: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(selection + step, 0), results.count - 1)
    }

    /// A command of the search field's editor: arrows, Return, Escape. An input method that composes takes these keys
    /// itself, so they arrive here only when they mean the panel. True: taken.
    func command(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): move(by: -1)
        case #selector(NSResponder.moveDown(_:)): move(by: 1)
        case #selector(NSResponder.insertNewline(_:)): returnDown = true
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    /// Return or Enter came up.
    func returnReleased() {
        guard returnDown else { return }
        returnDown = false
        pick(at: selection)
    }

    func pick(at index: Int) {
        guard results.indices.contains(index), let choose else { return }
        // Once: what follows closes the panel.
        self.choose = nil
        dismiss = nil
        choose(session, results[index].id)
    }

    /// Escape, or a click or a switch elsewhere.
    func cancel() {
        guard let dismiss else { return }
        self.dismiss = nil
        choose = nil
        dismiss(session)
    }
}

/// The panel itself: it takes the keyboard while it is open without bringing Dexterity to the front, so the app under it
/// stays the app in front. It closes on Escape, a click elsewhere and every end the engine says.
@MainActor
enum SnippetMenuPanel {
    private static var panel: MenuPanel?
    private static var model: SnippetMenuModel?
    private static var clickMonitor: Any?

    static func show(_ state: SnippetMenuState, choose: @escaping (Int, String) -> Void, dismiss: @escaping (Int) -> Void) {
        switch state {
        case .closed:
            close()
        case .open(let session, let entries):
            close()
            let model = SnippetMenuModel(session: session, entries: entries, choose: choose, dismiss: dismiss)
            guard let screen = currentScreen() else { return model.cancel() }
            let panel = MenuPanel()
            self.panel = panel
            self.model = model
            panel.onReturnUp = { model.returnReleased() }
            panel.onResign = { model.cancel() }
            arrange(fit(model), on: panel, area: screen.visibleFrame)
            panel.makeKeyAndOrderFront(nil)
            // Belt for "a click elsewhere": the monitor hears only clicks that go to other apps.
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
                DispatchQueue.main.async { model.cancel() }
            }
            // A panel that did not get the keyboard would keep Dexterity's shortcuts off with no way to see why.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if self.model === model, self.panel?.isKeyWindow != true { model.cancel() }
            }
        }
    }

    static func fit(_ model: SnippetMenuModel) -> PanelSizing.Fit<SnippetMenuView> {
        PanelSizing.fit(SnippetMenuView(model: model))
    }

    static func arrange(_ fitted: PanelSizing.Fit<SnippetMenuView>, on panel: NSPanel, area: CGRect) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel, wrap: { makeBackground(around: $0, size: fitted.size) },
                          origin: { NSPoint(x: area.midX - $0.width / 2, y: area.maxY - area.height * 0.18 - $0.height) })
    }

    /// Hides the panel and lets go of everything it showed and of what was typed in it.
    private static func close() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        model = nil
        panel?.onResign = nil
        panel?.onReturnUp = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private static func currentScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func makeBackground(around content: NSView, size: NSSize) -> NSView {
        let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        let radius: CGFloat = 14
        blur.maskImage = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        blur.addSubview(content)
        return blur
    }
}

/// Can become key without activating Dexterity. Never restored by the system.
private final class MenuPanel: NSPanel {
    var onReturnUp: (() -> Void)?
    var onResign: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isRestorable = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        // Return (36) and Enter of the number pad (76).
        if event.type == .keyUp, event.keyCode == 36 || event.keyCode == 76 { onReturnUp?() }
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

/// The search field, the list and one line of help.
struct SnippetMenuView: View {
    @ObservedObject var model: SnippetMenuModel

    static let width: CGFloat = 480
    static let listHeight: CGFloat = 308

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SnippetSearchField(text: $model.query, prompt: prompt) { model.command($0) }
                .frame(height: 24)
            Divider()
            list
                .frame(height: Self.listHeight)
            Text("↑ ↓ to choose, Return to insert, Esc to close", bundle: PanelSizing.resources, comment: "Snippets panel: the line of help under the list. Use the macOS names of the Return and Escape keys.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: Self.width)
    }

    private var prompt: String {
        String(localized: "Search snippets", bundle: PanelSizing.resources, comment: "Placeholder of the search field of the snippets panel and of the Snippets window.")
    }

    @ViewBuilder private var list: some View {
        if model.results.isEmpty {
            VStack {
                Spacer()
                Group {
                    if model.isEmpty {
                        Text("No snippet can be inserted here.", bundle: PanelSizing.resources, comment: "Snippets panel: there is no snippet that is on, approved and meant for the app in front.")
                    } else {
                        Text("No snippet matches.", bundle: PanelSizing.resources, comment: "Snippets panel: nothing matches what was typed in the search field.")
                    }
                }
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { index, entry in
                            SnippetMenuRow(entry: entry, isSelected: index == model.selection)
                                .id(entry.id)
                                .onTapGesture { model.pick(at: index) }
                        }
                    }
                }
                .onChange(of: model.selection) { _, index in
                    if model.results.indices.contains(index) { proxy.scrollTo(model.results[index].id) }
                }
            }
        }
    }
}

private struct SnippetMenuRow: View {
    let entry: SnippetMenuEntry
    let isSelected: Bool

    var body: some View {
        let text = SnippetMenu.preview(entry.text)
        let name = SnippetMenu.preview(entry.name)
        let abbreviation = SnippetMenu.preview(entry.abbreviation)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(verbatim: name.isEmpty ? text : name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: abbreviation)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .opacity(0.75)
            }
            if !name.isEmpty {
                Text(verbatim: text)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .opacity(0.75)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor.opacity(0.85) : Color.clear))
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A plain text field that takes the keyboard when it is put in the panel. No completion, no spelling: what is typed here
/// stays here.
private struct SnippetSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let command: (Selector) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusingTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 17)
        field.isAutomaticTextCompletionEnabled = false
        field.placeholderString = prompt
        field.delegate = context.coordinator
        field.setAccessibilityLabel(prompt)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SnippetSearchField

        init(_ parent: SnippetSearchField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            parent.command(selector)
        }
    }

    private final class FocusingTextField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeFirstResponder(self)
                if let editor = self.currentEditor() as? NSTextView {
                    editor.isContinuousSpellCheckingEnabled = false
                    editor.isAutomaticSpellingCorrectionEnabled = false
                    editor.isAutomaticTextReplacementEnabled = false
                }
            }
        }
    }
}
