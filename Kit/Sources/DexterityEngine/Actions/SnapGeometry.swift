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
    /// (nil if it could not be read). Nil if there is no display at all.
    static func targetFrame(for position: SnapPosition, window: CGRect?, displays: Displays) -> CGRect? {
        guard let screen = screen(containing: window, displays: displays) ?? displays.main else { return nil }
        let visible = axRect(fromCocoa: screen.visibleFrame, primaryHeight: displays.primaryHeight)
        return target(for: position, in: visible, current: window)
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
        case .center:
            let size = current?.size ?? CGSize(width: v.width * 0.6, height: v.height * 0.6)
            let width = min(size.width, v.width)
            let height = min(size.height, v.height)
            return CGRect(x: v.midX - width / 2, y: v.midY - height / 2, width: width, height: height)
        }
    }
}
