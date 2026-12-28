import Foundation
import Geometry
import SceneCore
import simd

extension StageBuilder {
    /// Where the cloth is held, and the crests and hollows that run from there.
    func folds() -> Stage {
        var strokes: [Stroke] = [], callouts: [Callout] = []
        let eye = scene.projector
        for f in spec.forms {
            guard case .cloth(let c) = f.shape else { continue }
            let t = f.transform
            var crests: [(line: [V2], weight: Double)] = []
            for fold in c.folds().prefix(70) {
                var points = fold.points.map { (position: t.point($0.position), normal: t.normal($0.normal)) }
                // Seen from its other side a hollow is a crest.
                let away = points.count { dot($0.normal, eye.toEye(from: $0.position)) < 0 }, isBack = away * 2 > points.count, isCrest = fold.isCrest != isBack
                if isBack { points = points.map { ($0.position - $0.normal * (c.thickness + 0.006), -$0.normal) } }
                for l in drawing.extractor.surface(points, formID: f.id) where l.isVisible && l.points.pathLength > 0.06 * scale {
                    let k = (fold.weight / 14).clamped(0.45, 1.2)
                    strokes.append(Stroke(line: l.points.resampled(spacing: 0.008).smoothed(passes: 36), role: isCrest ? .primitive : .crossContour, weight: k * (isCrest ? 2 : 1.6), strength: isCrest ? 1.6 : 1.1, taper: 0.5, formID: f.id))
                    if isCrest { crests.append((l.points, l.points.pathLength * k)) }
                }
            }
            // A belt or a collar holds everywhere; a few marks say enough.
            let held = c.anchors.map(t.point).compactMap { p in eye.project(p).map { (world: p, at: $0) } }
            let near = held.sorted { eye.depth($0.world) < eye.depth($1.world) }.prefix(held.count > 2 ? 3 : 2)
            for h in near {
                let r = 0.011 * scale, ring = (0...20).map { i in let a = Double(i) / 20 * 2 * .pi; return h.at + V2(cos(a), sin(a)) * r }
                strokes.append(Stroke(line: ring, role: .axis, weight: 1.4, strength: 1.5, taper: 0, formID: f.id))
            }
            if let h = near.first { callouts.append(Callout(anchor: h.at, text: c.style == .skirt || c.style == .lap ? "Held at the waist" : c.style == .cape ? "Held at the neck" : "Held here", detail: "Folds start where the cloth is held and fan out from there.")) }
            if let best = crests.max(by: { $0.weight < $1.weight }) { callouts.append(Callout(anchor: best.line[best.line.count / 2], text: "Crest", detail: "Dark lines run along the crests, light lines along the hollows.")) }
        }
        return Stage(id: StageKind.folds.rawValue, title: "Folds", note: "Mark the points that hold the cloth. From there draw each fold as one long line: the crests first, then the hollows between them. Leave the small ones out.", strokes: strokes, callouts: callouts)
    }
}
