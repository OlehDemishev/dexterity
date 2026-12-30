// Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Sources/MacFanOverride/DesignSystem/FanRotor.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed only: the colour names.

import AppKit
import SwiftUI

/// Seven-blade rotor drawn once as vector layers. Core Animation turns it in the
/// render server, so the app does no work per frame; only a speed change wakes it.
/// Turns per second for a drawn fan. A linear rpm/1000 hit 5–6 turns/s in Turbo: with 7 blades that is
/// ~40 blade passes/s against a 60–120 Hz display, so the rotor strobed and seemed to run backwards.
/// The square root keeps faster still looking faster while topping out near 2.2 turns/s at 6000 rpm.
func spinRate(rpm: Double) -> Float {
    Float(0.9 * (max(0, rpm) / 1000).squareRoot())
}

final class RotorLayer: CALayer {
    private let disc = CAShapeLayer()
    private let blades = CAShapeLayer()
    private let cap = CAShapeLayer()
    private let hub = CAShapeLayer()
    private var revolutionsPerSecond: Float = 0
    private var ringUnits: CGFloat = 2

    override init() {
        super.init()
        for layer in [disc, blades, cap, hub] { addSublayer(layer) }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -2 * Double.pi // clockwise, as in the design
        spin.duration = 1
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        blades.speed = 0
        blades.add(spin, forKey: "spin")
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    override func layoutSublayers() {
        super.layoutSublayers()
        let side = min(bounds.width, bounds.height)
        // Paths use the design's 124-unit box, y pointing down.
        var t = CGAffineTransform(translationX: bounds.midX, y: bounds.midY).scaledBy(x: side / 124, y: -side / 124)
        for layer in [disc, blades, cap, hub] { layer.frame = bounds }
        disc.path = CGPath(ellipseIn: CGRect(x: -60, y: -60, width: 120, height: 120), transform: &t)
        cap.path = CGPath(ellipseIn: CGRect(x: -15, y: -15, width: 30, height: 30), transform: &t)
        hub.path = CGPath(ellipseIn: CGRect(x: -5.5, y: -5.5, width: 11, height: 11), transform: &t)
        let blade = CGMutablePath()
        blade.move(to: CGPoint(x: 3, y: -14))
        blade.addCurve(to: CGPoint(x: 27, y: -50), control1: CGPoint(x: 15, y: -19), control2: CGPoint(x: 30, y: -28))
        blade.addCurve(to: CGPoint(x: -5, y: -14), control1: CGPoint(x: 16, y: -53), control2: CGPoint(x: 3, y: -42))
        blade.closeSubpath()
        let all = CGMutablePath()
        for i in 0..<7 { all.addPath(blade, transform: CGAffineTransform(rotationAngle: CGFloat(i) * .pi * 2 / 7).concatenating(t)) }
        blades.path = all
        disc.lineWidth = ringUnits * side / 124
        cap.lineWidth = side / 124
    }

    func style(ring: CGColor, ringWidth: CGFloat, hub hubColor: CGColor?, blade: CGColor, well: CGColor, capFill: CGColor, capEdge: CGColor) {
        disc.fillColor = well
        disc.strokeColor = ring
        if ringUnits != ringWidth { ringUnits = ringWidth; setNeedsLayout() }
        blades.fillColor = blade
        cap.fillColor = capFill
        cap.strokeColor = capEdge
        hub.fillColor = hubColor
        hub.isHidden = hubColor == nil
    }

    /// Keeps the blade angle continuous when the speed changes.
    func setSpeed(rpm: Double, reduceMotion: Bool) {
        let target = reduceMotion ? 0 : spinRate(rpm: rpm)
        guard abs(target - revolutionsPerSecond) > 0.02 || (target == 0) != (revolutionsPerSecond == 0) else { return }
        let now = CACurrentMediaTime()
        let local = blades.convertTime(now, from: nil)
        blades.speed = target
        blades.timeOffset = local
        blades.beginTime = now
        revolutionsPerSecond = target
    }
}

private final class RotorView: NSView {
    let rotor = RotorLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(rotor)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rotor.frame = bounds
        rotor.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }
}

struct SpinningFan: NSViewRepresentable {
    let rpm: Double
    let size: CGFloat
    var ring: Color = Look.fanTrack
    var ringWidth: CGFloat = 2
    var hub: Color?
    var blade: Color = Look.fanBlade
    var well: Color = Look.fanWell
    var cap: Color = Look.fanHub
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> NSView {
        let view = RotorView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let rotor = (view as? RotorView)?.rotor else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rotor.frame = CGRect(x: 0, y: 0, width: size, height: size)
        rotor.layoutIfNeeded()
        rotor.style(ring: NSColor(ring).cgColor, ringWidth: ringWidth, hub: hub.map { NSColor($0).cgColor },
                    blade: NSColor(blade).cgColor, well: NSColor(well).cgColor,
                    capFill: NSColor(cap).cgColor, capEdge: NSColor(cap).cgColor)
        CATransaction.commit()
        rotor.setSpeed(rpm: rpm, reduceMotion: reduceMotion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

/// A 270° gauge arc whose fill eases to the new reading in the render server, like the rotor:
/// a SwiftUI trim animation re-evaluated the view graph every frame on every 2 s poll.
struct GaugeArc: NSViewRepresentable {
    let fraction: Double
    let color: Color
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class ArcView: NSView {
        let arc = CAShapeLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            arc.fillColor = nil
            arc.lineCap = .round
            arc.strokeEnd = 0
            layer?.addSublayer(arc)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arc.frame = bounds
            arc.contentsScale = window?.backingScaleFactor ?? 2
            // Layer y points up: clockwise from 7:30 (225°) to 4:30 (-45°), as the SwiftUI track.
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: min(bounds.width, bounds.height) / 2,
                        startAngle: .pi * 1.25, endAngle: -.pi * 0.25, clockwise: true)
            arc.path = path
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> ArcView {
        let view = ArcView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: ArcView, context: Context) {
        let target = CGFloat(min(1, max(0, fraction)))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.arc.lineWidth = lineWidth
        view.arc.strokeColor = NSColor(color).cgColor
        CATransaction.commit()
        guard view.arc.strokeEnd != target else { return }
        CATransaction.begin()
        let first = view.window == nil
        CATransaction.setDisableActions(first || reduceMotion)
        CATransaction.setAnimationDuration(0.6)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        view.arc.strokeEnd = target
        CATransaction.commit()
    }
}
