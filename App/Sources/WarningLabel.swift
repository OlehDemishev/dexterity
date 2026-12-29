import SwiftUI

// Warnings (#146). Orange text on a light background has a contrast of 2.3 to 1, red text 3.6 to 1, so only the sign has the colour
// and the sentence is written in the text colour of its place (a link keeps the link's colour). The sign is decoration: VoiceOver reads the sentence, once.

/// The sign of a warning, on its own beside a sentence.
struct WarningSign: View {
    var symbol = "exclamationmark.triangle.fill"
    var tint = Color.orange

    var body: some View {
        Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
    }
}

/// A warning sentence with its sign. Font and layout are the caller's (`.font(.caption)`); where the place would write text in
/// grey (a list header, a value of a form row), the caller adds `.foregroundStyle(Color.primary)`.
struct WarningLabel<Message: View>: View {
    var symbol: String
    var tint = Color.orange
    var message: Message

    init(symbol: String = "exclamationmark.triangle.fill", @ViewBuilder message: () -> Message) {
        self.symbol = symbol
        self.message = message()
    }

    var body: some View {
        Label {
            message
        } icon: {
            WarningSign(symbol: symbol, tint: tint)
        }
    }
}

extension WarningLabel where Message == Text {
    /// A sentence that is already translated.
    init(_ sentence: String, symbol: String = "exclamationmark.triangle.fill") {
        self.init(symbol: symbol) { Text(verbatim: sentence) }
    }
}

extension WarningLabel where Message == Text {
    /// Something went wrong or cannot be saved: a red sign. A sentence that is already translated.
    static func failure(_ sentence: String) -> WarningLabel {
        var label = WarningLabel(sentence, symbol: "exclamationmark.octagon.fill")
        label.tint = .red
        return label
    }
}
