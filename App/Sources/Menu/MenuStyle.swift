import AppKit
import SwiftUI

/// The look of the menu (#175): sizes, colours and the styles of cards and buttons, in one place. Everything else is a system
/// colour, so that both appearances and Increase Contrast work. No animations.
enum MenuLook {
    /// The one size of the window: a section that is longer scrolls, the window never changes.
    static let size = CGSize(width: 360, height: 480)
    static let stripWidth: CGFloat = 52
    static let padding: CGFloat = 14
    static var cardRadius: CGFloat { min(Look.cardRadius, 16) }
    static var controlRadius: CGFloat { min(Look.controlRadius + 1, 12) }
    /// The style's own surfaces; Graphite keeps the system's colours in the menu.
    private static var own: Bool { Look.style.choice != .graphite }
    static var page: Color { own ? Look.page : .clear }

    /// 11 pt: nothing in the menu is smaller (`.caption` is 10).
    static let small = Font.subheadline

    /// The accent as a fill, with white text, in light and dark.
    static var accentFill: Color { Look.accentFill }
    static var onAccent: Color { Look.onAccent }
    /// The accent as text or a line.
    static var accentText: Color { Look.accentText }
    /// Quiet text that still has a contrast of 4.5 to 1 on the window and the cards (`.secondary` does not in light).
    static var quiet: Color { own ? Look.quiet : Color.primary.opacity(0.7) }
    /// A tint, so that a card stands off whatever the window's material is.
    static var card: Color { own ? Look.card : Color.primary.opacity(0.06) }
    static let hover = Color.primary.opacity(0.08)
    static let pressed = Color.primary.opacity(0.14)
}

/// A rounded card; with Increase Contrast it also has an outline.
private struct MenuCard: ViewModifier {
    var fill: Color

    func body(content: Content) -> some View {
        content
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lookCard(fill: fill, line: Look.style.choice == .graphite ? .clear : Look.edge,
                      radius: MenuLook.cardRadius)
    }
}

extension View {
    func menuCard(fill: Color = MenuLook.card) -> some View { modifier(MenuCard(fill: fill)) }
}

/// A button of the menu that shows where the pointer is and that it was pressed. The focus ring is the system's.
struct MenuButtonStyle: ButtonStyle {
    var fill = Color.clear
    var radius = MenuLook.controlRadius
    /// What hover and pressed lay over the fill.
    var overFill = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, style: self)
    }

    private struct Face: View {
        let configuration: Configuration
        let style: MenuButtonStyle
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.radius)
            let tint: Color = !enabled ? .clear
                : configuration.isPressed ? (style.overFill ? Color.black.opacity(0.22) : MenuLook.pressed)
                : hovering ? (style.overFill ? Color.black.opacity(0.12) : MenuLook.hover) : .clear
            configuration.label
                .background {
                    // The tint over the fill: a second `.background` would be behind it and not seen.
                    ZStack {
                        shape.fill(style.fill)
                        shape.fill(tint)
                    }
                }
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }
    }
}

/// A row with an icon, a title and, if it helps, one line of what it is for.
struct MenuRow<Title: View>: View {
    var symbol: String
    var subtitle: Text?
    var action: () -> Void
    @ViewBuilder var title: Title

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    title
                    if let subtitle {
                        subtitle.font(MenuLook.small).foregroundStyle(MenuLook.quiet)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
        }
        .buttonStyle(MenuButtonStyle())
    }
}

/// The title of a section, with what belongs beside it.
struct MenuHeader<Trailing: View>: View {
    var title: Text
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            title.font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .frame(height: 30)
        .padding(.horizontal, MenuLook.padding)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}

/// The part of a section that scrolls when it is longer than the window, and only then.
struct MenuScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) { content }
                .padding(.horizontal, MenuLook.padding)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
