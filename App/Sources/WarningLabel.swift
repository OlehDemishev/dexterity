import SwiftUI

// Warnings (#146). Orange text on a light background has a contrast of 2.3 to 1, so only the sign is orange and the sentence is
// written in the text colour of its place. The sign is decoration: VoiceOver reads the sentence, once.

/// The sign of a warning, on its own beside a sentence.
struct WarningSign: View {
    var symbol = "exclamationmark.triangle.fill"
    var tint = Color.orange

    var body: some View {
        Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
    }
}

/// A warning sentence with its sign. Font and layout are the caller's (`.font(.caption)`); where the place would write text in
/// grey or in the link colour (a list header, a value of a form row, a link button), the caller adds
/// `.foregroundStyle(Color.primary)`.
struct WarningLabel<Message: View>: View {
    var symbol: String
    var message: Message

    init(symbol: String = "exclamationmark.triangle.fill", @ViewBuilder message: () -> Message) {
        self.symbol = symbol
        self.message = message()
    }

    var body: some View {
        Label {
            message
        } icon: {
            WarningSign(symbol: symbol)
        }
    }
}

extension WarningLabel where Message == Text {
    /// A sentence that is already translated.
    init(_ sentence: String, symbol: String = "exclamationmark.triangle.fill") {
        self.init(symbol: symbol) { Text(verbatim: sentence) }
    }
}
