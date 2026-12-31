import SwiftUI
import DexterityCore

/// The shared parts of the app's windows (#180): card, key cap, chip, buttons, switch, sidebar row. Switches and chips move for
/// a moment, none with Reduce Motion. With Increase Contrast every surface gets an outline.
private struct LookOutline<Outline: InsettableShape>: ViewModifier {
    var shape: Outline
    var line: Color
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay(shape.strokeBorder(contrast == .increased ? Look.text : line, lineWidth: contrast == .increased ? 1.5 : 1))
    }
}

extension View {
    func lookOutline(radius: CGFloat, line: Color = Look.edge) -> some View {
        modifier(LookOutline(shape: RoundedRectangle(cornerRadius: radius), line: line))
    }

    /// The outline of a chip or a switch: a rounded rectangle of half the height draws ticks at its ends.
    func lookCapsuleOutline(_ line: Color) -> some View { modifier(LookOutline(shape: Capsule(style: .circular), line: line)) }

    /// A card: its fill and edge.
    func lookCard(fill: Color = Look.card, line: Color = Look.edge, radius: CGFloat = Look.cardRadius) -> some View {
        modifier(LookCardSurface(fill: fill, radius: radius)).lookOutline(radius: radius, line: line)
    }

    /// The text colours and the tint of the chosen style, for a whole window or the menu. `.secondary` follows them.
    func lookRoot() -> some View { modifier(LookRoot()) }

    /// A grouped form of macOS's controls on the page of the main window: the form's own background gives way to the page.
    func lookForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .tint(Look.accentFill)
            .toggleStyle(LookFormSwitchStyle())
            .frame(maxWidth: Look.formWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.pageGround)
    }

    /// A note under a control: quiet, and never smaller than 12.
    func lookNote() -> some View {
        font(Look.noteFont).foregroundStyle(Look.quiet)
    }

    /// A one-line text field as drawn: plain, with its own fill and edge.
    func lookField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Look.controlRadius).fill(Look.field))
            .lookOutline(radius: Look.controlRadius, line: Look.strongLine)
    }

    /// The fill and edge of a warning.
    func lookWarningBox(radius: CGFloat = 9) -> some View {
        lookCard(fill: Look.warningFill, line: Look.warningLine, radius: radius)
    }
}

/// The fill of a card with its shadow and, in glass, its light upper edge.
private struct LookCardSurface: ViewModifier {
    let fill: Color
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let style = Look.style
        let shape = RoundedRectangle(cornerRadius: radius)
        let shadow = radius > 0 ? (scheme == .dark ? style.shadow.dark : style.shadow.light) : 0
        content
            .background {
                shape.fill(fill).shadow(color: .black.opacity(shadow), radius: style.shadow.radius, y: style.shadow.y)
            }
            .overlay {
                if style.highlight && radius > 0 {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.22 : 0.7), .clear],
                                                      startPoint: .top, endPoint: .center), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct LookRoot: ViewModifier {
    func body(content: Content) -> some View {
        let own = Look.style.choice != .graphite
        let text = own ? Look.text : Color.primary
        // Three levels, the third faint: macOS fills its own buttons and pickers with the last one given, and with only two
        // of them that fill was the quiet text's solid colour, under a dark title.
        content
            .foregroundStyle(text, own ? Look.quiet : Color.secondary, text.opacity(0.1))
            .tint(own ? Look.accentFill : nil)
    }
}

/// The blur of what is behind the window, under a translucent colour. Off screen there is nothing behind: a drawn desktop then.
struct LookBackdrop: View {
    let material: NSVisualEffectView.Material
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let wallpaper = LookStore.shared.pictureWallpaper {
            LinearGradient(colors: (scheme == .dark ? wallpaper.dark : wallpaper.light).map { Color(nsColor: LookRGB($0).nsColor) }, startPoint: .topLeading,
                           endPoint: .bottomTrailing)
        } else {
            Effect(material: material)
        }
    }

    private struct Effect: NSViewRepresentable {
        let material: NSVisualEffectView.Material

        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.blendingMode = .behindWindow
            view.state = .followsWindowActiveState
            view.material = material
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
    }
}

/// A section's symbol: on a coloured square where the style has badges, else plain.
struct LookSymbol: View {
    let symbol: String
    let hue: LookHue
    var plain: Color?
    var side: CGFloat = 20

    var body: some View {
        if Look.style.badges {
            Image(systemName: symbol)
                .font(.system(size: side * 0.55, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: side, height: side)
                .background(RoundedRectangle(cornerRadius: side * 0.28).fill(Look.hueFill(hue)))
                .accessibilityHidden(true)
        } else {
            Image(systemName: symbol)
                .foregroundStyle(plain.map { AnyShapeStyle($0) } ?? AnyShapeStyle(HierarchicalShapeStyle.primary))
                .frame(width: 18)
                .accessibilityHidden(true)
        }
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
            let shape = RoundedRectangle(cornerRadius: Look.controlRadius)
            configuration.label
                .font(.system(size: 13, weight: style.kind == .prominent ? .semibold : .regular))
                .foregroundStyle(style.kind == .prominent ? Look.onAccent : Look.text)
                .lineLimit(1)
                .padding(.horizontal, style.square ? 0 : 12)
                .frame(width: style.square ? 28 : nil)
                .frame(minHeight: 28)
                .background(shape.fill(fill))
                .overlay(shape.fill(Color.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.14 : hovering ? 0.06 : 0)))
                .lookOutline(radius: Look.controlRadius, line: style.kind == .prominent ? Look.accentFill : Look.strongLine)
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

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, onSelection: onSelection) }

    private struct Face: View {
        let configuration: Configuration
        let onSelection: Bool
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var enabled

        var body: some View {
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
                .overlay(Capsule(style: .circular).fill(Color.primary.opacity(hovering && enabled ? 0.08 : 0)))
                .lookCapsuleOutline(.clear)
                .contentShape(Capsule())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: configuration.isOn)
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation {
                // Its own style named: with this one it would represent itself, without end.
                Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
            }
            .onHover { hovering = $0 }
        }
    }
}

