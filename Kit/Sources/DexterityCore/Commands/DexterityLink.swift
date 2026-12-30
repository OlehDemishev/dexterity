import Foundation

/// `dexterity://run?rule=Name` (ADR-0016). A link can only ask to run one saved rule by its name; the engine refuses it
/// unless that rule allows links.
public enum DexterityLink {
    public static let scheme = "dexterity"

    public static func command(for url: URL) -> Command? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "run", url.path.isEmpty || url.path == "/",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 1, items[0].name == "rule", let name = items[0].value, !name.isEmpty, name.count <= 200
        else { return nil }
        return .runRule(name: name)
    }

    /// The link that runs the rule of this name.
    public static func run(_ name: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "run"
        // `URLComponents` leaves "+" and "&" as they are in a value, and some senders read "+" as a space.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=#")
        guard let value = name.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        parts.percentEncodedQuery = "rule=\(value)"
        return parts.url
    }
}
