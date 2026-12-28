import Foundation
import Geometry
import StageEngine
import simd

/// Turns, scales and moves places of the plate onto the page.
public struct Placement: Codable, Hashable, Sendable {
    /// Scale times cosine and sine, then the shift.
    public var a: Double, b: Double, shift: V2
    public init(a: Double, b: Double, shift: V2) { (self.a, self.b, self.shift) = (a, b, shift) }
    public func callAsFunction(_ p: V2) -> V2 { V2(a * p.x - b * p.y, b * p.x + a * p.y) + shift }
    public func direction(_ d: V2) -> V2 { V2(a * d.x - b * d.y, b * d.x + a * d.y) }
    public var scale: Double { (a * a + b * b).squareRoot() }
    public var degrees: Double { atan2(b, a).degrees }
}

/// How one part was drawn compared with the plate, in plate units around the part's middle.
public struct PartFit: Codable, Hashable, Sendable {
    public var centre: V2
    /// Width and height against the reference. 1 is right.
    public var stretch = V2(1, 1)
    /// Radians, clockwise on the page.
    public var turn = 0.0
    public var shift = V2.zero
    /// Share of the outline that was found in the drawing.
    public var found = 0.0
    public init(centre: V2) { self.centre = centre }
    public func callAsFunction(_ p: V2) -> V2 { let d = p - centre; return centre + shift + V2(stretch.x * d.x - turn * d.y, turn * d.x + stretch.y * d.y) }
}

/// Lays the plate over a drawing: first as a whole, then part by part.
struct Aligner {
    struct Sample { var place: V2, across: V2, part: Int }

    let map: InkMap
    let reference: Reference
    let samples: [Sample]

    init(_ map: InkMap, _ r: Reference) {
        self.map = map
        reference = r
        let total = r.parts.reduce(0) { $0 + $1.length }, spacing = max(total / 900, 0.006)
        samples = r.parts.flatMap { part in part.lines.flatMap { line -> [Sample] in
            let p = line.resampled(spacing: spacing)
            guard p.count > 1 else { return [] }
            return p.indices.compactMap { i in
                let d = p[min(i + 1, p.count - 1)] - p[max(i - 1, 0)]
                guard length(d) > 1e-9 else { return nil }
                let t = normalize(d)
                return Sample(place: p[i], across: V2(-t.y, t.x), part: part.id)
            }
        } }
    }

    /// The strongest line near a place, looking to both sides up to `reach` in plate units. Nearer lines count for more.
    private func peak(_ p: V2, _ n: V2, _ t: Placement, _ reach: Double, step: Double) -> (at: Double, strength: Double) {
        let q = t(p), across = normalize(t.direction(n)), k = t.scale
        var best = (at: 0.0, strength: 0.0), score = 0.0, s = -reach
        while s <= reach {
            let v = map.line(at: q + across * (s * k), across: across), w = v * exp(-s * s / (reach * reach * 0.5))
            if w > score { score = w; best = (s, v) }
            s += step
        }
        return best
    }

    /// Lines fainter than this are not trusted.
    static let least = 0.035

    private func fitted(_ start: Placement) -> Placement {
        var t = start
        for reach in [0.09, 0.07, 0.055, 0.042, 0.032, 0.025, 0.02, 0.016] {
            var m = simd_double4x4(diagonal: SIMD4(repeating: 1e-9)), r = SIMD4<Double>.zero
            for (i, s) in samples.enumerated() where reach < 0.03 || i % 2 == 0 {
                let f = peak(s.place, s.across, t, reach, step: reach / 14)
                guard f.strength > Self.least else { continue }
                let n = normalize(t.direction(s.across)), q = t(s.place) + n * (f.at * t.scale), p = s.place, w = min(f.strength, 0.35)
                let row = SIMD4(n.x * p.x + n.y * p.y, -n.x * p.y + n.y * p.x, n.x, n.y), v = dot(n, q)
                for c in 0..<4 { m[c] += row * (row[c] * w) }
                r += row * (v * w)
            }
            guard abs(m.determinant) > 1e-14 else { return t }
            let x = m.inverse * r, new = Placement(a: x.x, b: x.y, shift: V2(x.z, x.w))
            // Never more than a slight lean, and no runaway.
            guard new.scale > start.scale * 0.6, new.scale < start.scale * 1.6, abs(new.degrees) < 14 else { return t }
            t = new
        }
        return t
    }

