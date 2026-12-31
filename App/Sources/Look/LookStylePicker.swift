import SwiftUI
import DexterityCore

extension LookStyleChoice {
    var title: String {
        switch self {
        case .graphite: return String(localized: "Graphite", comment: "Style picker in General → Appearance: the app's first look, neutral dark grey with a teal accent.")
        case .glass: return String(localized: "Glass", comment: "Style picker in General → Appearance: translucent surfaces, like frosted glass.")
        case .system: return String(localized: "System", comment: "Style picker in General → Appearance: looks like macOS's System Settings.")
        case .air: return String(localized: "Air", comment: "Style picker in General → Appearance: large soft tiles with much room, light as air.")
        case .instrument: return String(localized: "Instrument", comment: "Style picker in General → Appearance: thin lines and monospaced numbers, like a measuring instrument.")
        case .sections: return String(localized: "Colors", comment: "Style picker in General → Appearance: every section has its own color.")
        }
    }
}

/// Six small drawn windows, the chosen one marked (ADR-0070). Left and right arrows choose the neighbour.
struct LookStylePicker: View {
    @FocusState private var focused: LookStyleChoice?

    var body: some View {
        let chosen = LookStore.shared.choice
        VStack(alignment: .leading, spacing: 8) {
            Text("Style", comment: "General → Appearance: heading of the row of looks to choose from.")
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 12) {
                ForEach(LookStyleChoice.allCases, id: \.self) { item($0, selected: $0 == chosen) }
            }
        }
    }

    private func item(_ choice: LookStyleChoice, selected: Bool) -> some View {
        Button {
            LookStore.shared.choose(choice)
        } label: {
            VStack(spacing: 6) {
                LookStylePreview(choice: choice)
                    .frame(height: 62)
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? Look.accentFill : .clear, lineWidth: 2))
                HStack(spacing: 4) {
                    if selected {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).accessibilityHidden(true)
                    }
                    Text(verbatim: choice.title).lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(Look.noteFont.weight(selected ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: choice)
        .onKeyPress(.return) { LookStore.shared.choose(choice); return .handled }
        .onKeyPress(.space) { LookStore.shared.choose(choice); return .handled }
        .onKeyPress(.leftArrow) { move(from: choice, by: -1) }
        .onKeyPress(.rightArrow) { move(from: choice, by: 1) }
        .accessibilityLabel(Text(verbatim: choice.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func move(from choice: LookStyleChoice, by offset: Int) -> KeyPress.Result {
        let all = LookStyleChoice.allCases
        guard let index = all.firstIndex(of: choice) else { return .ignored }
        let next = all[min(max(index + offset, 0), all.count - 1)]
        focused = next
        LookStore.shared.choose(next)
        return .handled
    }
}

/// A window of a style, small: sidebar, two tiles, the accent. Decoration: the name beside it says which it is.
private struct LookStylePreview: View {
    let choice: LookStyleChoice
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let style = LookStore.resolved(choice)
        let colors = style.colors(dark: dark)
        let radius = min(style.cardRadius / 3, 6)
        let gap: CGFloat = style.tileGrid ? 0.5 : 4
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(color(colors.selection)).frame(height: 6)
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 2) {
                        if style.badges {
                            RoundedRectangle(cornerRadius: 1.5).fill(color(LookHue.allCases[index].rgb)).frame(width: 6, height: 6)
                        }
                        Capsule().fill(color(colors.sidebarQuiet).opacity(0.5)).frame(height: 3)
                    }
                    .frame(height: 6)
                }
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(width: 24)
            .background(color(colors.sidebar))
            HStack(spacing: gap) {
                ForEach(0..<2, id: \.self) { index in
                    let fill = style.tint(dark: dark) > 0 ? style.tinted(index == 0 ? .blue : .orange, dark: dark) : colors.card
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(color(colors.text).opacity(0.7)).frame(width: 12, height: 3)
                        Capsule().fill(color(colors.accentFill)).frame(width: 10, height: 6)
                        Spacer(minLength: 0)
                    }
                    .padding(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: style.tileGrid ? 0 : radius).fill(color(fill))
                        .shadow(color: .black.opacity(dark ? style.shadow.dark : style.shadow.light), radius: 2, y: 1))
                    .overlay(RoundedRectangle(cornerRadius: style.tileGrid ? 0 : radius).strokeBorder(color(colors.edge), lineWidth: 0.5))
                }
            }
            .padding(5)
            .background(color(colors.page))
        }
        // Behind glass there is a desktop.
        .background(style.translucentPage ? LinearGradient(colors: [color(LookRGB(0xE8A27C)), color(LookRGB(0x7C8CE8))],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [.clear], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.18)))
        .accessibilityHidden(true)
    }

    private func color(_ rgb: LookRGB) -> Color { Color(nsColor: rgb.nsColor) }
}
