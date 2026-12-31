import Foundation

/// A link without what only follows who clicked it (roadmap step 6, clean URLs). Pure. A short list of its own of the
/// well-known parameters; everything else of the link stays byte for byte.
public enum LinkCleaner {
    private static let everywhere: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id", "igshid",
        "mc_cid", "mc_eid", "mkt_tok", "_openstat", "vero_id", "oly_anon_id", "oly_enc_id",
    ]
    /// Parameters that are only tracking on these sites, and may mean something elsewhere.
    private static let bySite: [String: Set<String>] = [
        "youtube.com": ["si", "pp"], "youtu.be": ["si"], "open.spotify.com": ["si"], "instagram.com": ["igsh"],
        "x.com": ["s", "t", "ref_src"], "twitter.com": ["s", "t", "ref_src"],
    ]

    /// Nil: the text is not one web link, or there is nothing to take off.
    public static func clean(_ text: String) -> String? {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.utf8.count <= 8_000, !link.contains(where: \.isWhitespace), var parts = URLComponents(string: link),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), let host = parts.host?.lowercased(),
              let items = parts.percentEncodedQueryItems else { return nil }
        let extra = bySite.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? []
        let kept = items.filter { item in
            let name = item.name.lowercased()
            return !(name.hasPrefix("utm_") || everywhere.contains(name) || extra.contains(name))
        }
        guard kept.count < items.count else { return nil }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.string
    }
}
