import Foundation

/// An area picked on a grid over the display (ADR-0066 point 1). Kept with the rule.
public struct GridArea: Codable, Hashable, Sendable {
    public var columns, rows: Int
    /// The top left cell and the size, in cells.
    public var x, y, width, height: Int

    public static let sides = 1...12

    public init(columns: Int = 6, rows: Int = 4, x: Int = 0, y: Int = 0, width: Int = 3, height: Int = 4) {
        (self.columns, self.rows, self.x, self.y, self.width, self.height) = (columns, rows, x, y, width, height)
    }

    public var isValid: Bool {
        Self.sides.contains(columns) && Self.sides.contains(rows) && x >= 0 && y >= 0 && width >= 1 && height >= 1
            && x <= columns - width && y <= rows - height
    }

    /// The cells from one to the other, in any order, on a grid of this size.
    public func spanning(_ a: (column: Int, row: Int), _ b: (column: Int, row: Int)) -> GridArea {
        func clamp(_ value: Int, _ count: Int) -> Int { min(count - 1, max(0, value)) }
        let columnA = clamp(a.column, columns), columnB = clamp(b.column, columns)
        let rowA = clamp(a.row, rows), rowB = clamp(b.row, rows)
        return GridArea(columns: columns, rows: rows, x: min(columnA, columnB), y: min(rowA, rowB),
                        width: abs(columnA - columnB) + 1, height: abs(rowA - rowB) + 1)
    }

    private enum Key: String, CodingKey { case columns, rows, x, y, width, height }

    /// An area that does not fit its grid makes the rule unreadable, never a guess.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(columns: try c.decode(Int.self, forKey: .columns), rows: try c.decode(Int.self, forKey: .rows),
                  x: try c.decode(Int.self, forKey: .x), y: try c.decode(Int.self, forKey: .y),
                  width: try c.decode(Int.self, forKey: .width), height: try c.decode(Int.self, forKey: .height))
        guard isValid else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "An area outside its grid"))
        }
    }
}

/// How the module "Windows" places windows: its option `windows` in modules/windows.json.
public struct WindowSettings: Codable, Hashable, Sendable {
    public static let optionKey = "windows"
    public static let gaps = 0...32

    /// A window dragged to an edge or a corner takes that place.
    public var edges: Bool
    /// An area of one's own for an edge instead of its usual place, by the usual place's name (`edgesWithAreas`).
    public var edgeAreas: [String: GridArea]
    public static let edgesWithAreas: [SnapPosition] = [.leftHalf, .rightHalf, .maximize]
    /// The shortcut of the switcher of windows, and whether it shows only the front app's.
    public var switcher: SwitcherShortcut
    public var switcherFrontApp: Bool
    /// The switcher shows each window's picture. Needs Screen Recording.
    public var switcherPictures: Bool
    /// A click on a green button fills the screen instead of going full screen.
    public var greenFills: Bool
    /// A click on the Dock icon of the app in front minimizes its front window (ADR-0066 point 7).
    public var dockMinimizes: Bool
    /// Pictures of an app's windows when the pointer rests on its Dock icon. Needs Screen Recording.
    public var dockPreviews: Bool
    /// Points between windows and at the edges.
    public var gap: Int
    /// The same half again goes on to a third and to two thirds.
    public var cycle: Bool

    /// The keys held to move or resize a window by dragging anywhere in it. None: off.
    public var drag: Set<KeyModifier>

    public init(gap: Int = 0, cycle: Bool = false, drag: Set<KeyModifier> = [], edges: Bool = false,
                switcher: SwitcherShortcut = .off, switcherFrontApp: Bool = false, greenFills: Bool = false, dockMinimizes: Bool = false,
                dockPreviews: Bool = false, edgeAreas: [String: GridArea] = [:], switcherPictures: Bool = false) {
        self.switcherPictures = switcherPictures
        self.edgeAreas = edgeAreas
        self.dockPreviews = dockPreviews
        self.dockMinimizes = dockMinimizes
        self.greenFills = greenFills
        self.switcher = switcher
        self.switcherFrontApp = switcherFrontApp
        self.drag = drag
        self.edges = edges
        self.gap = min(Self.gaps.upperBound, max(Self.gaps.lowerBound, gap))
        self.cycle = cycle
    }

    private enum Key: String, CodingKey { case gap, cycle, drag, edges, switcher, switcherFrontApp, greenFills, dockMinimizes, dockPreviews, edgeAreas, switcherPictures }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(gap: (try? c.decodeIfPresent(Int.self, forKey: .gap)) ?? 0,
                  cycle: (try? c.decodeIfPresent(Bool.self, forKey: .cycle)) ?? false,
                  drag: Set((try? c.decodeIfPresent([KeyModifier].self, forKey: .drag)) ?? []),
                  edges: (try? c.decodeIfPresent(Bool.self, forKey: .edges)) ?? false,
                  switcher: (try? c.decodeIfPresent(SwitcherShortcut.self, forKey: .switcher)) ?? .off,
                  switcherFrontApp: (try? c.decodeIfPresent(Bool.self, forKey: .switcherFrontApp)) ?? false,
                  greenFills: (try? c.decodeIfPresent(Bool.self, forKey: .greenFills)) ?? false,
                  dockMinimizes: (try? c.decodeIfPresent(Bool.self, forKey: .dockMinimizes)) ?? false,
                  dockPreviews: (try? c.decodeIfPresent(Bool.self, forKey: .dockPreviews)) ?? false,
                  edgeAreas: (try? c.decodeIfPresent([String: GridArea].self, forKey: .edgeAreas)) ?? [:],
                  switcherPictures: (try? c.decodeIfPresent(Bool.self, forKey: .switcherPictures)) ?? false)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(gap, forKey: .gap)
        try c.encode(cycle, forKey: .cycle)
        if edges { try c.encode(edges, forKey: .edges) }
        if switcher != .off { try c.encode(switcher, forKey: .switcher) }
        if greenFills { try c.encode(greenFills, forKey: .greenFills) }
        if dockMinimizes { try c.encode(dockMinimizes, forKey: .dockMinimizes) }
        if dockPreviews { try c.encode(dockPreviews, forKey: .dockPreviews) }
        if switcherPictures { try c.encode(switcherPictures, forKey: .switcherPictures) }
        if !edgeAreas.isEmpty { try c.encode(edgeAreas, forKey: .edgeAreas) }
        if switcherFrontApp { try c.encode(switcherFrontApp, forKey: .switcherFrontApp) }
        if !drag.isEmpty { try c.encode(drag.sorted(), forKey: .drag) }
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(WindowSettings.self, from: Data($0.utf8)) }
            ?? WindowSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        if self == WindowSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        settings.options[Self.optionKey] = (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }
}
