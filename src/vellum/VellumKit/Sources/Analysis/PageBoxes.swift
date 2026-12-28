import Foundation
import Geometry
import simd

// Boxes that show three sides.
extension InkSheet {
    /// The near corner and the six corners of the outline around it. The first, third and fifth are joined to the near corner.
    private struct Cube {
        var near: V2, outline: [V2]
        /// Edges by direction: each of the three edges runs away from the near corner.
        static let families: [[(from: Int, to: Int)]] = [[(6, 0), (2, 1), (4, 5)], [(6, 2), (0, 1), (4, 3)], [(6, 4), (0, 5), (2, 3)]]
        func corner(_ i: Int) -> V2 { i == 6 ? near : outline[i] }
        /// Where the near corner would be in a box without convergence: it completes each of the three sides.
        var expected: V2 { let o = outline; return (o[0] + o[2] - o[1] + o[2] + o[4] - o[3] + o[4] + o[0] - o[5]) / 3 }
        /// How little the near corner looks like one, 0 when it lies as expected. Convergence moves it, but not far.
        func strain(_ size: Double) -> Double { 2 * max(distance(near, expected) / size - 0.035, 0) }
    }
    private struct Read {
        var region: [V2]
        var cube: Cube?
        /// The three drawn edges of each direction, from the near side to the far side.
        var edges: [[Fit]] = []
        /// Where each direction goes, as a line at infinity allows: x, y, w.
        var aims: [V3] = []
        /// Miss of every edge against its aim, in degrees, with its sign on the page.
        var off: [[Double]] = []
    }

    func boxes(shared: Bool) -> [PageItem] {
        let parts = groups(grown(inked, by: max(height / 220, 3)), atLeast: Int(scale * scale * 0.0006))
        let all = parts.compactMap { part -> Read? in
            let h = hull(part), lo = h.reduce(V2(9, 9)) { simd_min($0, $1) }, hi = h.reduce(V2(-9, -9)) { simd_max($0, $1) }
            // A horizon or a dot is no box.
            guard (hi - lo).min() > 0.035, (hi - lo).max() < 0.75 else { return nil }
            return read(h)
        }
        let common = shared ? commonAims(all) : []
        return Self.inReadingOrder(all.map { item($0, common) })
    }

    // MARK: Finding the corners

    /// Share of ink along a line, with a slope towards it, so that corners find their way.
    private func pull(_ a: V2, _ b: V2, _ soft: [Double]) -> Double {
        let n = 18
        var sum = 0.0
        for i in 0..<n { sum += min(sample(soft, a + (b - a) * ((Double(i) + 0.5) / Double(n))), 0.5) }
        return sum / Double(n)
    }
    private func sample(_ a: [Double], _ p: V2) -> Double { let x = Int(p.x * scale), y = Int(p.y * scale); return x < 0 || y < 0 || x >= width || y >= height ? 0 : a[y * width + x] }

    private func read(_ hull: [V2]) -> Read {
        var out = Read(region: hull)
        guard var ring = Self.hexagon(hull) else { return out }
        // Clockwise or not does not matter, but it has to be the same way around everywhere.
        if zip(ring, ring.dropFirst() + ring.prefix(1)).reduce(0, { $0 + cross2($1.0, $1.1) }) < 0 { ring.reverse() }
        let r = max(height / 260, 3), lo = hull.reduce(V2(9, 9)) { simd_min($0, $1) }, hi = hull.reduce(V2(-9, -9)) { simd_max($0, $1) }, size = length(hi - lo)
        let soft = softened(lo - V2(0.03, 0.03), hi + V2(0.03, 0.03), r)
        var best: (cube: Cube, score: Double)?
        for start in 0..<2 {
            let o = (0..<6).map { ring[($0 + start) % 6] }
            var first = Cube(near: .zero, outline: o)
            first.near = first.expected
            let c = settled(first, soft, size), inner = [0, 2, 4].reduce(0.0) { $0 + pull(c.near, c.outline[$1], soft) } / 3 - c.strain(size)
            // Its three edges have to be drawn. The outline is the same for both.
            if inner > best?.score ?? 0 { best = (c, inner) }
        }
        guard let cube = best?.cube else { return out }
        var edges: [[Fit]] = []
        for f in Cube.families {
            var own: [Fit] = []
            for e in f { 
                // Near a flat corner two edges lie close together, so the second look keeps to the line that was found.
                guard let g = fit(cube.corner(e.from), cube.corner(e.to), reach: 0.007), let h = fit(g.a, g.b, reach: 0.0028), h.share > 0.55 else { return out }
                own.append(h)
            }
            edges.append(own)
        }
        guard edges.joined().reduce(0, { $0 + $1.share }) / 9 > 0.75 else { return out }
        // Six corners can also be laid around a single line. A box has room inside, and corners apart from each other.
        let corners = cube.outline, area = zip(corners, corners.dropFirst() + corners.prefix(1)).reduce(0.0) { $0 + cross2($1.0, $1.1) } / 2
        guard abs(area) > 0.12 * size * size, corners.indices.allSatisfy({ i in distance(corners[i], corners[(i + 1) % 6]) > 0.07 * size }) else { return out }
        out.cube = cube
        out.edges = edges
        for own in edges {
            let v = Self.aim(own)
            out.aims.append(v)
            out.off.append(own.map { Self.miss($0, v) })
        }
        return out
    }

