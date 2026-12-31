import AppKit
import DexterityCore
import ScreenCaptureKit
import SwiftUI

/// The panel of a window switch (#88, ADR-0044): the open windows with their app's icon and title, the selected one
/// marked, laid out along the gesture's axis so the selection moves the way the fingers move. It never takes focus
/// (a non-activating panel that cannot become key), ignores the mouse and closes on every end. The engine publishes
/// the newest state (`Engine.onWindowSwitch`); this only draws it.
///
/// A window's title is private: it is drawn here and nowhere else; never logged, stored or put in a report.
@MainActor
enum WindowSwitcher {
    private static var panel: SwitcherPanel?
    private static var host: NSHostingView<WindowSwitchView>?
    /// What decides the panel's size: the list's shape, so the selection moving never resizes it.
    private static var layout: String?
    private static var announced: String?

    /// The setting; pictures are taken only while macOS also allows it.
    static var wantsPictures = false

    static func show(_ state: WindowSwitchPanelState) {
        guard state.isOpen else {
            close()
            return
        }
        let shape = shapeKey(of: state)
        if let host, shape == layout, let panel, panel.isVisible {
            host.rootView = WindowSwitchView(state: state, maxSize: panel.frame.size)
            announce(state, from: panel)
            return
        }
        // No display: nothing to show it on.
        guard let screen = currentScreen() else {
            close()
            return
        }
        let panel = self.panel ?? SwitcherPanel()
        self.panel = panel
        let area = screen.visibleFrame
        let fitted = fit(state, area: area)
        let view = fitted.host
        arrange(fitted, on: panel, area: area)
        host = view
        layout = shape
        announced = nil
        panel.orderFrontRegardless()
        announce(state, from: panel)
        if wantsPictures, case .open(let windows, _, _) = state, CGPreflightScreenCaptureAccess() {
            SwitcherPictures.shared.load(windows.map(\.windowNumber))
        }
    }

    /// The hosting view and size of the panel for `state` on a screen of this visible area (`PanelSizing`; also used by `PanelCheck`).
    static func fit(_ state: WindowSwitchPanelState, area: CGRect) -> PanelSizing.Fit<WindowSwitchView> {
        let maxSize = NSSize(width: floor(area.width * 0.9), height: floor(area.height * 0.8))
        let view = NSHostingView(rootView: WindowSwitchView(state: state, maxSize: maxSize))
        let size = PanelSizing.measure(view, limit: maxSize)
        // The list is as long as the size it got (it scrolls inside it).
        view.rootView = WindowSwitchView(state: state, maxSize: size)
        return PanelSizing.Fit(host: view, size: size)
    }

    /// Puts the measured view into the panel (`PanelSizing.apply`) without showing it: also what the check tool runs.
    static func arrange(_ fitted: PanelSizing.Fit<WindowSwitchView>, on panel: NSPanel, area: CGRect) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel, wrap: { makeBackground(around: $0, size: fitted.size) },
                          origin: { NSPoint(x: area.midX - $0.width / 2, y: area.midY - $0.height / 2) })
    }

    /// Hides the panel and lets go of everything it showed: no window title stays in memory.
    private static func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        host = nil
        layout = nil
        announced = nil
        SwitcherPictures.shared.forget()
    }

    /// The screen the pointer is on: where the person is looking when the fingers slide.
    private static func currentScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func shapeKey(of state: WindowSwitchPanelState) -> String {
        switch state {
        case .closed: return "closed"
        case .needsAccessibility(let axis): return "needs-\(axis.rawValue)"
        case .cannotSwitchApps(let refusal, let axis): return "apps-\(refusal.rawValue)-\(axis.rawValue)"
        case .open(let windows, _, let axis): return "open-\(axis.rawValue)-\(windows.count)-\(windows.map(\.windowNumber))"
        }
    }

    /// VoiceOver says which window is selected as it changes (the panel itself is never focused).
    private static func announce(_ state: WindowSwitchPanelState, from panel: NSPanel) {
        let text = state.accessibilityLabel
        guard text != announced else { return }
        announced = text
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// A translucent rounded rectangle: Liquid Glass on macOS 26 and later, a blur of what is behind before.
    private static func makeBackground(around content: NSView, size: NSSize) -> NSView {
        let frame = NSRect(origin: .zero, size: size)
        let radius: CGFloat = 18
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
        blur.maskImage = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        blur.addSubview(content)
        return blur
    }
}

/// The pictures of the listed windows, in memory only while the panel is open (ADR-0044).
@MainActor
final class SwitcherPictures: ObservableObject {
    static let shared = SwitcherPictures()

    @Published private(set) var images: [UInt32: CGImage] = [:]
    /// Grows on every load and close: a picture of an older list is dropped.
    private var generation = 0

    func load(_ windows: [UInt32]) {
        forget()
        let asked = generation
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
            for window in content.windows where windows.contains(window.windowID) {
                let configuration = SCStreamConfiguration()
                let scale = min(1, 320 / max(window.frame.width, 1))
                configuration.width = max(1, Int(window.frame.width * scale))
                configuration.height = max(1, Int(window.frame.height * scale))
                configuration.showsCursor = false
                let filter = SCContentFilter(desktopIndependentWindow: window)
                guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
                      asked == generation else { continue }
                images[window.windowID] = image
            }
        }
    }

    func forget() {
        generation += 1
        if !images.isEmpty { images = [:] }
    }
}