/// A row of a form with the app's own switch at its end: macOS draws its switch grey while the window is not in front, on or off.
struct LookFormSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(LookSwitchStyle())
        } label: {
            // The switch says it to VoiceOver.
            configuration.label.accessibilityHidden(true)
        }
    }
}

/// One choice of a filter.
struct LookChip: View {
    let title: String
    let selected: Bool
    /// A number beside the title.
    var count: Int?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                if let count {
                    Text(verbatim: Loc.integer(count)).monospacedDigit()
                }
            }
                .font(.system(size: 12))
                .foregroundStyle(selected ? Look.selectionText : Look.mid)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Capsule(style: .circular)
                    .fill(selected ? Look.selection : Color.primary.opacity(hovering ? 0.07 : 0)))
                .lookCapsuleOutline(selected ? Look.selection : Look.strongLine)
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: selected)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A key or a key combination, as printed on a key.
struct LookKeyCap: View {
    let text: String
    var color: Color?

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 12))
            .foregroundStyle(color ?? Look.text)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .frame(minWidth: 26)
            .background(RoundedRectangle(cornerRadius: 5).fill(Look.field))
            .lookOutline(radius: 5, line: Look.strongLine)
    }
}

/// One entry of the sidebar: symbol, title and, on the right, a number.
struct LookSidebarRow: View {
    let symbol: String
    let title: String
    var selected = false
    /// The keyboard is here. Filled as under the pointer, so that a click goes straight from that fill to the selected one.
    var focused = false
    var count: Int?
    var hue = LookHue.gray
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            LookSymbol(symbol: symbol, hue: hue)
            Text(verbatim: title).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if let count {
                Text(verbatim: Loc.integer(count)).font(Look.numberFont)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(selected ? Look.selectionText : hovering || focused ? Look.text : Look.mid)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: Look.rowRadius - 2)
            .fill(selected ? Look.selection : hovering || focused ? Color.primary.opacity(0.06) : Color.clear))
        .lookOutline(radius: Look.rowRadius - 2, line: .clear)
        .contentShape(RoundedRectangle(cornerRadius: Look.rowRadius - 2))
        .onHover { hovering = $0 }
    }
}

/// Up to three parts in a row: the first takes the room that is left, the last stands at the right end. Where they do not fit, the
/// second goes to a line of its own. Every part is one view at every width, so a field keeps its focus and a popover stays open
/// while the window is resized (`ViewThatFits` makes a new view).
struct LookWrappingRow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in arrange(width: bounds.width, subviews: subviews).frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width proposed: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        guard let first = ideal.first else { return (.zero, []) }
        let second = ideal.count > 1 ? ideal[1] : .zero, last = ideal.count > 2 ? ideal[2] : .zero
        let secondRoom = second.width > 0 ? second.width + spacing : 0
        let lastRoom = last.width > 0 ? last.width + spacing : 0
        let whole = first.width + secondRoom + lastRoom
        var width = whole
        if let proposed, proposed.isFinite { width = proposed }
        let oneLine = whole <= width
        let firstRoom = max(0, width - lastRoom - (oneLine ? secondRoom : 0))
        let firstSize = subviews[0].sizeThatFits(ProposedViewSize(width: firstRoom, height: nil))
        var line = max(firstSize.height, last.height)
        if oneLine { line = max(line, second.height) }
        var frames = [CGRect(x: 0, y: (line - firstSize.height) / 2, width: min(firstSize.width, firstRoom), height: firstSize.height)]
        var height = line
        if ideal.count > 1 {
            if oneLine {
                frames.append(CGRect(x: width - lastRoom - second.width, y: (line - second.height) / 2, width: second.width,
                                     height: second.height))
            } else {
                let size = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
                frames.append(CGRect(x: 0, y: line + lineSpacing, width: min(size.width, width), height: size.height))
                if size.height > 0 { height = line + lineSpacing + size.height }
            }
        }
        if ideal.count > 2 {
            frames.append(CGRect(x: width - last.width, y: (line - last.height) / 2, width: last.width, height: last.height))
        }
        return (CGSize(width: width, height: height), frames)
    }
}

/// Chips one after another, wrapped to the width.
struct ChipsLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arranged = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in arranged.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            // Wider than a line: it gets the line, and the height it needs there.
            if size.width > width {
                size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                size.width = min(size.width, width)
            }
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (CGSize(width: widest, height: y + line), frames)
    }
}
