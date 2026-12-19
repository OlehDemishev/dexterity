import SwiftUI
import DexterityCore

/// The trackpad as Dexterity sees it (#54): its proportions, the lines of the tap zones, the edge strips at
/// their real width, and the fingers with their size and a short trail. Every value comes from the core
/// (`TouchSurface`); this view only scales it. Colors are the system's, so light and dark both work.
struct TouchSurfaceView: View {
    let surface: TouchSurface
    let update: TouchVisualizerUpdate?
    let trail: TouchTrail

    var body: some View {
        Canvas { context, size in
            let bounds = TouchSurface.Rect(x: 8, y: 8, width: max(0, size.width - 16), height: max(0, size.height - 16))
            let fitted = surface.fitted(in: bounds)
            let rect = CGRect(x: fitted.x, y: fitted.y, width: fitted.width, height: fitted.height)
            guard rect.width > 0 else { return }
            let shape = RoundedRectangle(cornerRadius: min(16, rect.width * 0.04)).path(in: rect)
            context.fill(shape, with: .color(Color(nsColor: .controlBackgroundColor)))

            // Edge strips, at their width in millimetres when the device reports its size.
            context.drawLayer { layer in
                layer.clip(to: shape)
                for strip in surface.edgeStrips {
                    let r = viewRect(strip, in: fitted)
                    layer.fill(Path(r), with: .color(Color.accentColor.opacity(0.14)))
                }
            }

            // Tap zones: the upper and lower part, and the quarters.
            let dashed = StrokeStyle(lineWidth: 1, dash: [5, 4])
            for line in [surface.partLine, surface.quarterLine] {
                var path = Path()
                path.move(to: viewPoint(line.from, in: fitted))
                path.addLine(to: viewPoint(line.to, in: fitted))
                context.stroke(path, with: .color(.secondary.opacity(0.6)), style: dashed)
            }
            // Corner and edge zones of taps (#55), only when a rule uses them: dotted, finer than the parts.
            for line in surface.borderZoneLines {
                var path = Path()
                path.move(to: viewPoint(line.from, in: fitted))
                path.addLine(to: viewPoint(line.to, in: fitted))
                context.stroke(path, with: .color(.secondary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [1, 3]))
            }
            let labelInset = surface.edgeStrip * fitted.width + 6
            context.draw(Text(verbatim: TriggerCatalog.tapZoneTitle(.upper)).font(.caption2).foregroundStyle(.secondary),
                         at: CGPoint(x: rect.minX + labelInset, y: viewPoint(.init(x: 0, y: TapZone.splitY), in: fitted).y - 4),
                         anchor: .bottomLeading)
            context.draw(Text(verbatim: TriggerCatalog.tapZoneTitle(.lower)).font(.caption2).foregroundStyle(.secondary),
                         at: CGPoint(x: rect.minX + labelInset, y: viewPoint(.init(x: 0, y: TapZone.splitY), in: fitted).y + 4),
                         anchor: .topLeading)
            // The strip's real width, next to the left strip (millimetres as given, never converted to cm).
            if let mm = surface.edgeStripMM {
                let text = Measurement(value: mm.rounded(), unit: UnitLength.millimeters)
                    .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                            numberFormatStyle: .number.precision(.fractionLength(0))).locale(Loc.locale))
                context.draw(Text(verbatim: "← \(text)").font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: rect.minX + labelInset, y: rect.maxY - 6), anchor: .bottomLeading)
            }

            context.stroke(shape, with: .color(Color(nsColor: .separatorColor)), lineWidth: 1)

            // Trails, oldest faintest.
            for path in trail.paths.values where path.count > 1 {
                var line = Path()
                line.addLines(path.map { viewPoint($0, in: fitted) })
                context.stroke(line, with: .color(Color.accentColor.opacity(0.35)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }

            // The path of a drawn shape (ADR-0046): the line, a dot where it began.
            if let points = update?.shape?.points, points.count > 1 {
                var line = Path()
                line.addLines(points.map { viewPoint(surface.position(of: TouchPoint(id: 0, x: $0.x, y: $0.y)), in: fitted) })
                context.stroke(line, with: .color(Color.accentColor.opacity(0.9)),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                let start = viewPoint(surface.position(of: TouchPoint(id: 0, x: points[0].x, y: points[0].y)), in: fitted)
                context.fill(Path(ellipseIn: CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)), with: .color(.accentColor))
            }

            // Fingers, with their contact size.
            if let touches = update?.frame.touches {
                let palms = update?.palm?.ids ?? []
                for touch in touches {
                    let center = viewPoint(surface.position(of: touch), in: fitted)
                    let radius = surface.radius(of: touch) * fitted.width
                    let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                    if palms.contains(touch.id) {
                        // A palm (ADR-0047): left out of the gestures, so drawn apart: orange, hollow, dashed.
                        context.fill(circle, with: .color(Color.orange.opacity(0.18)))
                        context.stroke(circle, with: .color(.orange), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    } else {
                        context.fill(circle, with: .color(Color.accentColor.opacity(0.75)))
                        context.stroke(circle, with: .color(Color.accentColor), lineWidth: 1.5)
                    }
                }
            }
            if update == nil {
                context.draw(Text("Touch the trackpad.", comment: "Touch Visualizer: shown on the drawn trackpad before the first touch.")
                                .font(.title3).foregroundStyle(.secondary),
                             at: CGPoint(x: rect.midX, y: rect.midY))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Trackpad", comment: "Touch Visualizer: VoiceOver name of the drawn trackpad."))
        .accessibilityValue(fingersValue)
    }

    /// VoiceOver hears how many fingers are down, never where they are.
    private var fingersValue: Text {
        let count = update?.frame.touches.count ?? 0
        return count == 0
            ? Text("No fingers down", comment: "Touch Visualizer: VoiceOver value of the drawn trackpad.")
            : Text("\(count) fingers down", comment: "Touch Visualizer: VoiceOver value of the drawn trackpad. Plural.")
    }

    private func viewPoint(_ point: TouchSurface.Point, in rect: TouchSurface.Rect) -> CGPoint {
        let p = TouchSurface.viewPoint(point, in: rect)
        return CGPoint(x: p.x, y: p.y)
    }

    private func viewRect(_ r: TouchSurface.Rect, in rect: TouchSurface.Rect) -> CGRect {
        let topLeft = viewPoint(.init(x: r.x, y: r.y + r.height), in: rect)
        return CGRect(x: topLeft.x, y: topLeft.y, width: r.width * rect.width, height: r.height * rect.height)
    }
}
