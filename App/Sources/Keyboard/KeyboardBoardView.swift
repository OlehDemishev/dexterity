import SwiftUI
import DexterityCore

/// What a key's role is called in the list under the drawing and by VoiceOver.
func keyRoleText(_ reading: KeyReading) -> String {
    switch reading {
    case .elsewhere:
        return String(localized: "Set up elsewhere", comment: "Keyboard section: the role of a key that is set up in another place of the app.")
    case .role(.asUsual):
        return String(localized: "As usual", comment: "Keyboard section: a key that does what it always does.")
    case .role(.language):
        return String(localized: "Switches the language", comment: "Keyboard section: the key selects the next keyboard layout.")
    case .role(.otherKey(let to)):
        let key = KeyNames.name(of: to)
        return String(localized: "Works as \(key)", comment: "Keyboard section: the key acts as another key. The value is that key, e.g. “Escape ⎋”.")
    case .role(.action(let rule)):
        let actions = VisibleText.make(rule.actions.map(\.title).joined(separator: ", ")).text
        return String(localized: "Runs: \(actions)", comment: "Keyboard section: the key runs these actions. The value lists their names.")
    }
}

/// The sign on a changed key, so that it is not told by its colour alone.
private func keyRoleSign(_ reading: KeyReading, unsaved: Bool, doesNothing: Bool) -> String? {
    if unsaved { return "pencil" }
    if doesNothing { return "exclamationmark" }
    switch reading {
    case .elsewhere: return "ellipsis"
    case .role(.asUsual): return nil
    case .role(.language): return "globe"
    case .role(.otherKey): return "arrow.right"
    case .role(.action): return "bolt.fill"
    }
}

/// The drawn keyboard: every key a button, the selected one ringed, changed ones filled and marked. Arrow keys move around it.
struct KeyboardBoardView: View {
    @ObservedObject var model: KeyboardWindowModel
    /// How high the drawing may be; it keeps its shape.
    let maxHeight: CGFloat
    @FocusState private var focused: Bool

    var body: some View {
        let board = model.board
        GeometryReader { proxy in
            let unit = min(proxy.size.width / board.width, proxy.size.height / board.height)
            ZStack(alignment: .topLeading) {
                ForEach(board.keys) { key in
                    KeyCap(key: key, unit: unit, reading: model.reading(key.usage), unsaved: model.isUnsaved(key.usage),
                           doesNothing: model.doesNothing(key.usage), roleText: model.roleText(key.usage),
                           selected: model.selection == key.usage) {
                        model.selection = key.usage
                        focused = true
                    }
                    .frame(width: key.width * unit, height: key.height * unit)
                    .offset(x: key.x * unit, y: key.y * unit)
                }
            }
            .frame(width: board.width * unit, height: board.height * unit, alignment: .topLeading)
            .frame(maxWidth: .infinity)
        }
        .aspectRatio(board.width / board.height, contentMode: .fit)
        .frame(maxHeight: maxHeight)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            let way: BoardDirection
            switch direction {
            case .left: way = .left
            case .right: way = .right
            case .up: way = .up
            case .down: way = .down
            @unknown default: return
            }
            model.selection = model.selection.map { board.neighbor(of: $0, way) } ?? board.keys.first?.usage
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Keyboard", comment: "Title of the Keyboard section and the VoiceOver name of the drawn keyboard."))
    }
}

private struct KeyCap: View {
    let key: BoardKey
    let unit: CGFloat
    let reading: KeyReading
    let unsaved: Bool
    let doesNothing: Bool
    let roleText: String
    let selected: Bool
    let select: () -> Void

    var body: some View {
        let changed = !reading.isAsUsual || unsaved
        let half = key.height < 1
        let radius = max(3, unit * 0.14)
        Button(action: select) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: radius)
                    .fill(changed ? Look.accentText.opacity(0.3) : Look.button)
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(Look.strongLine)
                Text(verbatim: KeyNames.legend(of: key.usage))
                    .font(.system(size: max(8, unit * (half ? 0.24 : 0.32))))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let sign = keyRoleSign(reading, unsaved: unsaved, doesNothing: doesNothing) {
                    Image(systemName: sign)
                        .font(.system(size: max(6, unit * 0.22), weight: .bold))
                        .padding(half ? 1 : max(2, unit * 0.07))
                }
                if selected {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(Look.accentText, lineWidth: 2.5)
                }
            }
            .foregroundStyle(Look.text)
            .padding(max(1, unit * 0.045))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(key.isFn)
        .help(key.isFn
              ? String(localized: "The Fn (Globe) key cannot be changed here. System Settings → Keyboard sets what it does.", comment: "Keyboard section: help tag of the Fn key, which is drawn and cannot be chosen. Use the macOS names.")
              : KeyNames.name(of: key.usage))
        .accessibilityLabel(KeyNames.name(of: key.usage))
        .accessibilityValue(key.isFn
                            ? String(localized: "Cannot be changed", comment: "Keyboard section: VoiceOver value of the Fn key.")
                            : unsaved ? roleText + ", " + String(localized: "Not saved", comment: "Keyboard section: a key has actions that were not saved.") : roleText)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
