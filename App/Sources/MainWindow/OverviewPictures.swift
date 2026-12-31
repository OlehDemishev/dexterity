import SwiftUI
import DexterityCore

/// The small pictures of the Overview's tiles. All of them are decoration: the line under each says the same in words.

/// Whether the tile stands for a feature that is switched off, and what the feature does.
struct TileState {
    var isOff = false
    var about: Text?
    var hue: LookHue?
}

private struct TileStateKey: EnvironmentKey {
    static let defaultValue = TileState()
}

extension EnvironmentValues {
    var tileState: TileState {
        get { self[TileStateKey.self] }
        set { self[TileStateKey.self] = newValue }
    }
}

extension View {
    /// The part of a tile that is shown dimmed, in the same place, while the feature is off: switching it on moves nothing.
    func tilePicture() -> some View { modifier(TilePicture()) }
}

private struct TilePicture: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(TileDimmed())
    }
}

struct TileDimmed: ViewModifier {
    @Environment(\.tileState) private var tile

    func body(content: Content) -> some View {
        content
            .opacity(tile.isOff ? 0.4 : 1)
            .disabled(tile.isOff)
            .accessibilityHidden(tile.isOff)
    }
}

/// The Mac's own keyboard, small, with the changed keys lit.
struct MiniKeyboard: View {
    var lit: Set<UInt32>
    @Environment(\.tileState) private var tile
    private static let board = KeyboardBoard.make(form: .ansi, fullSize: false)

    var body: some View {
        // Read here: what the canvas's closure reads is not followed when the style changes.
        let (litColor, plain) = (Look.tileDot(tile.hue), Look.key)
        return Canvas { context, size in
            let board = Self.board
            let unit = min(size.width / board.width, size.height / board.height)
            let left = (size.width - unit * board.width) / 2
            let gap = max(1, unit * 0.12)
            for key in board.keys {
                let frame = CGRect(x: left + key.x * unit, y: key.y * unit, width: key.width * unit, height: key.height * unit)
                    .insetBy(dx: gap / 2, dy: gap / 2)
                context.fill(Path(roundedRect: frame, cornerRadius: max(1.5, unit * 0.16)),
                             with: .color(lit.contains(key.usage) ? litColor : plain))
            }
        }
        .aspectRatio(Self.board.width / Self.board.height, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: 130)
        .accessibilityHidden(true)
    }
}

/// Apps and the layout each of them has, drawn: script letters, never the name of a layout of the user (ADR-0055).
struct LayoutBadges: View {
    /// How many of the badges are lit.
    var lit: Int
    var label: Bool
    @Environment(\.tileState) private var tile

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(zip(["A", "Я", "Ω"], ["safari", "envelope", "terminal"]).enumerated()), id: \.offset) { index, badge in
                VStack(spacing: 6) {
                    Image(systemName: badge.1).font(.system(size: 17)).foregroundStyle(Look.quiet).frame(height: 22)
                    Text(verbatim: badge.0)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(index < lit ? Look.tileOnFill(tile.hue) : Look.quiet)
                        .frame(width: 40, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(index < lit ? Look.tileFill(tile.hue) : Look.field))
                        .lookOutline(radius: 7, line: index < lit ? Look.tileFill(tile.hue) : Look.strongLine)
                }
            }
            if label {
                Image(systemName: "cursorarrow").font(.system(size: 17)).foregroundStyle(Look.accentText)
                Text(verbatim: "A")
                    .font(Look.noteFont.weight(.semibold))
                    .foregroundStyle(Look.text)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Look.button))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Where an abbreviation would stand while there is none.
struct EmptySnippetLines: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach([110.0, 80, 96], id: \.self) { width in
                HStack(spacing: 8) {
                    LookKeyCap(text: ";", color: Look.quiet)
                    Capsule().fill(Look.button).frame(width: width, height: 8)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A screen with two windows side by side, small: it stands in a strip.
struct WindowsDrawing: View {
    @Environment(\.tileState) private var tile

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3).fill(index == 0 ? Look.tileFill(tile.hue) : Look.button)
            }
        }
        .padding(4)
        .frame(width: 72, height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(Look.field))
        .lookOutline(radius: 6, line: Look.strongLine)
        .accessibilityHidden(true)
    }
}

/// The modifier keys, as printed on them.
struct ModifierCaps: View {
    var body: some View {
        HStack(spacing: 5) {
            ForEach(["⌃", "⌥", "⇧", "⌘"], id: \.self) { symbol in
                Text(verbatim: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Look.text)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Look.field))
                    .lookOutline(radius: 7, line: Look.strongLine)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A tile of the last row: its picture and its line side by side, so that the whole Overview fits a window.
struct StripContent<Picture: View>: View {
    let foot: Text?
    @ViewBuilder let picture: Picture

    var body: some View {
        HStack(spacing: 12) {
            picture.fixedSize().modifier(TileDimmed())
            TileFoot(foot)
            Spacer(minLength: 0)
        }
    }
}
