import Foundation
import Geometry
import simd

// Lines and ellipses.
extension InkSheet {
    struct Segment {
        var a: V2, b: V2
        /// Middle of the ink along the line, from a to b.
        var path: [V2]
        var direction: V2 { normalize(b - a) }
        var long: Double { distance(a, b) }
    }

    /// Lines that may cross: ink grows into a line as long as it keeps running the same way.
    func segments(atLeast shortest: Double) -> [Segment] {
        let (angle, clear) = directions(max(height / 350, 2)), ink = inked
        var used = [Bool](repeating: false, count: ink.count), out: [Segment] = []
        // A line that touches nothing is one line, however much it bends or shakes.
        for part in groups(grown(ink, by: 1), atLeast: Int(scale * 0.02)) {
            guard let g = segment(part), g.long > 0.04 else { continue }
            let u = g.direction, off = part.map { cross2(u, place($0) - g.a) }
            if (off.max() ?? 1) - (off.min() ?? 0) < 0.012 + g.long * 0.09 { out.append(g); part.forEach { used[$0] = true } }
        }
        // The clearest pixels begin, so that crossings are taken by the lines that pass them.
        let seeds = ink.indices.filter { ink[$0] && clear[$0] > 0.75 }.sorted { clear[$0] > clear[$1] }
        for s in seeds where !used[s] {
            var part = [s], k = 0, c = cos(2 * angle[s]), d = sin(2 * angle[s])
            used[s] = true
            while k < part.count {
                let i = part[k], x = i % width, y = i / width, t = atan2(d, c) / 2
                k += 1
                for v in max(y - 2, 0)...min(y + 2, height - 1) { for u in max(x - 2, 0)...min(x + 2, width - 1) {
                    let j = v * width + u
                    if ink[j], !used[j], clear[j] > 0.35, lineTurn(angle[j], t) < 0.24 { used[j] = true; part.append(j); c += cos(2 * angle[j]); d += sin(2 * angle[j]) }
                } }
            }
            if part.count > Int(scale * 0.02), let g = segment(part) , g.long > 0.02 { out.append(g) }
        }
        // Pieces of one line, cut by a crossing or a gap.
        var i = 0
        out.sort { $0.long > $1.long }
        while i < out.count {
            var j = i + 1, isGrown = false
            while j < out.count {
                let g = out[i], h = out[j], u = g.direction, n = V2(-u.y, u.x)
                let off = max(abs(dot(h.a - g.a, n)), abs(dot(h.b - g.a, n))), s = dot(h.a - g.a, u), t = dot(h.b - g.a, u), lo = min(s, t), hi = max(s, t)
                let gap = max(lo - g.long, -hi)
                if lineTurn(atan2(u.y, u.x), atan2(h.direction.y, h.direction.x)) < 0.16, gap < 0.03, off < 0.004 + 0.05 * max(gap, 0) + g.long * 0.02 {
                    let own = s < t ? h.path : h.path.reversed()
                    let all = (g.path + own).sorted { dot($0 - g.a, u) < dot($1 - g.a, u) }
                    out[i] = Segment(a: all[0], b: all[all.count - 1], path: all)
                    out.remove(at: j)
                    isGrown = true
                } else { j += 1 }
            }
            if !isGrown { i += 1 }
        }
        // A line along the very edge of the page is the edge itself.
        let w = Double(width) / scale, m = 0.022
        return out.filter { g in g.long > shortest && ![(g.a.x, g.b.x), (w - g.a.x, w - g.b.x), (g.a.y, g.b.y), (1 - g.a.y, 1 - g.b.y)].contains { $0.0 < m && $0.1 < m } }
    }