    /// The ink around one box, blurred a little and as strong as a full line where there is one.
    private func softened(_ lo: V2, _ hi: V2, _ r: Int) -> [Double] {
        var out = [Double](repeating: 0, count: width * height)
        let x0 = max(Int(lo.x * scale), r), x1 = min(Int(hi.x * scale), width - 1 - r), y0 = max(Int(lo.y * scale), r), y1 = min(Int(hi.y * scale), height - 1 - r)
        guard x0 < x1, y0 < y1 else { return out }
        for y in y0...y1 { for x in x0...x1 where map.ink[y * width + x] > least {
            // A small cone around every inked pixel.
            for v in -r...r { for u in -r...r { let d = Double(u * u + v * v).squareRoot() / Double(r + 1); if d < 1 { let j = (y + v) * width + x + u; out[j] = max(out[j], 0.5 * (1 - d * d * 0.75)) } } }
        } }
        return out
    }

    private func settled(_ start: Cube, _ soft: [Double], _ size: Double) -> Cube {
        var c = start
        func score(_ i: Int) -> Double {
            // Only the edges that end in this corner.
            if i == 6 { return [0, 2, 4].reduce(0) { $0 + pull(c.near, c.outline[$1], soft) } - 3 * c.strain(size) }
            let s = pull(c.outline[i], c.outline[(i + 1) % 6], soft) + pull(c.outline[i], c.outline[(i + 5) % 6], soft)
            return i % 2 == 0 ? s + pull(c.near, c.outline[i], soft) : s
        }
        for step in [0.14, 0.09, 0.06, 0.04, 0.025, 0.015, 0.009, 0.005] {
            for _ in 0..<3 {
                var hasMoved = false
                // The near corner is the least certain at first.
                for i in [6, 0, 1, 2, 3, 4, 5] where i == 6 || step < 0.08 {
                    let from = c.corner(i)
                    var best = (at: from, s: score(i) + 0.002)
                    for k in 0..<12 {
                        let a = Double(k) / 12 * 2 * .pi, p = from + V2(cos(a), sin(a)) * (step * size)
                        if i == 6 { c.near = p } else { c.outline[i] = p }
                        let s = score(i)
                        if s > best.s { best = (p, s) }
                    }
                    if i == 6 { c.near = best.at } else { c.outline[i] = best.at }
                    if best.at != from { hasMoved = true }
                }
                if !hasMoved { break }
            }
        }
        return c
    }

    /// The six corners that keep most of an outline.
    private static func hexagon(_ hull: [V2]) -> [V2]? {
        var p = hull
        guard p.count >= 6 else { return nil }
        while p.count > 6 {
            // Taking away a side and carrying on its neighbours keeps corners that a pencil rounded off.
            var best: (i: Int, corner: V2, cost: Double)?
            for i in p.indices {
                let a = p[(i + p.count - 1) % p.count], b = p[i], c = p[(i + 1) % p.count], d = p[(i + 2) % p.count], u = b - a, v = c - d, k = cross2(u, v)
                guard abs(k) > 1e-9 else { continue }
                let s = cross2(d - a, v) / k, x = a + u * s, cost = abs(cross2(x - b, c - b)) / 2
                guard s > 1, dot(x - c, c - d) > 0, cost < best?.cost ?? .infinity else { continue }
                best = (i, x, cost)
            }
            if let b = best, distance(b.corner, p[b.i]) < 0.08 {
                let next = (b.i + 1) % p.count
                p[b.i] = b.corner
                p.remove(at: next)
            } else {
                let i = p.indices.min { x, y in func area(_ i: Int) -> Double { abs(cross2(p[i] - p[(i + p.count - 1) % p.count], p[(i + 1) % p.count] - p[i])) }; return area(x) < area(y) } ?? 0
                p.remove(at: i)
            }
        }
        return p
    }

    // MARK: Judging

