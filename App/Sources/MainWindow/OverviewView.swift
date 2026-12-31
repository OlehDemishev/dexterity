import AppKit
import SwiftUI
import DexterityCore

/// The section Overview of the main window (#180, ADR-0064): what needs attention, then a tile for every feature.
struct OverviewSection: View {
    @ObservedObject var overview: OverviewModel
    @EnvironmentObject var model: AppModel

    static var spacing: CGFloat { Look.spacing }
    static let padding = Look.pageMargin
    /// The narrowest a tile may be.
    static let tileWidth: CGFloat = 300

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - 2 * Self.padding)
            let height = geometry.size.height
            ScrollView {
                VStack(alignment: .leading, spacing: Self.spacing) {
                    OverviewHead()
                    OverviewAttention()
                    OverviewGrid(overview: overview, columns: Self.columns(width))
                        .frame(maxHeight: .infinity)
                }
                .padding(.horizontal, Self.padding)
                .padding(.vertical, 20)
                // As high as the window at least: the rows share what is left.
                .frame(minHeight: height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .top) { Color.clear.frame(height: 20).background(WindowDragArea()) }
        .background(WindowVisibility(sees: OverviewPresence.open) { overview.setOpen($0) })
        .background(WindowVisibility(sees: OverviewPresence.watched(appActive: { NSApp.isActive })) { overview.setWatched($0) })
    }

    /// Three at the default size, two at the smallest, four when very wide.
    static func columns(_ width: CGFloat) -> Int {
        max(2, min(4, Int((width + spacing) / (tileWidth + spacing))))
    }
}

/// When the Overview is on screen and when somebody can see it. Pure but for the window asked.
enum OverviewPresence {
    static func open(_ window: NSWindow) -> Bool { window.isVisible && !window.isMiniaturized }

    static func watched(appActive: @escaping () -> Bool) -> (NSWindow) -> Bool {
        { window in open(window) && window.occlusionState.contains(.visible) && appActive() }
    }
}

/// Title, Pause and the last thing recognized. It is not in the trackpad's tile: it may be a key.
private struct OverviewHead: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Overview", comment: "Section of the main window: a tile for every feature.")
                    .font(Look.titleFont)
                    .foregroundStyle(Look.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                pause
            }
            Text("Last recognized: \(model.status.lastEvent)", comment: "Overview, under the title: the last gesture or key that Dexterity recognized.")
                .font(Look.noteFont)
                .foregroundStyle(Look.quiet)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var pause: some View {
        let paused = model.status.paused
        return Button {
            model.setPaused(!paused)
        } label: {
            Label {
                if paused { AttentionContent.resumeText } else { Text("Pause") }
            } icon: {
                Image(systemName: paused ? "play.fill" : "pause.fill").accessibilityHidden(true)
            }
        }
        .buttonStyle(LookButtonStyle(kind: paused ? .prominent : .plain))
        // VoiceOver reads a switch with its state, as in the menu.
        .accessibilityRepresentation {
            Toggle("Pause", isOn: Binding(get: { model.status.paused }, set: { model.setPaused($0) }))
        }
    }
}

/// One row above the tiles.
enum OverviewNotice: Hashable {
    case paused
    case warning(MenuWarning)
    case update

    /// Paused, then the warnings of the menu (the one list), then an update that waits. A refused Keep Awake is said in its tile.
    static func list(paused: Bool, warnings: [MenuWarning], updateWaiting: Bool) -> [OverviewNotice] {
        var list: [OverviewNotice] = paused ? [.paused] : []
        list += warnings.filter { $0 != .keepAwakeRefused }.map(OverviewNotice.warning)
        if updateWaiting { list.append(.update) }
        return list
    }
}

struct OverviewAttention: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let notices = OverviewNotice.list(paused: model.status.paused, warnings: MenuWarning.list(model: model, updater: updater),
                                          updateWaiting: updater.updateWaiting)
        if !notices.isEmpty {
            VStack(spacing: 8) {
                ForEach(notices, id: \.self) { row($0) }
            }
        }
    }

    @ViewBuilder private func row(_ notice: OverviewNotice) -> some View {
        switch notice {
        case .paused:
            NoticeRow(symbol: "pause.circle.fill", text: AttentionContent.pausedText) {
                Button { model.setPaused(false) } label: { AttentionContent.resumeText }
                    .buttonStyle(LookButtonStyle())
            }
        case .update:
            NoticeRow(symbol: "arrow.down.circle.fill", text: AttentionContent.updateText) {
                Button { updater.checkForUpdates() } label: { AttentionContent.installText }
                    .buttonStyle(LookButtonStyle())
                    .disabled(!updater.canCheckForUpdates)
            }
        case .warning(let warning):
            if let content = warning.content(model: model), let text = content.sentence ?? content.overview {
                NoticeRow(symbol: content.symbol, text: text) {
                    if let link = content.link {
                        Button { link.follow { openWindow.front($0) } } label: { link.title }
                            .buttonStyle(LookButtonStyle())
                    } else if let dismiss = content.dismiss {
                        Button(action: dismiss) { Image(systemName: "xmark") }
                            .buttonStyle(LookButtonStyle(square: true))
                            .help(Text("Dismiss"))
                            .accessibilityLabel(Text("Dismiss"))
                    }
                }
                .help(Text(verbatim: content.help ?? ""))
            }
        }
    }
}

