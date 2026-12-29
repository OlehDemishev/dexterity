import SwiftUI
import DexterityCore

/// The small trackpad beside a gesture (#180): fingers, the zone or edge, arrows, a shape. What is where is `TriggerPicture`.
/// Decoration: the trigger's title beside it says the same to VoiceOver.
struct TrackpadPictureView: View {
    static let width: CGFloat = 172

    let picture: TriggerPicture
    let surface: TouchSurface
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            let pad = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2)
            let outline = Path(roundedRect: pad, cornerRadius: 12)
            context.fill(outline, with: .color(Look.field))
            let inner = pad.insetBy(dx: 4, dy: 4)
            func place(_ point: TouchSurface.Point) -> CGPoint {
                CGPoint(x: inner.minX + point.x * inner.width, y: inner.minY + (1 - point.y) * inner.height)
            }
            if let zone = picture.zone {
                let area = CGRect(x: inner.minX + zone.x * inner.width, y: inner.minY + (1 - zone.y - zone.height) * inner.height,
                                  width: zone.width * inner.width, height: zone.height * inner.height)
                var clipped = context
                clipped.clip(to: Path(roundedRect: inner, cornerRadius: 9))
                clipped.fill(Path(area), with: .color(Look.accentFill.opacity(0.42)))
            }
            drawPath(context, place)
            for arrow in picture.arrows { draw(arrow, context, place) }
            if let arc = picture.arc { draw(arc, context, place, width: inner.width) }
            let radius = size.width * 0.039
            for point in picture.resting { dot(context, place(point), radius, Look.quiet, ringed: false) }
            for point in picture.fingers { dot(context, place(point), radius, Look.dot, ringed: picture.ringed) }
            context.stroke(outline, with: .color(contrast == .increased ? Look.text : Look.strongLine), lineWidth: 1)
        }
        .frame(width: Self.width, height: Self.width / surface.aspectRatio)
        .accessibilityHidden(true)
    }

    private func dot(_ context: GraphicsContext, _ centre: CGPoint, _ radius: CGFloat, _ color: Color, ringed: Bool) {
        context.fill(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)),
                     with: .color(color))
        guard ringed else { return }
        let ring = radius + 3
        context.stroke(Path(ellipseIn: CGRect(x: centre.x - ring, y: centre.y - ring, width: 2 * ring, height: 2 * ring)),
                       with: .color(color.opacity(0.7)), lineWidth: 1.2)
    }

    private func drawPath(_ context: GraphicsContext, _ place: (TouchSurface.Point) -> CGPoint) {
        guard picture.path.count > 1 else { return }
        var line = Path()
        line.addLines(picture.path.map(place))
        context.stroke(line, with: .color(Look.accentText), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        dot(context, place(picture.path[0]), 4.5, Look.dot, ringed: false)
    }

    private func draw(_ arrow: TriggerPicture.Arrow, _ context: GraphicsContext, _ place: (TouchSurface.Point) -> CGPoint) {
        let from = place(arrow.from), to = place(arrow.to)
        var line = Path()
        line.move(to: from)
        line.addLine(to: to)
        head(&line, at: to, from: from)
        if arrow.twoHeads { head(&line, at: from, from: to) }
        context.stroke(line, with: .color(Look.accentText), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    private func draw(_ arc: TriggerPicture.Arc, _ context: GraphicsContext, _ place: (TouchSurface.Point) -> CGPoint, width: CGFloat) {
        let centre = place(arc.center), radius = arc.radius * width
        // Down is up in the view: the angles go the other way round.
        func point(_ degrees: Double) -> CGPoint {
            CGPoint(x: centre.x + radius * cos(degrees * .pi / 180), y: centre.y - radius * sin(degrees * .pi / 180))
        }
        let steps = 24
        let points = (0...steps).map { point(arc.start + (arc.end - arc.start) * Double($0) / Double(steps)) }
        var line = Path()
        line.addLines(points)
        head(&line, at: points[steps], from: points[steps - 1])
        if arc.twoHeads { head(&line, at: points[0], from: points[1]) }
        context.stroke(line, with: .color(Look.accentText), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    private func head(_ path: inout Path, at tip: CGPoint, from: CGPoint) {
        let angle = atan2(tip.y - from.y, tip.x - from.x)
        for side in [-1.0, 1.0] {
            path.move(to: tip)
            let turned = angle + .pi - side * .pi / 5
            path.addLine(to: CGPoint(x: tip.x + 7 * cos(turned), y: tip.y + 7 * sin(turned)))
        }
    }
}
