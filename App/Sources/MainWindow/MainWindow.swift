import SwiftUI
import DexterityCore

/// The main window (#180, ADR-0064): the sidebar and the chosen section. It was the Rules window (#6, ADR-0017) and keeps its
/// scene id, so whatever opened that opens this. A SwiftUI `Window` scene, not a hand-made NSWindow (#17).
struct MainWindow: View {
    static let id = "rules"
    /// Small enough for a MacBook Air, large enough for German.
    static let minimumSize = CGSize(width: 940, height: 540)

    @ObservedObject var window: MainWindowModel
    @EnvironmentObject var editor: RuleEditorModel
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(window: window)
            Rectangle().fill(Look.line).frame(width: 1)
            switch window.section {
            case .overview: OverviewSection(overview: window.app.overview)
            case .trackpad: TrackpadSectionView(section: window.app.trackpadSection)
            case .keyboard: KeyboardSectionView(section: window.app.keyboardSection, keys: window.app.keyboard, app: window.app)
            default: RulesSection(window: window)
            }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .background(Look.page)
        .ignoresSafeArea(.container, edges: .top)
        // Opening (rescan apps, read system gestures) and closing (stop a recording) are read from the
        // NSWindow, not from onAppear and onDisappear (#31).
        .background(WindowFinder { window.attachWindow($0) })
        .onChange(of: editor.selection) { editor.cancelRecording(silently: true) }
        // Inactive app or minimized window: a forgotten recording must not take another app's key.
        .onChange(of: controlActiveState) {
            window.windowActivityChanged(active: controlActiveState != .inactive)
        }
    }
}

/// The section Rules: the list at the left, what is chosen at the right.
struct RulesSection: View {
    /// What the right side needs at least.
    static let detailWidth: CGFloat = 450

    @ObservedObject var window: MainWindowModel
    @EnvironmentObject var editor: RuleEditorModel
    @EnvironmentObject var model: AppModel
    /// The width of the list when a drag began.
    @State private var dragFrom: CGFloat?
    /// The pointer is over the line and has its cursor.
    @State private var overDivider = false

    var body: some View {
        GeometryReader { geometry in
            let width = listWidth(in: geometry.size.width)
            HStack(spacing: 0) {
                RuleListColumn()
                    .frame(width: width)
                divider(width, most: most(in: geometry.size.width))
                VStack(spacing: 0) {
                    if let reason = model.status.approvalStoreProblem {
                        ApprovalStoreBanner(reason: reason)
                    }
                    if let failure = editor.failure {
                        FailureBanner(text: failure) { editor.failure = nil }
                    }
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minWidth: 0, maxWidth: .infinity)
            }
        }
    }

    private func listWidth(in total: CGFloat) -> CGFloat {
        min(max(window.listWidth, MainWindowModel.listWidths.lowerBound), most(in: total))
    }

    /// The widest the list may be in a window of this width.
    private func most(in total: CGFloat) -> CGFloat {
        let limits = MainWindowModel.listWidths
        return max(limits.lowerBound, min(limits.upperBound, total - Self.detailWidth))
    }

    /// Every push has its pop, also while a drag leaves the line or the line goes away.
    private func showCursor(_ show: Bool) {
        guard show != overDivider else { return }
        overDivider = show
        if show { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
    }

    private func divider(_ width: CGFloat, most: CGFloat) -> some View {
        Rectangle()
            .fill(Look.line)
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in showCursor(inside || dragFrom != nil) }
                    .onDisappear { showCursor(false) }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let from = dragFrom ?? width
                            dragFrom = from
                            resize(to: from + drag.translation.width, most: most)
                        }
                        .onEnded { _ in
                            dragFrom = nil
                            showCursor(false)
                        })
                    .accessibilityElement()
                    .accessibilityLabel(Text("Width of the rule list", comment: "Read by VoiceOver for the line that is dragged to make the list of rules wider."))
                    .accessibilityValue(Text(verbatim: Loc.integer(Int(width))))
                    .accessibilityAdjustableAction { direction in
                        resize(to: width + (direction == .increment ? 20 : -20), most: most)
                    }
            }
            .zIndex(1)
    }

    private func resize(to width: CGFloat, most: CGFloat) {
        window.listWidth = min(max(width, MainWindowModel.listWidths.lowerBound), most)
    }

    @ViewBuilder private var detail: some View {
        if editor.waitingListSelected {
            WaitingRulesDetail()
        } else if let id = editor.unreadableSelection, let rule = editor.unreadableRule(id) {
            UnreadableRuleDetail(rule: rule)
                .id(id)
        } else if let id = editor.selection, let waiting = editor.waitingEntry(id) {
            // Read-only until approved (ADR-0034).
            WaitingRuleDetail(waiting: waiting)
                .id(waiting.id)
        } else if let id = editor.selection, editor.draft(id) != nil {
            RuleDetailView(ruleID: id)
                .id(id)
        } else {
            ContentUnavailableView {
                Label("No Rule Selected", systemImage: "list.bullet.rectangle")
            } description: {
                Text("Select a rule, or add one with the + button.")
            } actions: {
                Button("Add Rule") { editor.newRule() }
                    .buttonStyle(LookButtonStyle(kind: .prominent))
            }
            .background(alignment: .top) {
                Color.clear.frame(height: 36).background(WindowDragArea())
            }
        }
    }
}

/// A failed command, at the top of the window until dismissed or the next command succeeds.
private struct FailureBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            Text(text)
                .textSelection(.enabled)
            Spacer()
            Button("Dismiss", action: dismiss)
                .buttonStyle(LookButtonStyle())
        }
        .padding(10)
        .lookCard(fill: Color.red.opacity(0.1), line: Color.red.opacity(0.4), radius: 9)
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }
}