    /// The point where lines come nearest to meeting, in homogeneous form, so that it may lie at infinity.
    private static func aim(_ lines: [Fit]) -> V3 {
        let m = lines.reduce(V2.zero) { $0 + ($1.a + $1.b) / 2 } / Double(lines.count), size = max(lines.map { distance($0.a, $0.b) }.max() ?? 0.1, 0.01)
        var best = V3(0, 0, 0), least = Double.infinity
        // Along the mean direction, both ways: from very close to parallel. What counts is the angle by which each line misses.
        var d = V2.zero
        for l in lines { d += normalize(l.b - l.a) }
        let mean = atan2(d.y, d.x)
        func cost(_ turn: Double, _ near: Double) -> (Double, V3) {
            let u = V2(cos(mean + turn), sin(mean + turn)), v = V3(m.x * near + u.x * size, m.y * near + u.y * size, near)
            return (lines.reduce(0) { $0 + pow(miss($1, v), 2) }, v)
        }
        var at = (turn: 0.0, near: 0.0), step = (turn: 0.12, near: 0.16)
        least = cost(0, 0).0
        best = cost(0, 0).1
        for n in stride(from: -0.6, through: 0.6, by: 0.06) { let c = cost(0, n); if c.0 < least { (least, best) = c; at = (0, n) } }
        for _ in 0..<60 {
            var hasMoved = false
            for (t, n) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)] {
                let q = (turn: at.turn + t * step.turn, near: (at.near + n * step.near).clamped(-0.8, 0.8)), c = cost(q.turn, q.near)
                if c.0 < least - 1e-9 { (least, best) = c; at = q; hasMoved = true }
            }
            if !hasMoved { step = (step.turn / 2, step.near / 2); if step.turn < 1e-5 { break } }
        }
        return best
    }
    /// How far a line has to turn around its middle to aim at a point, in degrees.
    private static func miss(_ l: Fit, _ v: V3) -> Double {
        let m = (l.a + l.b) / 2, to = V2(v.x, v.y) - m * v.z, d = l.b - l.a
        return (atan2(to.y, to.x) - atan2(d.y, d.x)).remainder(dividingBy: .pi).degrees
    }

    /// Where most boxes of the page send their edges to the left and to the right.
    private func commonAims(_ all: [Read]) -> [V3] {
        [-1.0, 1].compactMap { side in
            let lines = all.flatMap { r in r.edges.filter { e in let d = e[0].b - e[0].a; return abs(d.x) > abs(d.y) * 0.8 && d.x * side > 0 }.joined() }
            guard lines.count > 5 else { return nil }
            // A few boxes may do something else, so take the aim of those that agree.
            var own = lines, v = Self.aim(own)
            for limit in [8.0, 5, 4] { let kept = lines.filter { abs(Self.miss($0, v)) < limit }; if kept.count > 5 { own = kept; v = Self.aim(own) } }
            return v
        }
    }

    private func item(_ r: Read, _ common: [V3]) -> PageItem {
        guard let cube = r.cube else {
            return PageItem(id: 0, region: r.region, error: nil, title: "Not read", statement: "This could not be read as a box that shows three sides.", advice: "Close all corners, and leave some paper free around each box.")
        }
        // The edge that misses its own two companions most. A short edge tells its angle less well.
        var worst = (family: 0, edge: 0, error: 0.0)
        for f in 0..<3 { for e in 0..<3 {
            let long = distance(r.edges[f][e].a, r.edges[f][e].b), allowed = 2.9 + (0.0027 / long) * 180 / .pi, error = abs(r.off[f][e]) / allowed
            if error > worst.error { worst = (f, e, error) }
        } }
        // Edges have to come closer together on their way back, not spread.
        var opens: (family: Int, degrees: Double, error: Double)?
        for f in 0..<3 {
            let v = r.aims[f], own = r.edges[f], m = own.reduce(V2.zero) { $0 + ($1.a + $1.b) / 2 } / 3, d = own.reduce(V2.zero) { $0 + normalize($1.b - $1.a) }
            // The point lies on the near side.
            guard v.z != 0, dot(V2(v.x, v.y) / v.z - m, d) < 0 else { continue }
            let t = own.map { atan2($0.b.y - $0.a.y, $0.b.x - $0.a.x) }, spread = max(abs((t[0] - t[1]).remainder(dividingBy: .pi)), abs((t[0] - t[2]).remainder(dividingBy: .pi)), abs((t[1] - t[2]).remainder(dividingBy: .pi))).degrees
            let short = own.map { distance($0.a, $0.b) }.min() ?? 0.1, error = spread / (4 + 2 * (0.0024 / short) * 180 / .pi)
            if error > 1, error > opens?.error ?? 0 { opens = (f, spread, error) }
        }
        var error = worst.error, title: String, statement: String, advice: String
        let bad = r.edges[worst.family][worst.edge], turn = r.off[worst.family][worst.edge]
        var marks: [Finding.Mark] = []
        func right(_ l: Fit, _ v: V3) -> Finding.Mark {
            let m = (l.a + l.b) / 2, d = normalize(V2(v.x, v.y) - m * v.z) * distance(l.a, l.b) * 0.56
            return Finding.Mark([m - d, m + d], .right)
        }
        if let o = opens, o.error > error {
            error = o.error
            (title, statement, advice) = ("Edges spread", "One set of edges spreads by \(whole(o.degrees))° as it goes back. In space such edges come closer together.", "Look at the two outer edges of the set before you draw the third. The far ends lie closer together than the near ones.")
            marks = r.edges[o.family].map { Finding.Mark([$0.a, $0.b], .drawn) }
        } else if error < 1 {
            title = error < 0.6 ? "A convincing box" : "A sound box"
            statement = "Every edge aims within \(max(abs(turn), 1).formatted(.number.precision(.fractionLength(abs(turn) < 3 ? 1 : 0)).locale(Locale(identifier: "en"))))° of where its set meets."
            advice = "Follow the lines to where they meet, and see how far away that is."
        } else {
            title = "One edge goes its own way"
            statement = "The marked edge has to turn \(whole(turn))° \(turn > 0 ? "clockwise" : "anticlockwise") to meet the other two of its set."
            advice = "Before you draw an edge, look at the other two that run the same way, and let the three close in evenly."
            marks = [Finding.Mark([bad.a, bad.b], .drawn), right(bad, r.aims[worst.family])]
        }
        // On a page with one space, all boxes aim at the same points.
        if !common.isEmpty {
            var far: (family: Int, aim: V3, off: Double)?
            for f in 0..<3 {
                let d = r.edges[f][0].b - r.edges[f][0].a
                guard abs(d.x) > abs(d.y) * 0.8, let v = common.min(by: { abs(Self.miss(r.edges[f][0], $0)) < abs(Self.miss(r.edges[f][0], $1)) }) else { continue }
                let off = r.edges[f].reduce(0) { $0 + Self.miss($1, v) } / 3
                if abs(off) > abs(far?.off ?? 0) { far = (f, v, off) }
            }
            if let far, abs(far.off) / 6.5 > error {
                error = abs(far.off) / 6.5
                if error > 1 {
                    title = "It stands in another space"
                    statement = "These edges aim \(whole(far.off))° away from the point where those of the other boxes meet."
                    advice = "Hold your pencil from the box to the far point on the horizon, and carry that direction back to the box."
                    marks = r.edges[far.family].flatMap { [Finding.Mark([$0.a, $0.b], .drawn), right($0, far.aim)] }
                }
            }
        }
        return PageItem(id: 0, region: r.region, error: error, title: title, statement: statement, advice: advice, marks: marks, guides: guides(r, cube))
    }

    /// Every edge carried on to where its set meets, and the three edges behind the box.
    private func guides(_ r: Read, _ cube: Cube) -> [PageItem.Guide] {
        var out: [PageItem.Guide] = []
        let page = V2(Double(width) / scale, 1), size = 0.6
        func towards(_ p: V2, _ v: V3) -> V2 { normalize(V2(v.x, v.y) - p * v.z) }
        for f in 0..<3 {
            for e in r.edges[f] {
                let v = r.aims[f], u = towards((e.a + e.b) / 2, v), back = dot(u, e.b - e.a) < 0
                var end = (back ? e.a : e.b) + u * size
                // Stop at the point itself.
                if abs(v.z) > 1e-9 { let p = V2(v.x, v.y) / v.z; if distance(p, e.b) < size { end = p } }
                end = simd_clamp(end, V2(-0.4, -0.4), page + V2(0.4, 0.4))
                out.append(PageItem.Guide([back ? e.b : e.a, end], f))
            }
        }
        // The hidden corner: from the three corners that are not joined to the near one, along the third direction of each.
        func meet(_ a: V2, _ u: V2, _ b: V2, _ v: V2) -> V2? { let k = cross2(u, v); return abs(k) < 0.05 ? nil : a + u * (cross2(b - a, v) / k) }
        let from = [(1, 2), (3, 0), (5, 1)].map { (p: cube.outline[$0.0], u: towards(cube.outline[$0.0], r.aims[$0.1]), family: $0.1) }
        let all = [(0, 1), (1, 2), (0, 2)].compactMap { meet(from[$0.0].p, from[$0.0].u, from[$0.1].p, from[$0.1].u) }
        if all.count > 1 {
            let c = all.reduce(V2.zero, +) / Double(all.count)
            if all.allSatisfy({ distance($0, c) < 0.05 }) { out += from.map { PageItem.Guide([$0.p, c], $0.family, isHidden: true) } }
        }
        return out
    }
}
