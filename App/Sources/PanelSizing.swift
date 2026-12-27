import AppKit
import SwiftUI

/// The ONE way the app's floating panels (the HUD, the leader hint, the window switcher) measure their content (#130).
///
/// A hosting view must not size its window itself (AppKit throws during layout, #17), so every panel clears `sizingOptions`. But a
/// hosting view with no sizing options reports a `fittingSize` of (0, 0): the panel was then 0 × 0 and nobody could see it (#130).
/// So the order matters: measure first, then clear. Doing both here, in this order, means no panel can get it wrong. The check tool
/// (`PanelCheck`, part of `scripts/check.sh`) builds every kind of content through the same functions and fails on an empty size.
enum PanelSizing {
    /// A hosting view that is ready to be put in a panel, and the size the panel gets.
    struct Fit<Content: View> {
        let host: NSHostingView<Content>
        let size: NSSize
    }

    /// Measures `root` (whole points, so the text is never cut off), never larger than `limit`, then clears the hosting view's sizing
    /// options and gives it that frame.
    @MainActor
    static func fit<Content: View>(_ root: Content, limit: NSSize? = nil) -> Fit<Content> {
        let host = NSHostingView(rootView: root)
        let size = measure(host, limit: limit)
        return Fit(host: host, size: size)
    }

    /// For a view whose content depends on its own size (the window switcher): measure, let the caller put the size into the root view,
    /// and measure again would be wrong, so this only measures once and clears.
    @MainActor
    static func measure<Content: View>(_ host: NSHostingView<Content>, limit: NSSize? = nil) -> NSSize {
        // 1. Measure with the sizing options the hosting view starts with. 2. Only then clear them.
        let fitting = host.fittingSize
        host.sizingOptions = []
        var size = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        if let limit {
            size.width = min(size.width, limit.width)
            size.height = min(size.height, limit.height)
        }
        host.frame = NSRect(origin: .zero, size: size)
        return size
    }

    /// The ONE function that puts a measured hosting view into a panel (every `show()` of the three panels goes through it): the
    /// panel's content is `wrap(host)`, its content size is `size`, and `origin(size)` is where it stands. Nothing here orders the panel
    /// in, so the check tool can run it on a panel that is never shown.
    @MainActor
    static func apply(host: NSView, size: NSSize, to panel: NSPanel, wrap: (NSView) -> NSView, origin: (NSSize) -> NSPoint) {
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = wrap(host)
        panel.setContentSize(size)
        panel.setFrameOrigin(origin(size))
    }

    /// A panel nobody can see, or one that is absurdly large, is a bug (#130): what the check tool and the debug assertion refuse.
    static func isPlausible(_ size: NSSize, limit: NSSize? = nil) -> Bool {
        guard size.width >= 40, size.height >= 20, size.width.isFinite, size.height.isFinite else { return false }
        if let limit { return size.width <= limit.width && size.height <= limit.height }
        return size.width <= 4000 && size.height <= 4000
    }

    /// The bundle the app's own catalog texts come from: the app. The check tool points it at the built app.
    nonisolated(unsafe) static var resources: Bundle = .main
}

/// A text that is as wide as it needs to be, but wraps at `maxWidth` and is then as tall as its lines. `.frame(maxWidth:)` does not do
/// this for a hosting view's `fittingSize`: it reports the single-line width and the one-line height, so a longer translation (German)
/// was drawn in several lines inside a panel measured for one and was cut off. This layout proposes the narrower width itself, so
/// the measurement and the drawing agree.
struct WrapLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        // Whole points and one to spare: a text offered exactly the width it asked for can still break its line (a symbol from
        // another font in it, #114), and is then drawn in two lines in a panel measured for one.
        let ideal = ceil(child.sizeThatFits(.unspecified).width) + 1
        let width = min(proposal.width ?? .infinity, maxWidth, ideal)
        let size = child.sizeThatFits(ProposedViewSize(width: width, height: nil))
        // A text that fits is placed with the point to spare; one that wraps is as wide as its longest line, as before.
        return width < ideal ? size : CGSize(width: ideal, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
