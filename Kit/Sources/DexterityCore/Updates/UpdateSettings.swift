import Foundation

// Pure update logic (#9, ADR-0014, ADR-0032). Sparkle itself is imported only by the app target;
// everything that can be decided without it lives here and is unit-tested.

/// Which releases the user wants. One appcast holds both: stable items carry no channel, beta items
/// carry `<sparkle:channel>beta</sparkle:channel>` (ADR-0032).
public enum UpdateChannel: String, CaseIterable, Codable, Hashable, Sendable {
    /// Finished releases only.
    case stable
    /// Betas and finished releases, whichever is newer.
    case beta

    /// What `SPUUpdaterDelegate.allowedChannels(for:)` returns. Sparkle always reads the default
    /// channel (items without `sparkle:channel`), so a stable user gets an empty set and never sees a
    /// beta, and a beta user also gets every newer stable release.
    public var sparkleChannels: Set<String> {
        switch self {
        case .stable: return []
        case .beta: return [UpdateConfiguration.betaChannelName]
        }
    }

    public var title: String {
        switch self {
        case .stable: return Loc.string("Stable", comment: "Update channel: finished releases only.")
        case .beta: return Loc.string("Beta", comment: "Update channel: test versions before release.")
        }
    }

    public var explanation: String {
        switch self {
        case .stable:
            return Loc.string("Only finished releases.", comment: "Explains the Stable update channel. Followed by another sentence.")
        case .beta:
            return Loc.string("Try new features early. You also get every newer stable release.", comment: "Explains the Beta update channel. Followed by another sentence.")
        }
    }
}

/// Whether the updater may run in this build, and if not, why. Shown next to "Check for Updates…".
public enum UpdaterAvailability: Equatable, Sendable {
    case ready
    /// Debug builds (`make run`) never check or replace themselves with a release.
    case debugBuild
    /// `SPARKLE_PUBLIC_ED_KEY` in project.yml is empty: the signing key was not set up yet.
    case missingPublicKey
    /// The key in Info.plist is not a base64 EdDSA public key (32 bytes).
    case invalidPublicKey
    /// The feed URL is not HTTPS (ADR-0015).
    case insecureFeed
    /// Sparkle refused to start. The text is Sparkle's error description.
    case failedToStart(String)

    public var isReady: Bool { self == .ready }

    /// A short line for the menu and Settings; nil when ready.
    public var explanation: String? {
        switch self {
        case .ready:
            return nil
        case .debugBuild:
            return Loc.string("Updates are off in development builds.", comment: "Next to Check for Updates… in a build made from the source code.")
        case .missingPublicKey, .invalidPublicKey:
            return Loc.string("Updates are not set up in this build yet.", comment: "Next to Check for Updates… when the build has no update key.")
        case .insecureFeed:
            return Loc.string("Updates are off: the update address is not secure.", comment: "Next to Check for Updates… when the update address is not HTTPS.")
        case .failedToStart(let reason):
            return Loc.format("Updates could not start: %@", reason, comment: "Next to Check for Updates…. %@ is the error from the updater (Sparkle), in the system's language.")
        }
    }
}

public enum UpdateConfiguration {
    /// The single appcast on GitHub Pages. scripts/release.sh publishes to the same address
    /// (`FEED_URL` there; scripts/tests/release_test.sh checks they match).
    public static let feedURL = URL(string: "https://olehdemishev.github.io/dexterity/appcast.xml")!

    /// The `sparkle:channel` name of beta items.
    public static let betaChannelName = "beta"

    /// UserDefaults key of the user's channel choice. A UI-only preference, like Sparkle's own settings:
    /// it never goes through the engine or any transport, so nothing outside the app can switch channels.
    public static let channelDefaultsKey = "DexterityUpdateChannel"

    /// Info.plist key with the channel the build was released on (`DEXTERITY_BUILD_CHANNEL`).
    public static let buildChannelInfoKey = "DexterityBuildChannel"

    /// Info.plist key of the EdDSA public key (`SPARKLE_PUBLIC_ED_KEY` in project.yml).
    public static let publicKeyInfoKey = "SUPublicEDKey"

    /// - Parameters:
    ///   - publicKey: `SUPublicEDKey` from Info.plist (empty until the owner sets up the key).
    ///   - feedURL: the appcast address.
    ///   - isDebugBuild: true for `#if DEBUG` builds.
    public static func availability(publicKey: String?, feedURL: URL = feedURL, isDebugBuild: Bool) -> UpdaterAvailability {
        if isDebugBuild { return .debugBuild }
        let key = (publicKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // An unset build setting can leave the literal "$(SPARKLE_PUBLIC_ED_KEY)" behind.
        if key.isEmpty || key.hasPrefix("$(") { return .missingPublicKey }
        if !isValidPublicKey(key) { return .invalidPublicKey }
        if feedURL.scheme?.lowercased() != "https" { return .insecureFeed }
        return .ready
    }

    /// An EdDSA (ed25519) public key is 32 bytes, base64-encoded.
    public static func isValidPublicKey(_ key: String) -> Bool {
        guard let data = Data(base64Encoded: key) else { return false }
        return data.count == 32
    }

    /// The channel to use. The user's choice wins. Without one, the channel the installed build was
    /// released on: whoever downloads a beta is a beta tester, whoever downloads a stable release is not.
    /// Anything unknown means stable, so a broken value can never opt someone into betas.
    public static func channel(stored: String?, buildChannel: String?) -> UpdateChannel {
        if let stored, let choice = UpdateChannel(rawValue: stored) { return choice }
        if let buildChannel, let channel = UpdateChannel(rawValue: buildChannel) { return channel }
        return .stable
    }

    /// True when the resolved channel should be written to UserDefaults: on the first launch of a release
    /// build, so the choice survives an update to a build from the other channel (a beta tester who gets a
    /// stable release through the beta channel stays a beta tester).
    public static func shouldRemember(stored: String?) -> Bool {
        guard let stored else { return true }
        return UpdateChannel(rawValue: stored) == nil
    }
}
