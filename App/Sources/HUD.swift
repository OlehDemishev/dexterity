import AppKit
import DexterityCore
import SwiftUI

/// A short on-screen hint at the bottom of the screen: which rule fired, or the level an edge slide
/// changes (#65).
enum HUD {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?
    /// Counts shows, so the end of an old fade-out never hides a newer text.
    private static var generation = 0
    /// The level indicator on screen, updated in place while a slide goes on: no new view, no new
    /// size, no flicker. nil while the panel shows text.
    private static var levelHost: NSHostingView<LevelHUDView>?
    /// What decides the level indicator's size: which level, and a bar or a sentence.
    private static var levelLayout: String?

    static func show(_ text: String) {
        levelHost = nil
        levelLayout = nil
        let fit = fitText(text)
        present(fit.host, size: fit.size)
    }

    /// A sentence or two that must be read (#172: what a quick action of a rule has to say): wraps, and stays longer.
    static func showNotice(_ text: String) {
        levelHost = nil
        levelLayout = nil
        let fit = fitNotice(text)
        present(fit.host, size: fit.size, seconds: 6)
    }

    /// Shows or updates the level indicator. Called for every change of a slide, coalesced to the newest.
    static func showLevel(_ indicator: LevelIndicator) {
        let layout = "\(indicator.level.rawValue)-\(indicator.unavailable?.rawValue ?? "bar")"
        if let host = levelHost, layout == levelLayout, let panel, panel.isVisible {
            host.rootView = LevelHUDView(indicator: indicator)
            keepShowing(panel)
            return
        }
        let fit = fitLevel(indicator)
        let host = fit.host
        levelHost = host
        levelLayout = layout
        present(host, size: fit.size)
    }

    /// The hosting views and sizes of the two kinds of HUD (`PanelSizing`; also used by the check tool `PanelCheck`).
    static func fitText(_ text: String) -> PanelSizing.Fit<HUDView> { MainActor.assumeIsolated { PanelSizing.fit(HUDView(text: text)) } }
    static func fitLevel(_ indicator: LevelIndicator) -> PanelSizing.Fit<LevelHUDView> { MainActor.assumeIsolated { PanelSizing.fit(LevelHUDView(indicator: indicator)) } }

    static func fitNotice(_ text: String) -> PanelSizing.Fit<NoticeHUDView> { MainActor.assumeIsolated { PanelSizing.fit(NoticeHUDView(text: text)) } }

    private static func present(_ host: NSView, size: NSSize, seconds: Double = 0.9) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        // Never make the hosting view the panel's contentView: SwiftUI then manages the window's size
        // during layout, and AppKit throws ("needs another Update Constraints in Window pass", #17).
        // `PanelSizing` measured it and cleared its sizing options, so it adds no size constraints either.
        arrange(host, size: size, on: panel, visible: (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame)
        panel.orderFrontRegardless()
        keepShowing(panel, for: seconds)
    }

    /// Puts the measured view into the panel (`PanelSizing.apply`) without showing it: also what the check tool runs.
    static func arrange(_ host: NSView, size: NSSize, on panel: NSPanel, visible: CGRect?) {
        MainActor.assumeIsolated {
            PanelSizing.apply(host: host, size: size, to: panel, wrap: { host in
                let container = NSView(frame: host.frame)
                container.addSubview(makeCapsule(around: host))
                return container
            }, origin: { size in
                guard let visible else { return .zero }
                return NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 120)
            })
        }
    }

    /// Fully visible now, and fades out `seconds` after the last call.
    private static func keepShowing(_ panel: NSPanel, for seconds: Double = 0.9) {
        generation += 1
        let shown = generation
        // Through the animator, to replace a fade-out that may still be running.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }

        hideWork?.cancel()
        let work = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: {
                if shown == generation {
                    panel.orderOut(nil)
                    levelHost = nil
                    levelLayout = nil
                }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// A translucent capsule: Liquid Glass on macOS 26 and later, a blur of what is behind the window before.
    /// A SwiftUI material blends the whole background into one flat colour here and looks opaque.
    private static func makeCapsule(around content: NSView) -> NSView {
        let frame = content.frame
        let radius = min(frame.width, frame.height) / 2
        // CI may still build with an SDK that has no NSGlassEffectView.
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.cornerRadius = radius
            glass.contentView = content
            return glass
        }
        #endif
        let blur = NSVisualEffectView(frame: frame)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        // The panel is never the active window; without this the blur would be drawn as inactive.
        blur.state = .active
        let mask = NSImage(size: frame.size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        blur.maskImage = mask
        blur.addSubview(content)
        return blur
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

struct HUDView: View {
    let text: String

    var body: some View {
        Text(text)
            .lineLimit(1)
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
    }
}

struct NoticeHUDView: View {
    let text: String

    var body: some View {
        WrapLayout(maxWidth: 380) {
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }
}

/// The level indicator (#65): the level's symbol and a bar, or one sentence when macOS cannot change it.
/// One element for VoiceOver: the level's name and its value, as the HUD's text is today.
struct LevelHUDView: View {
    let indicator: LevelIndicator

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: indicator.symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 24)
            if let value = indicator.value {
                LevelBar(value: value, dimmed: indicator.muted)
                    .frame(width: 180, height: 6)
                // As wide as 100 %, whatever the font: the panel keeps its first size during a slide.
                Text(Loc.percent(100))
                    .hidden()
                    .overlay(alignment: .trailing) { Text(Loc.percent(indicator.percent ?? 0)).fixedSize() }
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 44, alignment: .trailing)
            } else if let unavailable = indicator.unavailable {
                WrapLayout(maxWidth: 340) {
                    Text(unavailable.message)
                        .font(.system(size: 15, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(indicator.level.title)
        .accessibilityValue(indicator.accessibilityValue)
    }
}

/// A plain bar, drawn without animation so it follows the finger frame by frame.
private struct LevelBar: View {
    let value: Double
    let dimmed: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.2))
                Capsule()
                    .fill(.primary.opacity(dimmed ? 0.4 : 1))
                    .frame(width: max(0, min(1, value)) * proxy.size.width)
            }
        }
        .transaction { $0.animation = nil }
    }
}
