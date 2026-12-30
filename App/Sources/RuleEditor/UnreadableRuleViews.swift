import AppKit
import SwiftUI
import DexterityCore

// Rules that could not be read (#26, ADR-0030): listed below the other rules, greyed out, read-only.
// They are off and kept in the file; the user fixes them in the file or deletes them here.

/// "Could not be read" above the rows, with what that means.
struct UnreadableSectionHeader: View {
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Not a Label: a list tints its icon with the accent color.
            HStack(spacing: 4) {
                WarningSign(symbol: "exclamationmark.triangle")
                Text("Could not be read")
                    // A list header writes its text in grey.
                    .foregroundStyle(Color.primary)
            }
            (count == 1
                 ? Text("This rule is off. It stays in the rules file as it is.")
                 : Text("These rules are off. They stay in the rules file as they are."))
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
                .textCase(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct UnreadableRuleRow: View {
    let rule: UnreadableRule
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(UnreadableRuleDisplay.title(rule))
                .font(.headline)
                .lineLimit(1)
            Text(rule.reason)
                .font(.callout)
                .lineLimit(2)
        }
        .foregroundStyle(selected ? Look.selectionText : Look.quiet)
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(UnreadableRuleDisplay.title(rule)), could not be read, off")
        .accessibilityValue(rule.reason)
        .help("Off: this rule could not be read")
    }
}

/// The right side for a rule that could not be read: why, its JSON, and what the user can do.
struct UnreadableRuleDetail: View {
    @EnvironmentObject var editor: RuleEditorModel
    @EnvironmentObject var model: AppModel
    let rule: UnreadableRule

