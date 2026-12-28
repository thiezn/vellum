import Foundation
import Geometry
import SceneCore
import simd

/// The horizon, the vanishing points and the lines that run to them. Cheap enough to rebuild on every frame.
public struct PerspectiveGuide: Sendable {
    /// One set of parallel edges of a form.
    public struct Family: Sendable {
        /// 0, 1, 2 for the form's own X, Y and Z axes.
        public var axis: Int
        public var formID: Int
        public var vanishing: VanishingPoint
        /// The form's edges along this axis, in the picture.
        public var edges: [(V2, V2)]
        /// The same edges carried on to the vanishing point.
        public var extensions: [(V2, V2)]
    }

    public var horizon: [V2]
    public var families: [Family]

    public init(_ spec: SceneSpec, forms ids: Set<Int>) {
        let p = Projector(spec.camera)
        horizon = p.vanishingLine(ofPlanesWithNormal: .yAxis) ?? []
        families = []
        for form in spec.forms where ids.contains(form.id) {
            let half = form.shape.size / 2, t = form.transform
            for axis in 0..<3 {
                let vp = p.vanishingPoint(of: t.axes[axis])
                var family = Family(axis: axis, formID: form.id, vanishing: vp, edges: [], extensions: [])
                for i in [-1.0, 1] {
                    for j in [-1.0, 1] {
                        var a = V3.zero
                        a[(axis + 1) % 3] = i * half[(axis + 1) % 3]
                        a[(axis + 2) % 3] = j * half[(axis + 2) % 3]
                        var b = a
                        a[axis] = -half[axis]
                        b[axis] = half[axis]
                        guard let (q, r) = p.project(t.point(a), t.point(b)) else { continue }
                        family.edges.append((q, r))
                        // Carry on from the end nearest the vanishing point.
                        if let v = vp.point { family.extensions.append((distance(q, v) < distance(r, v) ? q : r, v)) }
                    }
                }
                families.append(family)
            }
        }
    }

    /// Vanishing points that are close enough to be worth showing, without repeats.
    public func points(within reach: Double, of centre: V2) -> [V2] {
        families.compactMap(\.vanishing.point).reduce(into: []) { found, v in
            if distance(v, centre) < reach && !found.contains(where: { distance($0, v) < 0.01 }) { found.append(v) }
        }
    }

    /// The guide as marks for a plate. Lines are cut off outside a margin around the picture.
    public func strokes(aspect: Double, margin: Double = 0.12) -> [Stroke] {
        let lo = V2(-margin, -margin), hi = V2(aspect + margin, 1 + margin)
        var out: [Stroke] = []
        for (a, b) in zip(horizon, horizon.dropFirst()) {
            if let (p, q) = clip(a, b, lo, hi) { out.append(Stroke(line: [p, q], role: .horizon, taper: 0)) }
        }
        for f in families {
            for (a, b) in f.extensions { if let (p, q) = clip(a, b, lo, hi) { out.append(Stroke(line: [p, q], role: .convergence, taper: 0.5, formID: f.formID)) } }
        }
        return out
    }
}

/// The part of a segment inside a rectangle (Liang–Barsky).
public func clip(_ a: V2, _ b: V2, _ lo: V2, _ hi: V2) -> (V2, V2)? {
    var t0 = 0.0, t1 = 1.0
    let d = b - a
    for k in 0..<2 {
        if abs(d[k]) < 1e-12 {
            if a[k] < lo[k] || a[k] > hi[k] { return nil }
            continue
        }
        let u = (lo[k] - a[k]) / d[k], v = (hi[k] - a[k]) / d[k]
        t0 = max(t0, min(u, v))
        t1 = min(t1, max(u, v))
    }
    return t0 < t1 ? (a + d * t0, a + d * t1) : nil
}

extension PerspectiveGuide {
    /// Vanishing points of the guided forms, numbered from left to right, the vertical one last.
    public var namedPoints: [(name: String, axis: Int, point: V2)] {
        var level: [(Int, V2)] = [], upright: [(Int, V2)] = []
        for f in families {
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
}
