import AppKit
import SwiftUI

/// Draws a view, and everything in it, larger (General → Appearance → Scale). The view is laid out at its own size in a hosting
/// view of its own, whose bounds are smaller than its frame: AppKit then enlarges text, symbols, rows and controls alike, sharp
/// and with clicks where they are drawn. It tells SwiftUI the enlarged size, so windows, sheets, popovers and the menu grow too.
///
/// Every root that AppKit puts in a window of its own needs it: a scene, a sheet, a popover. It is there at 100 % as well, so
/// that changing the scale keeps every view and its state.
struct InterfaceZoom<Content: View>: View {
    var scale: CGFloat
    var content: Content
    /// What the views inside would have read here: the app's objects, the locale, `openWindow`, `dismiss`.
    @Environment(\.self) private var environment

    var body: some View {
        ZoomHost(scale: scale, content: AnyView(content.environment(\.self, environment)))
    }
}

/// Stands for "no size proposed" on the way through `NSHostingController.sizeThatFits`, which takes numbers only.
private let unproposed: CGFloat = 1_000_003
private let unlimited: CGFloat = 1_000_000

private struct ZoomHost: NSViewRepresentable {
    var scale: CGFloat
    var content: AnyView

    func makeNSView(context: Context) -> ZoomBox { ZoomBox(content, scale: scale) }

    func updateNSView(_ box: ZoomBox, context: Context) {
        box.show(content)
        box.scale = scale
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView box: ZoomBox, context: Context) -> CGSize? {
        func inner(_ value: CGFloat?) -> CGFloat {
            guard let value else { return unproposed }
            return value.isFinite ? value / scale : unlimited
        }
        box.show(content)
        let size = box.controller.sizeThatFits(in: CGSize(width: inner(proposal.width), height: inner(proposal.height)))
        return CGSize(width: min(size.width * scale, unlimited), height: min(size.height * scale, unlimited))
    }
}

/// Gives the content the proposal as it was meant, and notices when the content wants another size than before.
private struct ZoomProposal: Layout {
    var resized: (CGSize) -> Void

    private func meant(_ value: CGFloat?) -> CGFloat? {
        guard let value, value != unproposed else { return nil }
        return value >= unlimited ? .infinity : value
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: meant(proposal.width), height: meant(proposal.height))) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        content.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
        resized(content.sizeThatFits(.unspecified))
    }
}

private final class ZoomBox: NSView {
    let controller: NSHostingController<AnyView>
    private var wanted: CGSize?
    var scale: CGFloat {
        didSet {
            guard scale != oldValue else { return }
            apply()
            invalidateIntrinsicContentSize()
            // A window that is now smaller than its content can be grows, once SwiftUI has said how small that is.
            DispatchQueue.main.async { [weak self] in DispatchQueue.main.async { self?.growWindow() } }
        }
    }

    init(_ content: AnyView, scale: CGFloat) {
        self.scale = scale
        controller = NSHostingController(rootView: content)
        super.init(frame: .zero)
        controller.sizingOptions = []
        // The place outside keeps the safe areas.
        (controller.view as? NSHostingView<AnyView>)?.safeAreaRegions = []
        addSubview(controller.view)
        show(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func show(_ content: AnyView) {
        controller.rootView = AnyView(ZoomProposal(resized: { [weak self] size in self?.contentWants(size) }) { content })
    }

    private func contentWants(_ size: CGSize) {
        guard size != wanted else { return }
        let first = wanted == nil
        wanted = size
        // Not now: this is in the middle of a layout.
        if !first { DispatchQueue.main.async { [weak self] in self?.invalidateIntrinsicContentSize() } }
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        apply()
    }

    private func apply() {
        setBoundsSize(NSSize(width: frame.width / scale, height: frame.height / scale))
        controller.view.frame = bounds
        needsDisplay = true
    }

    private func growWindow() {
        guard let window, window.styleMask.contains(.resizable), let size = window.contentView?.frame.size else { return }
        let least = window.contentMinSize
        guard size.width < least.width || size.height < least.height else { return }
        window.setContentSize(NSSize(width: max(size.width, least.width), height: max(size.height, least.height)))
    }
}
