import Foundation
import Geometry
import SceneCore
import simd

/// The five zones of light on a form, each found where it is clearest.
public struct LightAnalysis: Sendable {
    public enum Zone: String, CaseIterable, Sendable, Codable {
        case highlight, halftone, coreShadow, reflectedLight, castShadow
        public var title: String {
            switch self {
            case .highlight: "Highlight"
            case .halftone: "Halftone"
            case .coreShadow: "Core shadow"
            case .reflectedLight: "Reflected light"
            case .castShadow: "Cast shadow"
            }
        }
        public var explanation: String {
            switch self {
            case .highlight: "On a matte form this is where the surface faces the light most squarely. On a glossy one it is a mirror image of the lamp, and it moves when you move."
            case .halftone: "The form is turning away, so the same light spreads over more surface. Still part of the light side: keep it lighter than anything in shadow."
            case .coreShadow: "Just past the terminator. The lamp no longer reaches it, and it faces away from the lit surroundings, so it is the darkest part of the form."
            case .reflectedLight: "Light bounced from the ground and neighbours. It lifts the shadow side, but stays darker than the halftones."
            case .castShadow: "The form blocks the light here. Sharpest and darkest where it touches the form, softer further away."
            }
        }
    }

    public struct Mark: Sendable, Hashable {
        public var zone: Zone
        public var anchor: V2
        public var callout: Callout { Callout(anchor: anchor, text: zone.title, detail: zone.explanation) }
    }
    public let marks: [Mark]

    public init(_ scene: ResolvedScene, _ field: LightField, formID: Int) {
        guard let form = scene.forms.firstIndex(where: { $0.id == formID }) else { marks = []; return }
        let id = Int32(form), w = field.width, h = field.height
        var lo = SIMD2(w, h), hi = SIMD2(0, 0)
        for y in 0..<h { for x in 0..<w where field.form[field.index(x, y)] == id { lo = pointwiseMin(lo, SIMD2(x, y)); hi = pointwiseMax(hi, SIMD2(x, y)) } }
        let r = min(h / 60, (hi &- lo).min() / 18).clamped(1, 12), step = r > 2 ? 2 : 1
        /// Best pixel by a score, averaged over its surroundings so that the label points at a zone and not at a speck.
        func best(_ score: (Int) -> Float?) -> V2? {
            var top: (Float, Int)?
            // Never larger than a small part of the form, so that narrow zones on small forms are still found.
            for y in stride(from: r, to: h - r, by: step) {
                for x in stride(from: r, to: w - r, by: step) {
                    var sum: Float = 0, n: Float = 0
                    for (dx, dy) in [(0, 0), (-r, 0), (r, 0), (0, -r), (0, r)] { if let s = score(field.index(x + dx, y + dy)) { sum += s; n += 1 } }
                    if n == 5, sum / n > top?.0 ?? -.infinity { top = (sum / n, field.index(x, y)) }
                }
            }
            return top.map { field.plate($0.1) }
        }
        var found: [Mark] = []
        func add(_ z: Zone, _ p: V2?) { if let p { found.append(Mark(zone: z, anchor: p)) } }

        add(.highlight, best { field.form[$0] == id && !field.isShaded($0) ? field.lightness[$0] : nil })
        add(.halftone, best { field.form[$0] == id && field.visibility[$0] > 0.9 && field.facing[$0] > 0.05 ? -abs(field.facing[$0] - 0.32) : nil })
        // On the shadow side: darkest near the terminator, lightest away from it.
        let turned = { (i: Int) in field.form[i] == id && field.facing[i] < -0.02 }
        let sides = field.form.indices.filter(turned)
        if sides.count > 20 {
            let values = sides.map { field.lightness[$0] }.sorted()
            let dark = values[values.count / 20], light = values[values.count * 19 / 20]
            add(.coreShadow, best { turned($0) ? -field.lightness[$0] - abs(field.facing[$0] + 0.15) * 14 : nil })
            // Flat sides have one even value; only name reflected light where there is a visible change.
            if light - dark > 3 { add(.reflectedLight, best { turned($0) && field.facing[$0] < -0.25 ? field.lightness[$0] : nil }) }
        }
        // The middle of the cast shadow, where the label cannot be mistaken for the form's own shadow.
        let cast = field.form.indices.filter { field.blocker[$0] == id && field.form[$0] != id && field.facing[$0] > 0.05 && field.visibility[$0] < 0.3 }
        if cast.count > 20 {
            let middle = cast.reduce(V2.zero) { $0 + field.plate($1) } / Double(cast.count)
            add(.castShadow, cast.min { distance_squared(field.plate($0), middle) < distance_squared(field.plate($1), middle) }.map(field.plate))
        }
        marks = found
    }