    /// Share of the outline that lies on drawn lines, for the whole or one part, with every sample moved by `off`.
    func coverage(_ t: Placement, _ fits: [Int: PartFit] = [:], part: Int? = nil, off: V2 = .zero, reach: Double = 0.009) -> Double {
        var hit = 0, all = 0
        for (i, s) in samples.enumerated() where part == nil ? i % 2 == 0 : s.part == part {
            all += 1
            let p = (fits[s.part].map { $0(s.place) } ?? s.place) + off, f = peak(p, s.across, t, reach, step: 0.0022)
            guard f.strength > Self.least else { continue }
            // It has to run on along the outline. Hatching that crosses it does not.
            let along = V2(s.across.y, -s.across.x) * 0.009, n = normalize(t.direction(s.across))
            let runsOn = [along, -along].allSatisfy { d in [-0.003, 0, 0.003].contains { map.line(at: t(p + d + s.across * (f.at + $0)), across: n) > Self.least * 0.6 } }
            if runsOn { hit += 1 }
        }
        return all == 0 ? 0 : Double(hit) / Double(all)
    }

    /// The best place for the whole plate, trying several sizes.
    func whole() -> Placement? {
        guard let ink = map.extent, let first = samples.first else { return nil }
        let lo = samples.reduce(first.place) { simd_min($0, $1.place) }, hi = samples.reduce(first.place) { simd_max($0, $1.place) }, size = simd_max(hi - lo, V2(0.02, 0.02)), drawn = ink.hi - ink.lo
        func put(_ k: Double, _ at: V2) -> Placement { Placement(a: k, b: 0, shift: at - (lo + hi) / 2 * k) }
        let k = (drawn.x / size.x * drawn.y / size.y).squareRoot(), middle = (ink.lo + ink.hi) / 2
        var starts = [0.8, 0.9, 1, 1.12].map { put(k * $0, middle) }
        starts.append(put(min(drawn.x / size.x, drawn.y / size.y), middle))
        // Drawings made with the overlay, or copied in place, fill the page like the plate does.
        let fit = min(map.aspect / reference.aspect, 1)
        for m in [0.92, 1.0] { starts.append(Placement(a: fit * m, b: 0, shift: V2(map.aspect - fit * m * reference.aspect, 1 - fit * m) / 2)) }
        return starts.map(fitted).map { ($0, coverage($0, reach: 0.014)) }.max { $0.1 < $1.1 }?.0
    }

    /// Fits a part by itself: width, height, turn and place. Without enough outline it stays where the whole puts it.
    func fit(_ part: Reference.Part, _ t: Placement) -> PartFit {
        let own = samples.filter { $0.part == part.id }, first = own.first?.place ?? .zero
        let lo = own.reduce(first) { simd_min($0, $1.place) }, hi = own.reduce(first) { simd_max($0, $1.place) }, size = max((hi - lo).max(), 0.03)
        let middle = (lo + hi) / 2
        guard own.count > 7 else { return PartFit(centre: middle) }
        // A form that is much too wide is caught by lines of its neighbours when the search starts from the right width.
        let starts = [(1.0, 1.0), (0.88, 1.1), (1.13, 0.9), (0.86, 0.9), (1.14, 1.12)].map { x, y in
            var f = PartFit(centre: middle)
            f.stretch = V2(x, y)
            return refined(f, own, size, t)
        }
        func score(_ f: PartFit) -> Double {
            let far = abs(log(f.stretch.x)) + abs(log(f.stretch.y)) + abs(f.turn) + length(f.shift) * 3
            return own.reduce(0) { $0 + min(peak(f($1.place), $1.across, t, 0.007, step: 0.0014).strength, 0.25) } / Double(own.count) * (1 - 0.35 * min(far, 1))
        }
        var best = starts.max { score($0) < score($1) } ?? PartFit(centre: middle)
        best.found = coverage(t, [part.id: best], part: part.id)
        return best
    }

