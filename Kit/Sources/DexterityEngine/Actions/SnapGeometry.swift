import CoreGraphics
import DexterityCore

/// Where a snapped window goes. Pure: no AppKit, no Accessibility, so every case is unit-tested.
///
/// Coordinate systems:
/// - AX: origin at the TOP-left of the primary screen, Y grows down;
/// - Cocoa (NSScreen): origin at the BOTTOM-left of the primary screen, Y grows up.
enum SnapGeometry {
    /// One display, in Cocoa coordinates, as NSScreen reports it.
    struct Screen: Equatable {
        var frame: CGRect
        /// The frame without the menu bar and the Dock.
        var visibleFrame: CGRect
    }

    /// The displays, read on main. `screens[0]` is the primary screen (the one with the menu bar), as in
    /// `NSScreen.screens`; `main` is `NSScreen.main`, the fallback when the window is on no display.
    struct Displays: Equatable {
        var screens: [Screen]
        var main: Screen?

        var primaryHeight: CGFloat { screens.first?.frame.height ?? 0 }
    }

    /// The frame for `position`, in AX coordinates, for a window whose current AX frame is `window`
    /// (nil if it could not be read). Nil if there is no display at all, for a move to another display
    /// without a second one or an unread window, and for `restore` (that is `WindowMemory`'s).
    static func targetFrame(for position: SnapPosition, window: CGRect?, displays: Displays,
                            settings: WindowSettings = WindowSettings()) -> CGRect? {
        guard let screen = screen(containing: window, displays: displays) ?? displays.main else { return nil }
        let visible = axRect(fromCocoa: screen.visibleFrame, primaryHeight: displays.primaryHeight)
        if position == .nextDisplay || position == .previousDisplay {
            // Left to right, then as macOS stacks them: the same order whatever NSScreen lists first.
            let ordered = displays.screens.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
            guard let window, ordered.count > 1, let index = ordered.firstIndex(of: screen) else { return nil }
            let step = position == .nextDisplay ? 1 : ordered.count - 1
            let other = axRect(fromCocoa: ordered[(index + step) % ordered.count].visibleFrame, primaryHeight: displays.primaryHeight)
            return moved(window, from: visible, to: other)
        }
        if position == .restore { return nil }
        let gap = CGFloat(settings.gap)
        func placed(_ position: SnapPosition) -> CGRect {
            let frame = target(for: position, in: visible, current: window)
            return position == .center ? frame : spaced(frame, in: visible, gap: gap)
        }
        // The same half again: the next width of that side.
        if settings.cycle, let window, let row = cycles.first(where: { $0.first == position }),
           let at = row.firstIndex(where: { close(window, placed($0)) }) {
            return placed(row[(at + 1) % row.count])
        }
        return placed(position)
    }

    /// The area of a grid over the display the window is on.
    static func targetFrame(for area: GridArea, window: CGRect?, displays: Displays,
                            settings: WindowSettings = WindowSettings()) -> CGRect? {
        guard area.isValid, let screen = screen(containing: window, displays: displays) ?? displays.main else { return nil }
        let visible = axRect(fromCocoa: screen.visibleFrame, primaryHeight: displays.primaryHeight)
        let cell = CGSize(width: visible.width / CGFloat(area.columns), height: visible.height / CGFloat(area.rows))
        let frame = CGRect(x: visible.minX + cell.width * CGFloat(area.x), y: visible.minY + cell.height * CGFloat(area.y),
                           width: cell.width * CGFloat(area.width), height: cell.height * CGFloat(area.height))
        return spaced(frame, in: visible, gap: CGFloat(settings.gap))
    }

    private static let cycles: [[SnapPosition]] = [[.leftHalf, .leftThird, .leftTwoThirds], [.rightHalf, .rightThird, .rightTwoThirds]]

