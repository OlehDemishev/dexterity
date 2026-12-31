import Foundation

/// Where the menus of the list stand in the panel (#113, ADR-0057 point 5): columns of lines of one height; if there is too much
/// for the screen, whole menus are left out and counted. Pure.
public struct MenuColumns: Equatable, Sendable {
    public enum Line: Equatable, Sendable {
        /// The empty line before a menu that does not start a column.
        case gap
        case title(menu: Int)
        case row(menu: Int, row: Int)
    }

    public var columns: [[Line]]
    /// Menus left out for lack of room.
    public var missing: Int

    /// Lines a column has when there is room to spread out: the panel then grows sideways first.
    static let comfortableLines = 24

    /// `rowCounts`: how many rows each menu has. `lines`: the most lines a column can hold; `maxColumns`: the most columns.
    public static func pack(rowCounts: [Int], lines: Int, maxColumns: Int) -> MenuColumns {
        let lines = max(lines, 2), maxColumns = max(maxColumns, 1)
        var chosen: [Int] = []
        var missing = 0
        for (menu, count) in rowCounts.enumerated() where count > 0 {
            if flow(chosen + [menu], rowCounts, lines).count <= maxColumns {
                chosen.append(menu)
            } else {
                missing += 1
            }
        }
        guard !chosen.isEmpty else { return MenuColumns(columns: [], missing: missing) }
        // As many columns as comfort asks for, then as low as they can be.
        let total = chosen.reduce(chosen.count - 1) { $0 + rowCounts[$1] + 1 }
        let comfortable = min(lines, comfortableLines)
        let wanted = min(maxColumns, (total + comfortable - 1) / comfortable)
        // The total counts gaps that a new column makes unnecessary, so it can ask for more than there is.
        var height = min(lines, max(2, (total + wanted - 1) / wanted))
        while height < lines, flow(chosen, rowCounts, height).count > wanted { height += 1 }
        var columns = flow(chosen, rowCounts, height)
        if columns.count > maxColumns { columns = flow(chosen, rowCounts, lines) }
        return MenuColumns(columns: columns, missing: missing)
    }

    /// The menus one after the other; a title is never the last line of a column.
    private static func flow(_ menus: [Int], _ rowCounts: [Int], _ lines: Int) -> [[Line]] {
        var columns: [[Line]] = []
        var column: [Line] = []
        func turn() {
            if !column.isEmpty { columns.append(column) }
            column = []
        }
        for menu in menus {
            let gap = column.isEmpty ? 0 : 1
            if column.count + gap + 2 > lines { turn() }
            if !column.isEmpty { column.append(.gap) }
            column.append(.title(menu: menu))
            for row in 0..<rowCounts[menu] {
                if column.count >= lines { turn() }
                column.append(.row(menu: menu, row: row))
            }
        }
        turn()
        return columns
    }
}