/// Never key, never main, never activates Dexterity, ignores the mouse: the app in front stays in front.
private final class SwitcherPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The list of windows, or the one sentence that says why there is none to pick.
struct WindowSwitchView: View {
    let state: WindowSwitchPanelState
    /// The panel's size: a list longer than it scrolls, the selection kept in view.
    let maxSize: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A cell's content, and the padding the cell puts around it: the real cell is `content + 2 * padding` long.
    private static let cell: CGFloat = 148
    private static let columnCellPadding: CGFloat = 4
    private static let row: CGFloat = 36
    private static let rowContent: CGFloat = 260
    private static let rowCellPadding: CGFloat = 8
    private static let spacing: CGFloat = 4
    private static let edge: CGFloat = 10

    var body: some View {
        switch state {
        case .closed:
            EmptyView()
        case .needsAccessibility:
            message(WindowSwitchPanelState.accessibilityMessage, symbol: "lock.shield")
        case .cannotSwitchApps(let refusal, _):
            message(refusal.message, symbol: refusal == .accessibility ? "lock.shield" : "exclamationmark.triangle")
        case .open(let windows, let selected, let axis):
            if windows.isEmpty {
                message(state.accessibilityLabel, symbol: "macwindow")
            } else {
                list(windows, selected: selected, axis: axis)
            }
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
            WrapLayout(maxWidth: 320) {
                Text(verbatim: text)
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func list(_ windows: [WindowSwitchEntry], selected: Int, axis: SlideAxis) -> some View {
        // Forward is up or to the right, the way the fingers go: a vertical list has the front window at the bottom.
        let ordered = axis == .vertical ? Array(windows.enumerated().reversed()) : Array(windows.enumerated())
        ScrollViewReader { proxy in
            ScrollView(axis == .vertical ? .vertical : .horizontal, showsIndicators: false) {
                if axis == .vertical {
                    VStack(spacing: Self.spacing) { cells(ordered, selected: selected, axis: axis) }.padding(Self.edge)
                } else {
                    HStack(spacing: Self.spacing) { cells(ordered, selected: selected, axis: axis) }.padding(Self.edge)
                }
            }
            .onChange(of: selected) { _, new in
                if reduceMotion { proxy.scrollTo(new, anchor: .center) } else { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(new, anchor: .center) } }
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
        .frame(width: axis == .vertical
                   ? Self.rowContent + 2 * Self.rowCellPadding + 2 * Self.edge
                   : min(maxSize.width, CGFloat(WindowSwitchLayout.length(count: windows.count, cell: Double(Self.cell + 2 * Self.columnCellPadding),
                                                                          spacing: Double(Self.spacing), edge: Double(Self.edge)))),
               height: axis == .vertical
                   ? min(maxSize.height, CGFloat(WindowSwitchLayout.length(count: windows.count, cell: Double(Self.row),
                                                                           spacing: Double(Self.spacing), edge: Double(Self.edge))))
                   : 92 + 2 * Self.edge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: state.accessibilityLabel))
    }

    @ViewBuilder
    private func cells(_ ordered: [(offset: Int, element: WindowSwitchEntry)], selected: Int, axis: SlideAxis) -> some View {
        ForEach(ordered, id: \.offset) { index, entry in
            WindowCell(entry: entry, isSelected: index == selected, axis: axis, width: Self.cell, rowWidth: Self.rowContent,
                       rowHeight: Self.row, rowPadding: Self.rowCellPadding, animated: !reduceMotion)
                .id(index)
        }
    }
}

private struct WindowCell: View {
    let entry: WindowSwitchEntry
    let isSelected: Bool
    let axis: SlideAxis
    let width: CGFloat
    let rowWidth: CGFloat
    let rowHeight: CGFloat
    let rowPadding: CGFloat
    let animated: Bool
    @ObservedObject private var pictures = SwitcherPictures.shared

    private var icon: Image {
        if let image = NSRunningApplication(processIdentifier: entry.pid)?.icon { return Image(nsImage: image) }
        return Image(systemName: "macwindow")
    }

    var body: some View {
        Group {
            if axis == .vertical {
                HStack(spacing: 10) {
                    if let image = pictures.images[entry.windowNumber] {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().frame(width: 44, height: 30)
                    } else {
                        icon.resizable().frame(width: 24, height: 24)
                    }
                    label
                }
                .frame(width: rowWidth, height: rowHeight, alignment: .leading)
                .padding(.horizontal, rowPadding)
            } else {
                VStack(spacing: 6) {
                    if let image = pictures.images[entry.windowNumber] {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxWidth: width - 8)
                            .frame(height: 48)
                    } else {
                        icon.resizable().frame(width: 48, height: 48)
                    }
                    label.multilineTextAlignment(.center)
                }
                .frame(width: width, height: 92)
                .padding(.horizontal, 4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? Color.accentColor.opacity(0.85) : Color.clear))
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .animation(animated ? .easeOut(duration: 0.1) : nil, value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: entry.displayTitle))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The title, one line (two where the cell is a column), cut with an ellipsis; the app's name when there is none.
    private var label: some View {
        Text(verbatim: entry.displayTitle)
            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
            .lineLimit(axis == .vertical ? 1 : 2)
            .truncationMode(.tail)
    }
}
