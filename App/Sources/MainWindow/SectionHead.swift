import SwiftUI

/// The head of a section (#180): the title, what stands beside it, and a chip for each page if it has pages.
struct SectionHead<Page: Hashable, Trailing: View>: View {
    let title: String
    let pages: [Page]
    let selected: Page
    let name: (Page) -> String
    let choose: (Page) -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Look.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                trailing()
            }
            .frame(minHeight: 28)
            if !pages.isEmpty { chips }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WindowDragArea())
    }

    private var chips: some View {
        ChipsLayout(spacing: 6) {
            ForEach(pages, id: \.self) { page in
                LookChip(title: name(page), selected: selected == page) { choose(page) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Pages", comment: "Main window, sections Trackpad, Keyboard and System: VoiceOver name of the row of buttons that choose a page of the section."))
    }
}

extension SectionHead where Page == OnePage, Trailing == EmptyView {
    /// A section without pages.
    init(title: String) {
        self.init(title: title, pages: [], selected: .only, name: { _ in "" }, choose: { _ in }, trailing: { EmptyView() })
    }
}
