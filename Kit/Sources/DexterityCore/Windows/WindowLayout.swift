import Foundation

/// Where windows were, to put them back (ADR-0066 point 5). Kept: the app, the window's place among that app's windows, the
/// display (by size and position, no serial number) and the area on it. Never a title.
public struct WindowLayout: Codable, Hashable, Sendable {
    public static let optionKey = "windowLayouts"
    public static let most = 12
    public static let mostWindows = 200

    public struct Window: Codable, Hashable, Sendable {
        public var app: String
        /// 0 for the app's front window at the time, 1 for the next.
        public var order: Int
        /// The display's frame.
        public var display: CGRect
        /// The window on the display's visible part, in fractions of it.
        public var area: CGRect

        public init(app: String, order: Int, display: CGRect, area: CGRect) {
            (self.app, self.order, self.display, self.area) = (app, order, display, area)
        }
    }

    public var name: String
    /// Put back when exactly these displays are connected again.
    public var automatic: Bool
    /// Apps of the layout that are not running are opened when it is put back. Nil: not (also in layouts saved before).
    public var opens: Bool?
    public var windows: [Window]

    public init(name: String, automatic: Bool = false, windows: [Window]) {
        (self.name, self.automatic, self.windows) = (name, automatic, windows)
    }

    public static func cleaned(_ name: String) -> String {
        String(name.filter { !$0.isNewline }.trimmingCharacters(in: .whitespaces).prefix(40))
    }

    /// A display: its frame and the part without menu bar and Dock, both with y growing downwards.
    public struct Display: Hashable, Sendable {
        public var frame, visible: CGRect

        public init(frame: CGRect, visible: CGRect) {
            (self.frame, self.visible) = (frame, visible)
        }
    }

    /// The layout of `windows`, front to back.
    public static func capture(name: String, windows: [(app: String, frame: CGRect)], displays: [Display]) -> WindowLayout {
        var seen: [String: Int] = [:]
        var kept: [Window] = []
        for window in windows.prefix(mostWindows) {
            let order = seen[window.app, default: 0]
            seen[window.app] = order + 1
            let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
            guard let display = displays.first(where: { $0.frame.contains(center) }) ?? displays.first,
                  display.visible.width > 0, display.visible.height > 0 else { continue }
            let visible = display.visible
            kept.append(Window(app: window.app, order: order, display: display.frame,
                               area: CGRect(x: (window.frame.minX - visible.minX) / visible.width,
                                            y: (window.frame.minY - visible.minY) / visible.height,
                                            width: window.frame.width / visible.width, height: window.frame.height / visible.height)))
        }
        return WindowLayout(name: name, windows: kept)
    }

    /// The layout's apps with no window among `open`, each once.
    public func missingApps(from open: [String]) -> [String] {
        var seen = Set(open)
        return windows.map(\.app).filter { seen.insert($0).inserted }
    }

    /// Where each of the open windows (front to back) goes; a window the layout does not know is left out. A display that
    /// is gone is stood in for by one of its size, else by the first.
    public func placements(for open: [String], displays: [Display]) -> [(window: Int, frame: CGRect)] {
        var seen: [String: Int] = [:]
        var result: [(Int, CGRect)] = []
        for (index, app) in open.enumerated() {
            let order = seen[app, default: 0]
            seen[app] = order + 1
            guard let saved = windows.first(where: { $0.app == app && $0.order == order }),
                  let display = displays.first(where: { $0.frame == saved.display })
                    ?? displays.first(where: { $0.frame.size == saved.display.size }) ?? displays.first else { continue }
            let visible = display.visible
            result.append((index, CGRect(x: visible.minX + saved.area.minX * visible.width,
                                         y: visible.minY + saved.area.minY * visible.height,
                                         width: saved.area.width * visible.width, height: saved.area.height * visible.height)))
        }
        return result
    }

    /// Whether the displays it was saved with are exactly the ones connected.
    public func matches(_ displays: [Display]) -> Bool {
        !windows.isEmpty && Set(windows.map(\.display)).isSubset(of: Set(displays.map(\.frame)))
            && Set(windows.map(\.display)).count == displays.count
    }

    public static func read(settings: ModuleSettings) -> [WindowLayout] {
        guard let text = settings.options[optionKey] else { return [] }
        return (try? JSONDecoder().decode([WindowLayout].self, from: Data(text.utf8))) ?? []
    }

    public static func write(_ layouts: [WindowLayout], into settings: inout ModuleSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        settings.options[optionKey] = layouts.isEmpty ? nil : (try? encoder.encode(layouts)).map { String(decoding: $0, as: UTF8.self) }
    }
}
