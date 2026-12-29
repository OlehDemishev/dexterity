import SwiftUI

/// The head of a section with pages (#180): the title, what stands beside it, and a chip for each page.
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
            ChipsLayout(spacing: 6) {
                ForEach(pages, id: \.self) { page in
                    LookChip(title: name(page), selected: selected == page) { choose(page) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Pages", comment: "Main window, sections Trackpad and Keyboard: VoiceOver name of the row of buttons that choose a page of the section."))
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WindowDragArea())
    }
}