    private func refined(_ start: PartFit, _ own: [Sample], _ size: Double, _ t: Placement) -> PartFit {
        var f = start
        for reach in [0.05, 0.04, 0.032, 0.025, 0.019, 0.015, 0.012, 0.01] {
            // Unknowns: stretch in x and y, turn, shift. Weak springs hold what the outline does not say.
            var m = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 5)
            let rest = [1.0, 1, 0, 0, 0], hold = [0.003 * size * size, 0.003 * size * size, 0.04 * size * size, 0.004, 0.004].map { $0 * Double(own.count) * 0.02 }
            for i in 0..<5 { m[i][i] = hold[i]; m[i][5] = hold[i] * rest[i] }
            for s in own {
                let p = f(s.place), g = peak(p, s.across, t, min(reach, size * 0.45), step: min(reach / 12, 0.0025))
                guard g.strength > Self.least else { continue }
                let n = s.across, d = s.place - f.centre, w = min(g.strength, 0.35), row = [n.x * d.x, n.y * d.y, n.y * d.x - n.x * d.y, n.x, n.y], v = dot(n, p + n * g.at - f.centre)
                for i in 0..<5 { for j in 0..<5 { m[i][j] += w * row[i] * row[j] }; m[i][5] += w * row[i] * v }
            }
            guard let x = Self.solve(m), x[0] > 0.4, x[1] > 0.4, x[0] < 2.2, x[1] < 2.2, abs(x[2]) < 0.6 else { break }
            (f.stretch, f.turn, f.shift) = (V2(x[0], x[1]), x[2], V2(x[3], x[4]))
        }
        return f
    }

    static func solve(_ rows: [[Double]]) -> [Double]? {
        var a = rows
        let n = a.count
        for i in 0..<n {
            guard let p = (i..<n).max(by: { abs(a[$0][i]) < abs(a[$1][i]) }), abs(a[p][i]) > 1e-14 else { return nil }
            a.swapAt(i, p)
            for r in 0..<n where r != i { let k = a[r][i] / a[i][i]; for c in i...n { a[r][c] -= k * a[i][c] } }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }

    /// The line that the learner drew for a straight edge, in plate units, and how surely.
    struct DrawnEdge { var a: V2, b: V2, found: Double, sigma: Double }

    func edge(_ e: Reference.Edge, _ fit: PartFit?, _ t: Placement) -> DrawnEdge? {
        let a = fit.map { $0(e.a) } ?? e.a, b = fit.map { $0(e.b) } ?? e.b, long = distance(a, b)
        guard long > 0.05 else { return nil }
        let d = (b - a) / long, n = V2(-d.y, d.x), across = normalize(t.direction(n)), k = t.scale
        // Tilt both ends on their own; the ends themselves are left out, because lines stop early or run on.
        let reach = min(0.034, long * 0.22), steps = 14, ts = (0..<26).map { 0.07 + 0.86 * Double($0) / 25 }
        func score(_ u: Double, _ v: Double) -> Double {
            var sum = 0.0
            for q in ts { sum += min(map.line(at: t(a + (b - a) * q) + across * ((u + (v - u) * q) * k), across: across), 0.3) }
            return sum / Double(ts.count)
        }
        var best = (u: 0.0, v: 0.0, s: 0.0)
        for i in -steps...steps { for j in -steps...steps {
            let u = reach * Double(i) / Double(steps), v = reach * Double(j) / Double(steps), s = score(u, v) * exp(-(u * u + v * v) / (reach * reach * 1.6))
            if s > best.s { best = (u, v, s) }
        } }
        guard best.s > 0.01 else { return nil }
        // The middle of the line at each place, then the straight line through them.
        var found: [(q: Double, off: Double, w: Double)] = []
        for q in (0..<48).map({ 0.05 + 0.9 * Double($0) / 47 }) {
            let base = best.u + (best.v - best.u) * q
            var sum = 0.0, at = 0.0
            for s in stride(from: -0.006, through: 0.006, by: 0.001) { let v = map.line(at: t(a + (b - a) * q) + across * ((base + s) * k), across: across); sum += v * v; at += v * v * s }
            if sum > 0.002 { found.append((q, base + at / sum, min(sum, 0.2))) }
        }
        guard found.count > 14 else { return nil }
        var line = (u: best.u, slope: best.v - best.u), sigma = 0.0
        for _ in 0..<4 {
            var w = 0.0, x = 0.0, y = 0.0, xx = 0.0, xy = 0.0
            for f in found { let r = f.off - line.u - line.slope * f.q, k = f.w / (1 + r * r / 4e-6); w += k; x += k * f.q; y += k * f.off; xx += k * f.q * f.q; xy += k * f.q * f.off }
            let det = w * xx - x * x
            guard det > 1e-12 else { return nil }
            line.slope = (w * xy - x * y) / det
            line.u = (y - line.slope * x) / w
            sigma = (found.reduce(0) { let r = min(abs($1.off - line.u - line.slope * $1.q), 0.006); return $0 + r * r } / Double(found.count)).squareRoot()
        }
        return DrawnEdge(a: a + n * line.u, b: b + n * (line.u + line.slope), found: Double(found.count) / 48, sigma: sigma)
    }

    /// Share of a straight line, in plate units, that really lies on a drawn one, taken where it is weakest. A line that
    /// follows the pencil only at one end, or cuts across it, has none.
    func support(_ a: V2, _ b: V2, _ t: Placement) -> Double {
        let d = b - a, n = normalize(V2(-d.y, d.x)), across = normalize(t.direction(n)), k = t.scale
        let hits = (0..<40).map { i in
            let p = t(a + d * (0.06 + 0.88 * Double(i) / 39))
            return [-0.003, -0.0015, 0, 0.0015, 0.003].contains { map.line(at: p + across * ($0 * k), across: across) > Self.least * 0.7 }
        }
        let parts = stride(from: 0, to: 40, by: 10).map { i in Double(hits[i..<(i + 10)].count { $0 }) / 10 }
        return min(Double(hits.count { $0 }) / 40, (parts.min() ?? 0) * 1.6)
    }

    /// The pieces of an outline, in plate units, that the learner drew near this place, laid on the drawn lines themselves.
    func traced(_ line: [V2], _ t: Placement, reach: Double = 0.011) -> (pieces: [[V2]], share: Double) {
        let p = line.resampled(spacing: 0.007)
        guard p.count > 4 else { return ([], 0) }
        let found: [(p: V2, n: V2, off: Double)?] = p.indices.map { i in
            let d = p[min(i + 1, p.count - 1)] - p[max(i - 1, 0)]
            guard length(d) > 1e-9 else { return nil }
            let n = normalize(V2(-d.y, d.x)), f = peak(p[i], n, t, reach, step: 0.001)
            return f.strength > Self.least ? (p[i], n, f.at) : nil
        }
        var pieces: [[V2]] = [], run: [(p: V2, n: V2, off: Double)] = []
        func close() {
            // Short pieces are chance meetings with other lines.
            if run.count > 5 {
                pieces.append(run.indices.map { i in
                    let near = run[max(i - 3, 0)...min(i + 3, run.count - 1)].map(\.off).sorted()
                    return run[i].p + run[i].n * near[near.count / 2]
                })
            }
            run = []
        }
        for f in found {
            guard let f else { close(); continue }
            if let last = run.last, abs(last.off - f.off) > 0.006 { close() }
            run.append(f)
        }
        close()
        return (pieces, Double(pieces.reduce(0) { $0 + $1.count }) / Double(p.count))
    }
}
