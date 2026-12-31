import SwiftUI
import DexterityCore

/// The sidebar of the main window (#180): the sections in their groups. Arrow keys move among them, Return or Space chooses.
struct SidebarView: View {
    static let width: CGFloat = 208

    @ObservedObject var window: MainWindowModel
    @EnvironmentObject var model: AppModel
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
        .background { if Look.style.translucentSidebar { LookBackdrop(material: .sidebar) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Sections", comment: "Read by VoiceOver for the sidebar of the main window."))
    }

    @ViewBuilder private func groupView(_ group: MainSection.Group) -> some View {
        let sections = MainSection.allCases.filter { $0.group == group }
        if let title = group.title {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Look.sidebarQuiet)
                .padding(.horizontal, 10)
                .padding(.top, 16)
                .padding(.bottom, 5)
                .accessibilityAddTraits(.isHeader)
        }
        ForEach(sections) { row($0) }
    }

    private func row(_ section: MainSection) -> some View {
        let selected = window.section == section
        return Button {
            window.choose(section)
        } label: {
            LookSidebarRow(symbol: section.symbol, title: section.title, selected: selected, focused: focused == section,
                           count: section == .rules ? model.rules.count : nil, hue: section.hue)
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: section)
        // No outline round the row (a click showed it before the fill): where the keyboard is, the row's own fill says.
        .focusEffectDisabled()
        .onKeyPress(.return) { window.choose(section); return .handled }
        .onKeyPress(.space) { window.choose(section); return .handled }
        .onKeyPress(.upArrow) { move(from: section, by: -1) }
        .onKeyPress(.downArrow) { move(from: section, by: 1) }
        .help(section.help ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func move(from section: MainSection, by offset: Int) -> KeyPress.Result {
        let sections = MainSection.allCases
        guard let index = sections.firstIndex(of: section) else { return .ignored }
        focused = sections[min(max(index + offset, 0), sections.count - 1)]
        return .handled
    }
}