private struct NoticeRow<Trailing: View>: View {
    let symbol: String
    let text: Text
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).accessibilityHidden(true)
            text
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .font(.system(size: 13))
        .foregroundStyle(Look.warningText)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 46)
        .lookWarningBox(radius: 10)
    }
}

/// The tiles, the trackpad's first and the largest; the rows share the window's height.
private struct OverviewGrid: View {
    @ObservedObject var overview: OverviewModel
    let columns: Int
    @EnvironmentObject var model: AppModel

    var body: some View {
        // One grid with hairlines, where the style says so: the lines are the ground between the tiles.
        let grid = Look.style.tileGrid
        let radius: CGFloat = grid ? 10 : 0
        TileGrid(columns: columns, spacing: grid ? 1 : OverviewSection.spacing) {
            ForEach(OverviewTile.list(modules: model.modules)) { tile in
                OverviewTileView(tile: tile, overview: overview)
                    .layoutValue(key: TileSize.self, value: tile.size)
            }
        }
        .padding(grid ? 1 : 0)
        .background(grid ? Look.line : Color.clear)
        .clipShape(TileClip(radius: radius, grid: grid))
    }
}

private struct TileSize: LayoutValueKey {
    static let defaultValue = OverviewTile.Size.ordinary
}

/// Rows of tiles; the large one is two columns wide, and the last row's tiles share what is left of the width. Rows are as high
/// as their highest tile needs and share the height that is left: the large tile's row most, the strips' row least.
private struct TileGrid: Layout {
    var columns: Int
    var spacing: CGFloat

    private struct Row {
        var items: [Int] = []
        var spans: [Int] = []
        var height: CGFloat = 0
        var sizes: [OverviewTile.Size] = []

        var weight: CGFloat { sizes.contains(.large) ? 2 : sizes.allSatisfy { $0 == .strip } ? 0.25 : 1 }
        var floor: CGFloat { sizes.contains(.large) ? 196 : 0 }
    }

    private func rows(_ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for (index, view) in subviews.enumerated() {
            let size = view[TileSize.self]
            let span = size == .large ? min(2, columns) : 1
            if rows[rows.count - 1].spans.reduce(0, +) + span > columns { rows.append(Row()) }
            rows[rows.count - 1].items.append(index)
            rows[rows.count - 1].spans.append(span)
            rows[rows.count - 1].sizes.append(size)
        }
        return rows.filter { !$0.items.isEmpty }
    }

    private func widths(_ row: Row, width: CGFloat) -> [CGFloat] {
        // A short last row is stretched: no empty corner.
        let total = max(1, row.spans.reduce(0, +))
        let unit = (width - CGFloat(total - 1) * spacing) / CGFloat(total)
        return row.spans.map { max(0, (unit * CGFloat($0) + spacing * CGFloat($0 - 1)).rounded(.down)) }
    }

    private func measured(_ subviews: Subviews, width: CGFloat) -> [Row] {
        rows(subviews).map { row in
            var row = row
            let ideal = zip(row.items, widths(row, width: width)).map { item, width in
                subviews[item].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            }
            row.height = max(ideal.max() ?? 0, row.floor)
            return row
        }
    }

    private func height(_ rows: [Row]) -> CGFloat {
        rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 600
        let needed = height(measured(subviews, width: width))
        let offered = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        return CGSize(width: width, height: max(needed, offered))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = measured(subviews, width: bounds.width)
        let extra = max(0, bounds.height - height(rows))
        let weights = rows.reduce(0) { $0 + $1.weight }
        var y = bounds.minY
        for row in rows {
            let height = row.height + (weights > 0 ? extra * row.weight / weights : 0)
            var x = bounds.minX
            for (item, width) in zip(row.items, widths(row, width: bounds.width)) {
                subviews[item].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                     proposal: ProposedViewSize(width: width, height: height))
                x += width + spacing
            }
            y += height + spacing
        }
    }
}

/// The corners of the one grid; else nothing is cut off, the tiles' shadows included.
private struct TileClip: Shape {
    let radius: CGFloat
    let grid: Bool

    func path(in rect: CGRect) -> Path {
        grid ? Path(roundedRect: rect, cornerRadius: radius) : Path(rect.insetBy(dx: -40, dy: -40))
    }
}
