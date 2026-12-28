import Interaction
import SceneCore
import StageEngine
import SwiftUI
import simd

/// Horizon, convergence lines, vanishing points and handles, drawn over the picture on every change.
struct GuideOverlay: View {
    let spec: SceneSpec
    let selection: Int?
    let tool: LabModel.Tool
    let frame: PlateFrame
    let guide: PerspectiveGuide
    var showsHorizon = true
    var showsConvergence = true
    var showsHandles = true

    /// Vanishing points of the guided forms, numbered from left to right, the vertical one last.
    static func named(_ guide: PerspectiveGuide) -> [(name: String, axis: Int, point: V2)] {
        var level: [(Int, V2)] = [], upright: [(Int, V2)] = []
        let horizon = guide.horizon
        for f in guide.families {
            guard let v = f.vanishing.point, !(level + upright).contains(where: { distance($0.1, v) < 0.01 }) else { continue }
            var isLevel = false
            if horizon.count > 1 {
                let d = normalize(horizon[horizon.count - 1] - horizon[0])
                isLevel = abs(cross2(v - horizon[0], d)) < 0.002 * max(1, distance(v, horizon[0]))
            }
            if isLevel { level.append((f.axis, v)) } else { upright.append((f.axis, v)) }
        }
        return (level.sorted { $0.1.x < $1.1.x } + upright).enumerated().map { ("VP \($0.offset + 1)", $0.element.0, $0.element.1) }
    }

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let lo = frame.plate(.zero), hi = frame.plate(CGPoint(x: size.width, y: size.height))
            func line(_ a: V2, _ b: V2) -> Path? {
                guard let (p, q) = clip(a, b, lo, hi) else { return nil }
                return Path { $0.move(to: frame.view(p)); $0.addLine(to: frame.view(q)) }
            }
            if showsHorizon {
                for (a, b) in zip(guide.horizon, guide.horizon.dropFirst()) {
                    if let l = line(a, b) { context.stroke(l, with: .color(Theme.ink.opacity(0.75)), style: StrokeStyle(lineWidth: 1.2, dash: [10, 5])) }
                }
            }
            if showsConvergence {
                for f in guide.families {
                    let c = Theme.axis(f.axis)
                    for (a, b) in f.extensions { if let l = line(a, b) { context.stroke(l, with: .color(c.opacity(0.55)), lineWidth: 1) } }
                    for (a, b) in f.edges { if let l = line(a, b) { context.stroke(l, with: .color(c), lineWidth: 2) } }
                }
                for v in Self.named(guide) {
                    let p = frame.view(v.point), c = Theme.axis(v.axis)
                    let label = Text(v.name).font(.caption.weight(.semibold)).foregroundStyle(c)
                    if bounds.insetBy(dx: 8, dy: 8).contains(p) {
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(c))
                        context.draw(label, at: CGPoint(x: p.x, y: p.y - 14))
                    } else {
                        arrow(&context, towards: p, in: bounds.insetBy(dx: 26, dy: 26), colour: c, label: label)
                    }
                }
            }
            if showsHandles {
                for h in LabInteraction.handles(spec, selection, tool: tool) {
                    let a = frame.view(h.base), b = frame.view(h.tip), c = Theme.axis(h.axis)
                    context.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(c), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    let dot = CGRect(x: b.x - 7, y: b.y - 7, width: 14, height: 14)
                    let knob = tool == .size ? Path(roundedRect: dot, cornerRadius: 3) : Path(ellipseIn: dot)
                    context.fill(knob, with: .color(c))
                    context.stroke(knob, with: .color(.white), lineWidth: 1.5)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Points from the edge of the canvas to something outside it.
    private func arrow(_ context: inout GraphicsContext, towards p: CGPoint, in r: CGRect, colour: Color, label: Text) {
        let c = V2(r.midX, r.midY), v = V2(p.x, p.y)
        guard r.width > 0, let (_, q) = clip(c, v, V2(r.minX, r.minY), V2(r.maxX, r.maxY)) else { return }
        let d = normalize(v - c), n = V2(-d.y, d.x)
        context.fill(Path { path in
            path.move(to: CGPoint(x: q.x + d.x * 10, y: q.y + d.y * 10))
            path.addLine(to: CGPoint(x: q.x + n.x * 6, y: q.y + n.y * 6))
            path.addLine(to: CGPoint(x: q.x - n.x * 6, y: q.y - n.y * 6))
            path.closeSubpath()
        }, with: .color(colour))
        context.draw(label, at: CGPoint(x: q.x - d.x * 18, y: q.y - d.y * 14))
    }
}

/// Marks drawn as vectors, scaled to a plate frame.
struct StrokeCanvas: View {
    let strokes: [Stroke]
    let frame: PlateFrame
    var ink = Theme.ink
    /// Multiplies the tone, for marks that must show on a dark picture.
    var scale = 1.0

    var body: some View {
        Canvas { context, _ in
            for s in strokes where s.points.count > 1 {
                let path = PlateRenderer.outline(s, scale: frame.rect.height, origin: frame.rect.origin, markScale: FrameSpec.markScale(aspect: frame.rect.width / frame.rect.height))
                context.fill(Path(path), with: .color(ink.opacity((s.role.tone * s.strength * scale).clamped(0, 1))))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