    private func segment(_ part: [Int]) -> Segment? {
        let p = part.map(place), w = part.map { map.ink[$0] }, sum = w.reduce(0, +), m = zip(p, w).reduce(V2.zero) { $0 + $1.0 * $1.1 } / sum
        var xx = 0.0, yy = 0.0, xy = 0.0
        for q in p { let d = q - m; xx += d.x * d.x; yy += d.y * d.y; xy += d.x * d.y }
        let t = atan2(2 * xy, xx - yy) / 2, u = V2(cos(t), sin(t)), n = V2(-u.y, u.x), s = p.map { dot($0 - m, u) }
        guard let lo = s.min(), let hi = s.max(), hi - lo > 0.01 else { return nil }
        // The middle of the ink in short steps along the line.
        let step = 3 / scale, count = max(Int((hi - lo) / step), 3)
        var off = [Double](repeating: 0, count: count), mass = off
        for (i, q) in p.enumerated() { let k = min(Int((s[i] - lo) / (hi - lo) * Double(count)), count - 1); off[k] += dot(q - m, n) * w[i]; mass[k] += w[i] }
        let path = (0..<count).compactMap { k in mass[k] > 0 ? m + u * (lo + (Double(k) + 0.5) / Double(count) * (hi - lo)) + n * (off[k] / mass[k]) : nil }
        guard path.count > 2 else { return nil }
        return Segment(a: path[0], b: path[path.count - 1], path: path)
    }

    // MARK: Lines

