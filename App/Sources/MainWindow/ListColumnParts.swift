import AppKit
import SwiftUI
import DexterityCore

/// What the sections with a list and a detail share (#180): the split with a divider that is dragged, the search field above the
/// list, and the way the arrow keys step through a list.

/// The list at the left, the detail at the right. The width of the list is one for every section (`MainWindowModel.listWidth`).
struct ListDetailSplit<List: View, Detail: View>: View {
    /// What the right side needs at least.
    static var detailWidth: CGFloat { 450 }

    @ObservedObject var window: MainWindowModel
    /// What VoiceOver calls the divider.
    let dividerLabel: Text
    @ViewBuilder var list: List
    @ViewBuilder var detail: Detail
    /// The width of the list when a drag began.
    @State private var dragFrom: CGFloat?
    /// The pointer is over the line and has its cursor.
    @State private var overDivider = false

    var body: some View {
        GeometryReader { geometry in
            let width = listWidth(in: geometry.size.width)
            HStack(spacing: 0) {
                list.frame(width: width)
                divider(width, most: most(in: geometry.size.width))
                detail.frame(minWidth: 0, maxWidth: .infinity)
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
                    .accessibilityLabel(dividerLabel)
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
}

/// The search field above a list, with its clear button. ⌘F goes to it, the down arrow from it to the list: Tab does not lead there
/// (it goes to the sidebar), and which view has the keyboard in a new window depends on the macOS version.
struct LookSearchField: View {
    @Binding var text: String
    let prompt: Text
    /// What VoiceOver calls the field.
    let label: Text
    /// Brings the keyboard to the list. False: it shows nothing, so the arrow stays the text's.
    let toList: () -> Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("Search", text: $text, prompt: prompt)
                .textFieldStyle(.plain)
                .labelsHidden()
                .focused($focused)
                .onKeyPress(keys: [.downArrow]) { press in
                    // ⌘↓ and ⇧↓ move in the text, and an input method chooses with the arrows.
                    guard press.modifiers.isDisjoint(with: [.command, .shift, .option, .control]),
                          (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
                    return toList() ? .handled : .ignored
                }
                .accessibilityLabel(label)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Look.quiet)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear Search", comment: "Read by VoiceOver for the button that empties the search field."))
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 11)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(Look.field))
        .lookOutline(radius: 8, line: Look.strongLine)
        .padding(.horizontal, 18)
        // ⌘F goes to the field.
        .background {
            Button {
                focused = true
            } label: {
                EmptyView()
            }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .focusable(false)
                .accessibilityHidden(true)
        }
    }
}

extension Array where Element: Equatable {
    /// The item an arrow key goes to; with none of them chosen, the first or the last.
    func step(from selected: Element?, down: Bool) -> Element? {
        guard let index = selected.flatMap(firstIndex) else { return down ? first : last }
        return self[Swift.min(Swift.max(index + (down ? 1 : -1), 0), count - 1)]
    }
}