    public var callouts: [Callout] { marks.map(\.callout) }
}

/// How sharply value changes across an edge.
public enum EdgeQuality: String, CaseIterable, Sendable, Codable {
    case hard, firm, soft, lost
    public var title: String { rawValue.capitalized }
    public var explanation: String {
        switch self {
        case .hard: "Value jumps at once. The eye goes here first."
        case .firm: "A quick but visible change, as at the near part of a cast shadow."
        case .soft: "A slow change, as where a round form turns or a shadow falls far from what casts it."
        case .lost: "Both sides have the same value, so there is nothing to draw. Let the edge go."
        }
    }
}

public struct EdgeAnalysis: Sendable {
    public struct Run: Sendable { public var quality: EdgeQuality; public var points: [V2] }
    public let runs: [Run]

    public init(_ field: LightField, lines: [[V2]]) {
        func quality(_ p: V2, _ along: V2) -> EdgeQuality? {
            let n = V2(-along.y, along.x), step = 0.0028, count = 10
            guard let here = field.index(at: p) else { return nil }
            /// Lightness going outwards on one side. Another form's outline ends the measurement, so that it is not taken for this edge.
            func side(_ sign: Double) -> [Double]? {
                var out: [Double] = [], form: Int32?
                for k in 1...count {
                    guard let i = field.index(at: p + n * sign * Double(k) * step) else { return nil }
                    if k == 2 { form = field.form[i] }
                    if let form, field.form[i] != form { out.append(out[out.count - 1]) } else { out.append(Double(field.lightness[i])) }
                }
                return out
            }
            guard let left = side(-1), let right = side(1) else { return nil }
            let profile = left.reversed() + [Double(field.lightness[here])] + right
            // Contrast right at the edge and over a wider distance.
            let near = abs(profile[count + 2] - profile[count - 2]), far = abs(profile[2 * count] - profile[0])
            let steepest = zip(profile, profile.dropFirst(3)).map { abs($0 - $1) }.max() ?? 0
            let contrast = max(near, far)
            if contrast < 5 { return .lost }
            return steepest > 0.62 * contrast && near > 5 ? .hard : steepest > 0.34 * contrast ? .firm : .soft
        }
        var out: [Run] = []
        for line in lines {
            let p = line.resampled(spacing: 0.01)
            guard p.count > 3 else { continue }
            var q = p.indices.map { i in quality(p[i], normalize(p[min(i + 1, p.count - 1)] - p[max(i - 1, 0)])) }
            // Majority over a short stretch, so that the kind does not flicker.
            let raw = q
            for i in q.indices {
                let r = raw[max(0, i - 3)...min(raw.count - 1, i + 3)].compactMap { $0 }
                q[i] = EdgeQuality.allCases.max { a, b in r.count { $0 == a } < r.count { $0 == b } }
            }
            var start = 0
            for i in 1...p.count where i == p.count || q[i] != q[start] {
                if let k = q[start], i - start > 1 { out.append(Run(quality: k, points: Array(p[start..<min(i + 1, p.count)]))) }
                start = i
            }
        }
        runs = out
    }
}
