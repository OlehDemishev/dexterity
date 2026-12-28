import SwiftUI
import DexterityCore

/// The sidebar of the main window (#180): the sections in their groups. Arrow keys move among them, Return or Space chooses.
/// A section that is still a window of its own has an arrow, and choosing it opens that window.
struct SidebarView: View {
    static let width: CGFloat = 208

    @ObservedObject var window: MainWindowModel
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @FocusState private var focused: MainSection?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Room for the window's own buttons, and a place to move the window by.
            Color.clear.frame(height: 42).background(WindowDragArea()).accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(MainSection.Group.allCases, id: \.self) { group in
                        groupView(group)
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 10)
        .frame(width: Self.width)
        .background(Look.sidebar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Sections", comment: "Read by VoiceOver for the sidebar of the main window."))
    }

    @ViewBuilder private func groupView(_ group: MainSection.Group) -> some View {
        let sections = window.sections.filter { $0.group == group }
        if let title = group.title, !sections.isEmpty {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Look.quiet)
                .padding(.horizontal, 10)
                .padding(.top, 16)
                .padding(.bottom, 5)
                .accessibilityAddTraits(.isHeader)
        }
        ForEach(sections) { row($0) }
    }

    private func row(_ section: MainSection) -> some View {
        let here = section.destination == .here || window.ready.contains(section)
        let selected = window.section == section
        return Button {
            choose(section)
        } label: {
            LookSidebarRow(symbol: section.symbol, title: section.title, selected: selected,
                           count: section == .rules ? model.rules.count : nil, opensWindow: !here)
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: section)
        .onKeyPress(.return) { choose(section); return .handled }
        .onKeyPress(.space) { choose(section); return .handled }
        .onKeyPress(.upArrow) { move(from: section, by: -1) }
        .onKeyPress(.downArrow) { move(from: section, by: 1) }
        .help(section.help ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(here ? Text(verbatim: "") : Text("Opens another window", comment: "Read by VoiceOver for an entry of the sidebar that is still a window of its own."))
    }

    private func move(from section: MainSection, by offset: Int) -> KeyPress.Result {
        let sections = window.sections
        guard let index = sections.firstIndex(of: section) else { return .ignored }
        focused = sections[min(max(index + offset, 0), sections.count - 1)]
        return .handled
    }

    private func choose(_ section: MainSection) {
        switch window.choose(section) {
        case nil, .here?:
            break
        case .window(let id)?:
            openWindow.front(id)
        case .settings(let tab)?:
            model.settingsTab = tab
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
