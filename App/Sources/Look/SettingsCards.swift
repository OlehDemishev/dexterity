import SwiftUI

/// One card of a page of settings: its name, what it is for, and the controls.
struct SettingsCard<Content: View>: View {
    let title: Text
    var note: Text?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                title
                    .font(Look.cardTitleFont)
                    .foregroundStyle(Look.text)
                    .accessibilityAddTraits(.isHeader)
                note?.lookNote()
            }
            content
        }
        .font(Look.textFont)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .lookCard()
        .accessibilityElement(children: .contain)
    }
}

/// A page of cards that uses the width of the window: two columns where they fit, else one.
struct CardPage<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    private let twoColumns: CGFloat = 760

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                Group {
                    if geometry.size.width >= twoColumns {
                        HStack(alignment: .top, spacing: Look.spacing) {
                            column { leading }
                            column { trailing }
                        }
                    } else {
                        column {
                            leading
                            trailing
                        }
                    }
                }
                .padding(.horizontal, Look.pageMargin)
                .padding(.vertical, Look.spacing)
                .frame(maxWidth: 1400)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Look.pageGround)
    }

    private func column<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: Look.spacing, content: content)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}