    /// Apps round sizes, some by more than a point.
    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 8 && abs(a.minY - b.minY) < 8 && abs(a.width - b.width) < 8 && abs(a.height - b.height) < 8
    }

    /// The whole gap at an edge of the display, half of it towards a neighbour.
    static func spaced(_ frame: CGRect, in visible: CGRect, gap: CGFloat) -> CGRect {
        guard gap > 0 else { return frame }
        func inset(_ edge: CGFloat, _ outer: CGFloat) -> CGFloat { abs(edge - outer) < 1 ? gap : gap / 2 }
        let left = inset(frame.minX, visible.minX), right = inset(frame.maxX, visible.maxX)
        let top = inset(frame.minY, visible.minY), bottom = inset(frame.maxY, visible.maxY)
        guard frame.width > left + right, frame.height > top + bottom else { return frame }
        return CGRect(x: frame.minX + left, y: frame.minY + top, width: frame.width - left - right,
                      height: frame.height - top - bottom)
    }

    /// The same place and share of another display.
    static func moved(_ window: CGRect, from: CGRect, to: CGRect) -> CGRect {
        guard from.width > 0, from.height > 0 else { return to }
        let width = min(window.width * to.width / from.width, to.width)
        let height = min(window.height * to.height / from.height, to.height)
        let x = to.minX + (window.minX - from.minX) * to.width / from.width
        let y = to.minY + (window.minY - from.minY) * to.height / from.height
        return CGRect(x: min(max(x, to.minX), to.maxX - width), y: min(max(y, to.minY), to.maxY - height),
                      width: width, height: height)
    }

    /// The display under the window's centre.
    static func screen(containing axFrame: CGRect?, displays: Displays) -> Screen? {
        guard let axFrame else { return nil }
        let center = CGPoint(x: axFrame.midX, y: displays.primaryHeight - axFrame.midY)
        return displays.screens.first { $0.frame.contains(center) }
    }

    /// Cocoa → AX. The flip is its own inverse, so it also converts AX → Cocoa.
    static func axRect(fromCocoa rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The frame for `position` inside the visible frame `v` (AX coordinates).
    static func target(for position: SnapPosition, in v: CGRect, current: CGRect?) -> CGRect {
        let halfW = v.width / 2
        let halfH = v.height / 2
        let third = v.width / 3
        func thirds(_ column: Int, _ count: Int = 1, top: CGFloat? = nil) -> CGRect {
            CGRect(x: v.minX + third * CGFloat(column), y: v.minY + (top ?? 0), width: third * CGFloat(count),
                   height: top == nil ? v.height : halfH)
        }
        switch position {
        case .leftHalf: return CGRect(x: v.minX, y: v.minY, width: halfW, height: v.height)
        case .rightHalf: return CGRect(x: v.minX + halfW, y: v.minY, width: halfW, height: v.height)
        case .topHalf: return CGRect(x: v.minX, y: v.minY, width: v.width, height: halfH)
        case .bottomHalf: return CGRect(x: v.minX, y: v.minY + halfH, width: v.width, height: halfH)
        case .topLeft: return CGRect(x: v.minX, y: v.minY, width: halfW, height: halfH)
        case .topRight: return CGRect(x: v.minX + halfW, y: v.minY, width: halfW, height: halfH)
        case .bottomLeft: return CGRect(x: v.minX, y: v.minY + halfH, width: halfW, height: halfH)
        case .bottomRight: return CGRect(x: v.minX + halfW, y: v.minY + halfH, width: halfW, height: halfH)
        case .maximize: return v
        case .leftThird: return thirds(0)
        case .centerThird: return thirds(1)
        case .rightThird: return thirds(2)
        case .leftTwoThirds: return thirds(0, 2)
        case .rightTwoThirds: return thirds(1, 2)
        case .topLeftSixth: return thirds(0, top: 0)
        case .topCenterSixth: return thirds(1, top: 0)
        case .topRightSixth: return thirds(2, top: 0)
        case .bottomLeftSixth: return thirds(0, top: halfH)
        case .bottomCenterSixth: return thirds(1, top: halfH)
        case .bottomRightSixth: return thirds(2, top: halfH)
        // Both need more than one display's frame: `targetFrame` answers them.
        case .nextDisplay, .previousDisplay, .restore: return current ?? v
        case .center:
            let size = current?.size ?? CGSize(width: v.width * 0.6, height: v.height * 0.6)
            let width = min(size.width, v.width)
            let height = min(size.height, v.height)
            return CGRect(x: v.midX - width / 2, y: v.midY - height / 2, width: width, height: height)
        }
    }
}

/// Where windows were before Dexterity moved them (ADR-0066 point 1). In memory only; the oldest is forgotten over the limit,
/// so closed windows do not pile up.
struct WindowMemory<Window: Equatable> {
    struct Entry: Equatable {
        var window: Window
        var before: CGRect
        var placed: CGRect
    }
    static var limit: Int { 100 }
    private(set) var entries: [Entry] = []

    /// A window moved from `current` to `placed`. While it still is where Dexterity put it, the older place stays.
    mutating func moved(_ window: Window, from current: CGRect, to placed: CGRect) {
        let old = entries.firstIndex { $0.window == window }.map { entries.remove(at: $0) }
        let untouched = old.map { abs($0.placed.minX - current.minX) < 2 && abs($0.placed.minY - current.minY) < 2 &&
            abs($0.placed.width - current.width) < 2 && abs($0.placed.height - current.height) < 2 } ?? false
        entries.append(Entry(window: window, before: untouched ? old!.before : current, placed: placed))
        if entries.count > Self.limit { entries.removeFirst() }
    }

    /// The place to go back to, once.
    mutating func take(_ window: Window) -> CGRect? {
        entries.firstIndex { $0.window == window }.map { entries.remove(at: $0).before }
    }
}
