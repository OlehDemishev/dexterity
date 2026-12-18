import Foundation

/// The name a touch recording is made under (#54), e.g. "edge-left-up": the start of the fixture names in
/// `Kit/Tests/DexterityCoreTests/Fixtures/touches` and of the file name, so a recording is easy to find
/// and to split into fixtures (`scripts/split-touches.py`). Not translated: it names files.
public enum TouchRecordingLabel {
    /// Longest name kept, in characters.
    public static let maxLength = 48

    /// Names the touch visualizer suggests: the gestures and the noise that fixtures are made of.
    public static let suggestions = [
        "edge-left-up", "edge-left-down", "edge-right-up", "edge-right-down",
        "point-to-edge", "scroll-near-edge", "rest-at-edge", "tap-at-edge", "click-at-edge",
        "tap2", "tap3", "tap4-upper", "tap4-lower", "tap5",
        "swipe3-up", "swipe3-down", "swipe4-up", "swipe4-down", "swipe4-left", "swipe4-right",
        "pinch2-in", "pinch2-out",
        "swipe3-up-left", "swipe3-up-right", "swipe3-down-left", "swipe3-down-right", "swipe3-near-diagonal",
        "swipe2-from-left", "swipe2-from-right", "swipe2-from-top", "swipe2-from-bottom", "scroll-from-edge",
        "rotate2-cw", "rotate2-ccw", "rotate3-cw", "rotate3-ccw", "rotate5-cw", "rotate5-ccw", "pinch2-turning",
        "scroll-arc",
        "noise-pointer", "noise-scroll", "noise-rest", "noise-touch"
    ]

    /// The name made safe for a file name: lower-case ASCII letters, digits and single hyphens, at most
    /// `maxLength` characters; nil if nothing is left. "Edge Left ↑ up!" → "edge-left-up".
    public static func slug(_ text: String?) -> String? {
        guard let text else { return nil }
        var result = ""
        var pendingHyphen = false
        for scalar in text.lowercased().unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                if pendingHyphen && !result.isEmpty { result.append("-") }
                pendingHyphen = false
                result.unicodeScalars.append(scalar)
            } else {
                pendingHyphen = true
            }
            if result.count >= maxLength { break }
        }
        result = String(result.prefix(maxLength))
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? nil : result
    }

    /// Every suggestion, those that start with what was typed first, then those that contain it, then the
    /// rest: after recording `edge-left-up` the next name is still one click away.
    public static func suggestions(for text: String) -> [String] {
        guard let typed = slug(text) else { return suggestions }
        let starting = suggestions.filter { $0.hasPrefix(typed) }
        let containing = suggestions.filter { !$0.hasPrefix(typed) && $0.contains(typed) }
        return starting + containing + suggestions.filter { !$0.contains(typed) }
    }
}
