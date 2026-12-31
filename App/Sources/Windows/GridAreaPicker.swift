import SwiftUI
import DexterityCore

/// An area of the screen, dragged over a grid (ADR-0066 point 1).
struct GridAreaPicker: View {
    let area: GridArea
    let change: (GridArea) -> Void

    private static let size = CGSize(width: 192, height: 120)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let cell = CGSize(width: size.width / CGFloat(area.columns), height: size.height / CGFloat(area.rows))
                for column in 0..<area.columns {
                    for row in 0..<area.rows {
                        let inside = (area.x..<area.x + area.width).contains(column) && (area.y..<area.y + area.height).contains(row)
                        let rect = CGRect(x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height,
                                          width: cell.width, height: cell.height).insetBy(dx: 1, dy: 1)
                        context.fill(Path(roundedRect: rect, cornerRadius: 2),
                                     with: .color(inside ? Color.accentColor : Color.primary.opacity(0.1)))
                    }
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                change(area.spanning(cell(at: drag.startLocation), cell(at: drag.location)))
            })
            .accessibilityHidden(true)
            HStack(spacing: 12) {
                stepper(Text("Columns: \(area.columns)", comment: "Editor of a window area: how many columns the grid has."), area.columns) {
                    var next = area
                    next.columns = $0
                    next.width = min(next.width, $0)
                    next.x = min(next.x, $0 - next.width)
                    change(next)
                }
                stepper(Text("Rows: \(area.rows)", comment: "Editor of a window area: how many rows the grid has."), area.rows) {
                    var next = area
                    next.rows = $0
                    next.height = min(next.height, $0)
                    next.y = min(next.y, $0 - next.height)
                    change(next)
                }
            }
        }
    }

    private func cell(at point: CGPoint) -> (column: Int, row: Int) {
        (Int(point.x / Self.size.width * CGFloat(area.columns)), Int(point.y / Self.size.height * CGFloat(area.rows)))
    }

    private func stepper(_ label: Text, _ value: Int, set: @escaping (Int) -> Void) -> some View {
        Stepper(value: Binding(get: { value }, set: set), in: GridArea.sides) { label }
            .fixedSize()
    }
}
