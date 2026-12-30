import AppKit

/// Receives the `dexterity://` links macOS hands to the app. Links that come before the model is there wait for it.
final class LinkDelegate: NSObject, NSApplicationDelegate {
    private static var waiting: [URL] = []
    private static var handler: (@MainActor (URL) -> Void)?

    @MainActor static func receive(_ take: @escaping @MainActor (URL) -> Void) {
        handler = take
        let early = waiting
        waiting = []
        early.forEach(take)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls {
                if let handler = Self.handler { handler(url) } else if Self.waiting.count < 4 { Self.waiting.append(url) }
            }
        }
    }
}