    /// How far a line bends to one side, and how much it shakes around that bend, both in page heights.
    private func bend(_ g: Segment) -> (bow: Double, shake: Double) {
        let u = g.direction, n = V2(-u.y, u.x), long = g.long
        // A quadratic through the middle of the ink. The very ends, where a pencil lands and lifts, are left out.
        var m = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 3)
        let p = g.path.map { q in (x: dot(q - g.a, u) / long * 2 - 1, y: dot(q - g.a, n)) }.filter { abs($0.x) < 0.95 }
        guard p.count > 6 else { return (0, 0) }
        for q in p { let row = [1, q.x, q.x * q.x]; for i in 0..<3 { for j in 0..<3 { m[i][j] += row[i] * row[j] }; m[i][3] += row[i] * q.y } }
        guard let c = Aligner.solve(m) else { return (0, 0) }
        let rest = p.map { $0.y - c[0] - c[1] * $0.x - c[2] * $0.x * $0.x }
        return (abs(c[2]), (rest.reduce(0) { $0 + $1 * $1 } / Double(rest.count)).squareRoot())
    }

    func lines(asFans: Bool) -> [PageItem] {
        let all = segments(atLeast: 0.09)
        let points = asFans ? centres(all) : []
        let items = all.map { g -> PageItem in
            let (bow, shake) = bend(g), u = g.direction, n = V2(-u.y, u.x), w = 0.012
            let e = u * 0.008, region = [g.a - e - n * w, g.b + e - n * w, g.b + e + n * w, g.a - e + n * w]
            // A bow is seen against the length; shaking is seen by itself.
            let bowError = bow / g.long / 0.013, shakeError = max(shake - 0.0004, 0) / 0.0011
            var error = max(bowError, shakeError), title: String, statement: String, advice: String
            if error < 1 { (title, statement, advice) = (error < 0.6 ? "Straight and steady" : "Nearly straight", "It stays within \(percent(max(bow, shake) / g.long)) of a straight line.", "Remember how this one felt, and draw the next at the same speed.") } else if bowError > shakeError {
                (title, statement, advice) = ("It bends", "In the middle it is \(percent(bow / g.long)) of its length away from straight.", "Your arm turns around the elbow. Move from the shoulder, or turn the paper so that the bend works against you.")
            } else { (title, statement, advice) = ("It shakes", "It wavers from side to side along the way.", "Draw it faster. Rehearse the movement above the paper, then let go.") }
            var marks = [Finding.Mark(g.path, .drawn), Finding.Mark([g.a, g.b], .right)], guides: [PageItem.Guide] = []
            if asFans, let k = points.indices.min(by: { miss(g, points[$0]) < miss(g, points[$1]) }), miss(g, points[k]) < 0.09 {
                let c = points[k], off = miss(g, c), far = distance((g.a + g.b) / 2, c), turn = asin(min(off / max(far, 0.01), 1)).degrees, m = (g.a + g.b) / 2, d = normalize(c - m)
                // From the end that is nearer to the point, on in the line's own direction.
                let (start, other) = distance(g.a, c) < distance(g.b, c) ? (g.a, g.b) : (g.b, g.a)
                let aimError = off / 0.014
                guides = [PageItem.Guide([start, start + normalize(start - other) * distance(start, c)], 0)]
                marks = [Finding.Mark(g.path, .drawn), Finding.Mark([m - d * g.long / 2, c], .right)]
                if aimError > error || error < 1 {
                    title = aimError < 0.6 ? "Right on the point" : aimError < 1 ? "Close to the point" : "It misses the point"
                    statement = aimError < 0.6 ? "Carried on, it passes through the point where the other lines meet." : "Carried on, it passes the common point at \(percent(off)) of the page's height. A turn of \(max(turn, 0.5).formatted(.number.precision(.fractionLength(turn < 3 ? 1 : 0)).locale(Locale(identifier: "en"))))° puts it right."
                    advice = "Look at the point, not at the pencil. Move over the paper all the way to it before you draw."
                }
                error = max(error, aimError)
            }
            return PageItem(id: 0, region: region, error: error, title: title, statement: statement, advice: advice, marks: marks, guides: guides)
        }
        return Self.inReadingOrder(items)
    }
    private func percent(_ v: Double) -> String { let p = v * 100; return p < 1 ? "\(p.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en"))))%" : "\(whole(p))%" }

    private func miss(_ g: Segment, _ c: V2) -> Double { abs(cross2(g.direction, c - g.a)) }

    /// Points where many lines would meet, found by letting pairs of lines vote.
    private func centres(_ all: [Segment]) -> [V2] {
        var left = all, out: [V2] = []
        while left.count > 3, out.count < 5 {
            var best: (c: V2, own: [Int])?
            for i in left.indices { for j in left.indices where j > i {
                let g = left[i], h = left[j], k = cross2(g.direction, h.direction)
                guard abs(k) > 0.12 else { continue }
                let c = g.a + g.direction * (cross2(h.a - g.a, h.direction) / k)
                guard c.x > -0.5, c.y > -0.5, c.x < Double(width) / scale + 0.5, c.y < 1.5 else { continue }
                // A line does not go through its own end point: the point lies beyond one of its ends.
                let own = left.indices.filter { miss(left[$0], c) < 0.018 && distance((left[$0].a + left[$0].b) / 2, c) > left[$0].long * 0.45 && distance((left[$0].a + left[$0].b) / 2, c) < left[$0].long * 1.6 + 0.2 }
                if own.count > best?.own.count ?? 3 { best = (c, own) }
            } }
            guard let b = best else { break }
            // The place that is nearest to all of its lines, with less say for those that miss.
            var c = b.c
            for _ in 0..<6 {
                var m = simd_double2x2(diagonal: V2(1e-9, 1e-9)), r = V2.zero
                for g in left where miss(g, c) < 0.09 && distance((g.a + g.b) / 2, c) > g.long * 0.45 {
                    let u = g.direction, n = V2(-u.y, u.x), w = 1 / (1 + pow(miss(g, c) / 0.008, 2))
                    m += simd_double2x2(columns: (n * n.x * w, n * n.y * w))
                    r += n * dot(n, g.a) * w
                }
                if abs(m.determinant) > 1e-9 { c = m.inverse * r }
            }
            out.append(c)
            left.removeAll { miss($0, c) < 0.05 && distance(($0.a + $0.b) / 2, c) < $0.long * 1.6 + 0.2 }
        }
        return out
    }

    // MARK: Ellipses

    struct Oval { var centre: V2, long: Double, short: Double, turn: Double; var ratio: Double { short / long } }

    static func oval(_ p: [V2]) -> Oval? {
        guard p.count > 12 else { return nil }
        let m = p.reduce(V2.zero, +) / Double(p.count), k = 1 / max((p.reduce(0) { $0 + length_squared($1 - m) } / Double(p.count)).squareRoot(), 1e-6)
        // a x² + b xy + (1 - a) y² + d x + e y + f = 0, solved for the least square error.
        var r = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 5)
        for q in p { let v = (q - m) * k, row = [v.x * v.x - v.y * v.y, v.x * v.y, v.x, v.y, 1], z = -v.y * v.y; for i in 0..<5 { for j in 0..<5 { r[i][j] += row[i] * row[j] }; r[i][5] += row[i] * z } }
        guard let s = Aligner.solve(r) else { return nil }
        let (a, b, c, d, e, f) = (s[0], s[1], 1 - s[0], s[2], s[3], s[4]), det = 4 * a * c - b * b
        guard det > 1e-6 else { return nil }
        let x = (b * e - 2 * c * d) / det, y = (b * d - 2 * a * e) / det, g = f + (d * x + e * y) / 2, h = ((a - c) * (a - c) + b * b).squareRoot(), l1 = (a + c - h) / 2, l2 = (a + c + h) / 2
        guard -g / l1 > 0, -g / l2 > 0 else { return nil }
        return Oval(centre: m + V2(x, y) / k, long: (-g / l1).squareRoot() / k, short: (-g / l2).squareRoot() / k, turn: atan2(-b, c - a) / 2)
    }

    func ellipses(alike: Bool) -> [PageItem] {
        let parts = groups(grown(inked, by: max(height / 300, 2)), atLeast: Int(scale * scale * 0.0002)), ink = inked
        struct Found { var region: [V2], oval: Oval?, path: [V2], ends: Double, sides: Double, rough: Double, open: Double }
        let found: [Found] = parts.compactMap { part in
            let hull = hull(part), lo = hull.reduce(V2(9, 9)) { simd_min($0, $1) }, hi = hull.reduce(V2(-9, -9)) { simd_max($0, $1) }
            guard (hi - lo).max() > 0.035 else { return nil }
            let p = part.filter { ink[$0] }.map(place)
            guard let first = Self.oval(p), first.long < 0.6, first.long > 0.015 else { return Found(region: hull, oval: nil, path: [], ends: 0, sides: 0, rough: 0, open: 0) }
            // The drawn line, seen from the middle, against the fitted ellipse. The place on the ellipse is given by its own angle.
            let o = first, c = cos(o.turn), s = sin(o.turn), n = 72
            var sum = [Double](repeating: 0, count: n), count = sum
            for q in p {
                let d = q - o.centre, v = V2(c * d.x + s * d.y, -s * d.x + c * d.y) / V2(o.long, o.short), k = Int(((atan2(v.y, v.x) / (2 * .pi) + 1) * Double(n)).rounded()) % n
                sum[k] += length(v)
                count[k] += 1
            }
            // In shares of the ellipse's own width, across the line.
            func reach(_ k: Int) -> Double { let a = Double(k) / Double(n) * 2 * .pi; return o.long * o.short / (pow(o.short * cos(a), 2) + pow(o.long * sin(a), 2)).squareRoot() }
            let off = (0..<n).map { count[$0] > 0 ? (sum[$0] / count[$0] - 1) * reach($0) / (o.long * o.short).squareRoot() : 0 }, gone = count.count { $0 == 0 }
            func mean(_ at: [Int]) -> Double { at.reduce(0) { $0 + off[($1 + n) % n] } / Double(at.count) }
            let ends = mean([-1, 0, 1, n / 2 - 1, n / 2, n / 2 + 1]), sides = mean([n / 8, 3 * n / 8, 5 * n / 8, 7 * n / 8])
            let path = (0...n).compactMap { k -> V2? in
                let j = k % n, a = Double(j) / Double(n) * 2 * .pi
                guard count[j] > 0 else { return nil }
                let v = V2(cos(a) * o.long, sin(a) * o.short) * (sum[j] / count[j])
                return o.centre + V2(c * v.x - s * v.y, s * v.x + c * v.y)
            }
            let isOval = gone < n / 3 && (off.reduce(0) { $0 + $1 * $1 } / Double(n)).squareRoot() < 0.16
            return Found(region: hull, oval: isOval ? o : nil, path: path, ends: ends, sides: sides, rough: (off.reduce(0) { $0 + $1 * $1 } / Double(n)).squareRoot(), open: Double(gone) / Double(n) * 360)
        }
        func curve(_ o: Oval) -> [V2] { (0...72).map { k in let a = Double(k) / 72 * 2 * .pi, v = V2(cos(a) * o.long, sin(a) * o.short); return o.centre + V2(cos(o.turn) * v.x - sin(o.turn) * v.y, sin(o.turn) * v.x + cos(o.turn) * v.y) } }
        let items = found.map { f -> PageItem in
            guard let o = f.oval else { return PageItem(id: 0, region: f.region, error: nil, title: "Not read", statement: "This does not look like one closed ellipse.", advice: "Leave some paper free around each ellipse.") }
            let roughError = max(f.rough - 0.008, 0) / 0.027, openError = f.open / 28
            var error = max(roughError, openError), title: String, statement: String, advice: String
            if error < 1 { (title, statement, advice) = (error < 0.6 ? "A true ellipse" : "Nearly there", "The line stays within \(percent(max(f.rough, 0.01))) of an ellipse.", "Keep the speed the same at the ends.") } else if openError > roughError {
                (title, statement, advice) = ("Not closed", "A gap of \(whole(f.open))° is left open.", "Go around twice without lifting the pencil.")
            } else if f.ends - f.sides > 0.03, o.ratio < 0.85 { (title, statement, advice) = ("Pointed ends", "The ends come out sharper than those of an ellipse.", "Do not stop at the ends. They are round, even when the ellipse is nearly flat.") } else if f.sides - f.ends > 0.03, o.ratio < 0.85 {
                (title, statement, advice) = ("Flat sides", "It looks like a running track: straight along the sides, with ends that turn too fast.", "The line curves everywhere. Nowhere along an ellipse is it straight.")
            } else { (title, statement, advice) = ("Out of round", "The line leaves the ellipse by \(percent(f.rough)) on average.", "Rehearse the movement in the air until it repeats itself, then lower the pencil.") }
            var right = o
            if alike {
                // The others in the same row show what this one should be.
                let row = found.compactMap(\.oval).filter { abs($0.centre.y - o.centre.y) < max(o.long, 0.04) && $0.centre != o.centre }
                if row.count > 1 {
                    func middle(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
                    let ratio = middle(row.map(\.ratio)), long = middle(row.map(\.long)), roundish = ratio > 0.88, turn = middle(row.map { ($0.turn - o.turn).remainder(dividingBy: .pi) })
                    let a = abs(o.ratio - ratio) / 0.09, b = abs(log(o.long / long)) / 0.13, t = roundish ? 0 : abs(turn.degrees) / 8
                    right = Oval(centre: o.centre, long: long, short: long * ratio, turn: roundish ? o.turn : o.turn + turn)
                    if max(a, b, t) > error {
                        error = max(a, b, t)
                        if error > 0.6 {
                            if a >= max(b, t) { (title, statement) = (o.ratio > ratio ? "Rounder than its row" : "Flatter than its row", "It is \(whole(o.ratio * 100))% as high as it is long. The others are about \(whole(ratio * 100))%.") } else if b >= t { (title, statement) = (o.long > long ? "Larger than its row" : "Smaller than its row", "It is \(whole((o.long / long - 1) * 100))% \(o.long > long ? "longer" : "shorter") than the others.") } else { (title, statement) = ("Tilted against its row", "It leans \(whole(turn.degrees))° away from the others.") }
                            advice = "Look at the one before it while you draw, and repeat the same movement."
                        }
                    }
                }
            }
            func axis(_ l: Double, _ t: Double) -> [V2] { let d = V2(cos(t), sin(t)) * l; return [o.centre - d, o.centre + d] }
            return PageItem(id: 0, region: f.region, error: error, title: title, statement: statement, advice: advice, marks: [Finding.Mark(f.path, .drawn), Finding.Mark(curve(right), .right)],
                guides: [PageItem.Guide(axis(o.long * 1.25, o.turn), 0), PageItem.Guide(axis(o.short + o.long * 0.25, o.turn + .pi / 2), 1)])
        }
        return Self.inReadingOrder(items)
    }
}
