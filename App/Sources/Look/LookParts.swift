import SwiftUI
import DexterityCore

/// The shared parts of the app's windows (#180): card, key cap, chip, buttons, switch, sidebar row. No animations. With Increase
/// Contrast every surface gets an outline.
private struct LookOutline<Outline: InsettableShape>: ViewModifier {
    var shape: Outline
    var line: Color
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay(shape.strokeBorder(contrast == .increased ? Look.text : line, lineWidth: contrast == .increased ? 1.5 : 1))
    }
}

extension View {
    func lookOutline(radius: CGFloat, line: Color = Look.line) -> some View {
        modifier(LookOutline(shape: RoundedRectangle(cornerRadius: radius), line: line))
    }

    /// The outline of a chip or a switch: a rounded rectangle of half the height draws ticks at its ends.
    func lookCapsuleOutline(_ line: Color) -> some View { modifier(LookOutline(shape: Capsule(style: .circular), line: line)) }

    /// A card: its fill and edge.
    func lookCard(fill: Color = Look.card, line: Color = Look.line, radius: CGFloat = 12) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(fill)).lookOutline(radius: radius, line: line)
    }

    /// The fill and edge of a warning.
    func lookWarningBox(radius: CGFloat = 9) -> some View {
        lookCard(fill: Look.warningFill, line: Look.warningLine, radius: radius)
    }
}

/// The buttons of the windows.
struct LookButtonStyle: ButtonStyle {
    enum Kind {
        /// An ordinary button.
        case plain
        /// The one main action.
        case prominent
        /// Looks like a field: what was chosen.
        case field
    }

    var kind = Kind.plain
    /// A square button with a symbol only.
    var square = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, style: self) }

    private struct Face: View {
        let configuration: Configuration
        let style: LookButtonStyle
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        private var fill: Color {
            switch style.kind {
            case .plain: return Look.button
            case .prominent: return Look.accentFill
            case .field: return Look.field
            }
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 7)
            configuration.label
                .font(.system(size: 13, weight: style.kind == .prominent ? .semibold : .regular))
                .foregroundStyle(style.kind == .prominent ? Color.white : Look.text)
                .lineLimit(1)
                .padding(.horizontal, style.square ? 0 : 12)
                .frame(width: style.square ? 28 : nil)
                .frame(minHeight: 28)
                .background(shape.fill(fill))
                .overlay(shape.fill(Color.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.14 : hovering ? 0.06 : 0)))
                .lookOutline(radius: 7, line: style.kind == .prominent ? Look.accentFill : Look.strongLine)
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.45)
                .onHover { hovering = $0 }
        }
    }
}

/// A switch drawn as in the drawings, for rows and headers. VoiceOver reads it as a switch.
struct LookSwitchStyle: ToggleStyle {
    /// On a selected row the colours change over.
    var onSelection = false

    func makeBody(configuration: Configuration) -> some View {
        let track = configuration.isOn ? (onSelection ? Look.knob : Look.accentFill) : Look.switchOff
        let knob = configuration.isOn && onSelection ? Look.accentFill : Look.knob
        return Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule(style: .circular).fill(track)
                Circle().fill(knob).frame(width: 16, height: 16).padding(2)
            }
            .frame(width: 34, height: 20)
            .lookCapsuleOutline(.clear)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// One choice of a filter.
struct LookChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12))
                .foregroundStyle(selected ? Look.selectionText : Look.mid)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Capsule(style: .circular).fill(selected ? Look.selection : Color.clear))
                .lookCapsuleOutline(selected ? Look.selection : Look.strongLine)
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A key or a key combination, as printed on a key.
struct LookKeyCap: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 12))
            .foregroundStyle(Look.text)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .frame(minWidth: 26)
            .background(RoundedRectangle(cornerRadius: 5).fill(Look.field))
            .lookOutline(radius: 5, line: Look.strongLine)
    }
}

/// One entry of the sidebar: symbol, title and, on the right, a number or the sign of a window of its own.
struct LookSidebarRow: View {
    let symbol: String
    let title: String
    var selected = false
    var count: Int?
    var opensWindow = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).accessibilityHidden(true)
            Text(verbatim: title).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if let count {
                Text(verbatim: Loc.integer(count)).font(.system(size: 11)).monospacedDigit()
            }
            if opensWindow {
                Image(systemName: "arrow.up.forward").font(.system(size: 10)).foregroundStyle(Look.quiet).accessibilityHidden(true)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(selected ? Look.selectionText : hovering ? Look.text : Look.mid)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7)
            .fill(selected ? Look.selection : hovering ? Color.primary.opacity(0.06) : Color.clear))
        .lookOutline(radius: 7, line: .clear)
        .contentShape(RoundedRectangle(cornerRadius: 7))
        .onHover { hovering = $0 }
    }
}
