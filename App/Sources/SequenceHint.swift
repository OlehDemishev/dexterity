import AppKit
import DexterityCore
import SwiftUI

/// The hint of a leader sequence (#107, ADR-0052 part 2): a small panel that lists the keys that can follow the leader with the name
/// of the rule each one runs, updated after every key and closed on a match, a timeout and every end. It never takes focus and never
/// takes a click (a non-activating panel that cannot become key, ignoring the mouse), shows on the screen of the app in front, also over
/// a full-screen app, and only draws what the engine publishes (`Engine.onSequenceHint`, newest only, every state numbered).
///
/// Only rule names are shown. A key that matches nothing is never shown: the engine says only "no match", and the panel says so for a
/// moment in neutral words.
@MainActor
enum SequenceHintPanel {
    private static var panel: HintPanel?
    private static var host: NSHostingView<SequenceHintView>?
    /// The newest state seen: an older one that arrives later (it cannot, but a panel that stays open is a dead screen) is dropped.
    private static var lastGeneration: UInt64 = 0
    private static var announced: String?
    private static var noticeClose: DispatchWorkItem?
    private static let noticeSeconds = 1.0

    static func show(_ state: SequenceHintState) {
        guard state.generation > lastGeneration else { return }
        lastGeneration = state.generation
        noticeClose?.cancel()
        noticeClose = nil
        switch state.content {
        case .closed:
            close()
        case .noMatch:
            display(state.content)
            let generation = state.generation
            let work = DispatchWorkItem {
                MainActor.assumeIsolated { if lastGeneration == generation { close() } }
            }
            noticeClose = work
            DispatchQueue.main.asyncAfter(deadline: .now() + noticeSeconds, execute: work)
        case .open:
            display(state.content)
        }
    }

    private static func display(_ content: SequenceHintContent) {
        guard let screen = activeScreen() else {
            close()
            return
        }
        let panel = self.panel ?? HintPanel()
        self.panel = panel
        let area = screen.visibleFrame
        let fitted = fit(content, area: area)
        let view = fitted.host
        arrange(fitted, on: panel, area: area)
        host = view
        panel.orderFrontRegardless()
        announce(content, from: panel)
    }

    /// The hosting view and size of the panel for `content` on a screen of this visible area: the one place the hint is measured
    /// (`PanelSizing`), also used by the check tool (`PanelCheck`).
    static func fit(_ content: SequenceHintContent, area: CGRect) -> PanelSizing.Fit<SequenceHintView> {
        let maxWidth = min(floor(area.width * 0.6), 460)
        return PanelSizing.fit(SequenceHintView(content: content, maxWidth: maxWidth),
                               limit: NSSize(width: maxWidth, height: floor(area.height * 0.8)))
    }

    /// Puts the measured view into the panel (`PanelSizing.apply`) without showing it: also what the check tool runs.
    static func arrange(_ fitted: PanelSizing.Fit<SequenceHintView>, on panel: NSPanel, area: CGRect) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel, wrap: { makeBackground(around: $0, size: fitted.size) },
                          origin: { origin(for: $0, area: area) })
    }

    /// A little above the bottom of the screen, lower if a tall hint would reach past the top.
    static func origin(for size: NSSize, area: CGRect) -> NSPoint {
        NSPoint(x: area.midX - size.width / 2, y: max(area.minY, min(area.minY + area.height * 0.22, area.maxY - size.height)))
    }

    /// Hides the panel and lets go of everything it showed.
    private static func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        host = nil
        announced = nil
    }

    /// The screen of the window the person is working in: the front app's top window; else the screen of the pointer.
    private static func activeScreen() -> NSScreen? {
        if let bounds = frontWindowBounds() {
            // Window bounds are in the display coordinates of Quartz (origin top left of the main display).
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let center = NSPoint(x: bounds.midX, y: primaryHeight - bounds.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) { return screen }
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// The bounds of the front app's top window on screen. Only geometry: no title is read, so no permission is needed.
    private static func frontWindowBounds() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in list {
            guard (window[kCGWindowOwnerPID as String] as? Int32) == pid, (window[kCGWindowLayer as String] as? Int) == 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.width > 40, bounds.height > 40 else { continue }
            return bounds
        }
        return nil
    }

    /// VoiceOver says what the hint shows as it changes (the panel itself is never focused).
    private static func announce(_ content: SequenceHintContent, from panel: NSPanel) {
        let text = content.accessibilityLabel
        guard !text.isEmpty, text != announced else { return }
        announced = text
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// A translucent rounded rectangle: Liquid Glass on macOS 26 and later, a blur of what is behind before. Light and dark follow the system.
    private static func makeBackground(around content: NSView, size: NSSize) -> NSView {
        let frame = NSRect(origin: .zero, size: size)
        let radius: CGFloat = 16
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
        blur.state = .active
        blur.maskImage = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        blur.addSubview(content)
        return blur
    }
}

/// Never key, never main, never activates Dexterity, ignores the mouse: the app in front stays in front and keeps every click.
private final class HintPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        // Over full-screen apps and on every Space, and not a window of its own to Mission Control or the Dock.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The leader and the keys typed so far, then one row for each key that can follow: the key and the rule's name (or how many rules
/// are below it), the list cut off with a count. Appears and changes without animation, so Reduce Motion has nothing to turn off.
struct SequenceHintView: View {
    let content: SequenceHintContent
    let maxWidth: CGFloat

    var body: some View {
        switch content {
        case .closed:
            EmptyView()
        case .noMatch:
            Label {
                Text(verbatim: SequenceHintContent.noMatchText)
            } icon: {
                Image(systemName: "keyboard")
            }
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
        case .open(let leader, let typed, let rows, let more):
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: ([leader] + typed).joined(separator: " "))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 10) {
                        Text(verbatim: row.key)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .frame(minWidth: 26)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.14)))
                        if let name = row.name {
                            Text(verbatim: name)
                                .font(.system(size: 14))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else {
                            Text("More keys follow (\(row.count))", bundle: PanelSizing.resources, comment: "Leader hint: next to a key that does not run a rule by itself but leads to more keys. The number is how many rules are below it.")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                }
                if more > 0 {
                    Text("Not shown: \(more)", bundle: PanelSizing.resources, comment: "Leader hint: under a list that was cut off. The number is how many more keys could follow and are not listed.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: maxWidth, alignment: .leading)
            // One element for VoiceOver: the engine's own sentence says it all, and it is announced when the hint changes.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
        }
    }
}