    @State private var confirmDelete: UnreadableRuleID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                WarningSign(symbol: "exclamationmark.triangle")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 4) {
                    Text("This rule could not be read")
                        .font(.headline)
                    Text("It is off. Dexterity keeps it in the rules file exactly as it is, so a newer version can still read it. To use it, fix it in the rules file: it moves up to your rules as soon as it can be read. Or delete it.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            LabeledContent("Problem") {
                Text(rule.reason)
                    .textSelection(.enabled)
            }

            json
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(Look.line).frame(height: 1)
            HStack {
                Button("Show in Finder") { model.revealRulesFile() }
                    .buttonStyle(LookButtonStyle())
                    .help("Show the rules file in Finder")
                Button("Open Rules File") { model.openRulesFile() }
                    .buttonStyle(LookButtonStyle())
                    .help("Open the rules file in your default app for JSON")
                Spacer()
                Button("Delete…", role: .destructive) { confirmDelete = rule.id }
                    .buttonStyle(LookButtonStyle())
                    .help("Remove this rule from the rules file")
            }
        }
        .padding(EdgeInsets(top: 18, leading: 22, bottom: 14, trailing: 22))
        // The split view asks for the smallest size at almost no width. The text above never truncates, so
        // without a minimum it would wrap letter by letter and make the content taller than the window.
        .frame(minWidth: 320)
        .navigationTitle(UnreadableRuleDisplay.title(rule))
        .navigationSubtitle(Text("Unreadable rule", comment: "Subtitle of the window while one rule that could not be read is selected."))
        .confirmDeleteUnreadableRule(id: $confirmDelete)
    }

    @ViewBuilder private var json: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("JSON in the rules file").font(Look.noteFont.weight(.semibold))
            if let shown = editor.json(rule) {
                ReadOnlyTextView(text: shown.text)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                    .accessibilityLabel("JSON of the rule")
                if shown.isCut {
                    Text("Only the first \(Loc.integer(shown.text.count)) of \(Loc.integer(shown.totalCharacters)) characters are shown. The whole rule is kept in the file.")
                        .font(Look.noteFont)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("It holds a number too large to keep, so it will be left out the next time the rules file is saved. The backup taken before that save still has it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Selectable, not editable, monospaced, scrolls both ways. An NSTextView, so a long text does not
/// stutter the way a SwiftUI `Text` of the same size would. Always left to right, so right-to-left text in
/// a rules file cannot turn the whole text around (ADR-0034). Also shows what a waiting rule would run.
struct ReadOnlyTextView: NSViewRepresentable {
    let text: String
    /// Wrap long lines instead of scrolling sideways (the approval list: nothing may hide to the right).
    var wraps = false
    /// With `wraps`: called on main with the height the whole text needs at the box's current width, as
    /// the layout manager lays it out, each time it changes (text or width).
    var onContentHeight: ((CGFloat) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.usesFindBar = true
        view.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular)
        view.textColor = .textColor
        view.baseWritingDirection = .leftToRight
        view.backgroundColor = .textBackgroundColor
        view.textContainerInset = NSSize(width: 6, height: 6)
        if wraps {
            // Wrapped at the box's width, also inside a long word. Legacy scrollers: the vertical scroller
            // shows at rest, also on a Mac with a trackpad, so more below is never a surprise.
            scroll.hasHorizontalScroller = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = false
            scroll.scrollerStyle = .legacy
            view.isHorizontallyResizable = false
            view.textContainer?.widthTracksTextView = true
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byCharWrapping
            // The paragraph style replaces the view's direction: left to right here too.
            style.baseWritingDirection = .leftToRight
            view.defaultParagraphStyle = style
            context.coordinator.watch(scroll, view: view)
        } else {
            // No wrapping: lines scroll sideways like in a code editor.
            view.isHorizontallyResizable = true
            view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            view.textContainer?.widthTracksTextView = false
            view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                       height: CGFloat.greatestFiniteMagnitude)
        }
        view.string = text
        context.coordinator.onContentHeight = onContentHeight
        context.coordinator.measure()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.onContentHeight = onContentHeight
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        context.coordinator.measure()
    }

    /// Measures the laid-out text when the text view's frame changes (new width, new text), and keeps the
    /// legacy scroller if the system preference changes.
    final class Coordinator: NSObject {
        var onContentHeight: ((CGFloat) -> Void)?
        private weak var scroll: NSScrollView?
        private weak var view: NSTextView?
        private var lastHeight: CGFloat = -1
        private var observers: [NSObjectProtocol] = []

        func watch(_ scroll: NSScrollView, view: NSTextView) {
            self.scroll = scroll
            self.view = view
            view.postsFrameChangedNotifications = true
            scroll.contentView.postsFrameChangedNotifications = true
            let center = NotificationCenter.default
            for object in [view, scroll.contentView] as [NSView] {
                observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: object,
                                                    queue: .main) { [weak self] _ in self?.measure() })
            }
            observers.append(center.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                                                object: nil, queue: .main) { [weak self] _ in
                self?.scroll?.scrollerStyle = .legacy
            })
        }

        func measure() {
            guard let view, let manager = view.layoutManager, let container = view.textContainer else { return }
            manager.ensureLayout(for: container)
            let height = ceil(manager.usedRect(for: container).height + view.textContainerInset.height * 2)
            guard abs(height - lastHeight) >= 1 else { return }
            lastHeight = height
            let report = onContentHeight
            // Not during SwiftUI's own update of the view.
            DispatchQueue.main.async { report?(height) }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

extension View {
    /// "Delete this rule?" for a rule that could not be read.
    func confirmDeleteUnreadableRule(id: Binding<UnreadableRuleID?>) -> some View {
        modifier(ConfirmDeleteUnreadableRule(id: id))
    }
}

private struct ConfirmDeleteUnreadableRule: ViewModifier {
    @EnvironmentObject var editor: RuleEditorModel
    @Binding var id: UnreadableRuleID?

    func body(content: Content) -> some View {
        // Whole sentences: "this rule" would start the German title in lower case (#41).
        let title: Text = id.flatMap { editor.unreadableRule($0) }.map(UnreadableRuleDisplay.title)
            .map { Text("Delete \($0)?", comment: "Title of the confirmation. The value is “Rule 3 “Name”” or “Rule 3”.") }
            ?? Text("Delete this rule?", comment: "Title of the confirmation when the rule is gone meanwhile.")
        content.confirmationDialog(
            title,
            isPresented: Binding(get: { id != nil }, set: { if !$0 { id = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let id { editor.deleteUnreadable(id) }
                id = nil
            }
        } message: {
            Text("It is removed from the rules file. A backup of the file is kept in the config folder.")
        }
    }
}
