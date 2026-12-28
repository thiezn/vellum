import Foundation
import Geometry
import StageEngine
import simd

/// A page to fill with one thing, over and over, without a subject to copy. It shows an example sheet, and any drawing that has
/// the same things on it, wherever they stand and however many there are, can be read from a photograph.
public enum PageTask: String, Codable, Hashable, Sendable, CaseIterable {
    case hatchDirections, hatchStyles, hatchSteps
    case lineRows, dotToDot, fans
    case freeEllipses, ellipseRows, openingEllipses
    case freeBoxes, turnedBoxes, sharedBoxes

    public var kind: PageKind {
        switch self {
        case .hatchDirections, .hatchStyles: .hatching
        case .hatchSteps: .steps
        case .lineRows, .dotToDot: .lines
        case .fans: .fans
        case .freeEllipses, .openingEllipses: .ellipses
        case .ellipseRows: .equalEllipses
        case .freeBoxes, .turnedBoxes: .boxes
        case .sharedBoxes: .sharedBoxes
        }
    }

    /// A lying sheet.
    public static let aspect = 2.0.squareRoot()

    /// The example, in plate units. Every seed gives another sheet.
    public func example(seed: UInt64) -> [Stroke] {
        var rng = SeededRandom(seed: seed &* 31 &+ 7)
        switch self {
        case .hatchDirections:
            return Self.cells(4, 3).flatMap { c in Self.hatch(c, angle: Double(rng.integer(0...11)) * 15, gap: rng.value(0.011...0.018), &rng) }
        case .hatchStyles:
            let turn = rng.value(35...55)
            return Self.cells(4, 2).enumerated().flatMap { i, c -> [Stroke] in
                let gap = i < 4 ? 0.021 : 0.014
                return switch i % 4 {
                case 0: Self.hatch(c, angle: turn, gap: gap, &rng)
                case 1: Self.hatch(c, angle: turn, gap: gap * 1.3, &rng) + Self.hatch(c, angle: turn + 70, gap: gap * 1.3, &rng)
                case 2: Self.wrapped(c, gap: gap, &rng)
                default: Self.dots(c, gap: gap * 0.95, &rng)
                }
            }
        case .hatchSteps:
            return (0..<2).flatMap { row -> [Stroke] in
                let angle = rng.value(30...60)
                return Self.cells(5, 2)[(row * 5)..<(row * 5 + 5)].enumerated().flatMap { i, c -> [Stroke] in
                    // The first row gets darker by closer lines, the second by more layers.
                    if row == 0 { return Self.hatch(c, angle: angle, gap: [0.03, 0.021, 0.015, 0.0105, 0.0072][i], &rng) }
                    return (0..<(i + 1)).flatMap { k in Self.hatch(c, angle: angle + [0, 65, 32, 100, 130][k], gap: 0.02 - 0.0015 * Double(i), &rng) }
                }
            }
        case .lineRows:
            let turns = [rng.value(-6...6), 90 + rng.value(-6...6), rng.value(35...55) * (rng.chance(0.5) ? 1 : -1)].shuffled(using: &rng)
            return Self.cells(3, 1).enumerated().flatMap { i, c -> [Stroke] in
                let a = turns[i].radians, d = V2(cos(a), sin(a)), n = V2(-d.y, d.x), gap = 0.062
                return stride(from: -0.6, through: 0.6, by: gap).compactMap { s in Self.clip(c.middle + n * s - d, c.middle + n * s + d, c).flatMap { distance($0.0, $0.1) > 0.16 ? Stroke(line: [$0.0, $0.1], role: .contour, weight: 0.65) : nil } }
            }
        case .dotToDot:
            var all: [(V2, V2)] = [], tries = 0
            while all.count < 16, tries < 6000 {
                tries += 1
                let a = V2(rng.value(0.08...(Self.aspect - 0.08)), rng.value(0.08...0.92)), t = rng.value(0...(.pi)), l = rng.value(0.24...0.55), b = a + V2(cos(t), sin(t)) * l
                guard b.x > 0.08, b.x < Self.aspect - 0.08, b.y > 0.08, b.y < 0.92 else { continue }
                let clear = all.allSatisfy { c, d in (0...20).allSatisfy { i in let p = a + (b - a) * (Double(i) / 20), u = d - c, k = (simd_dot(p - c, u) / length_squared(u)).clamped(0, 1); return distance(p, c + u * k) > 0.045 } }
                if clear { all.append((a, b)) }
            }
            return all.flatMap { a, b in [Self.dot(a), Self.dot(b), Stroke(line: [a, b], role: .contour, weight: 0.65)] }
        case .fans:
            return [0.0, 1].flatMap { side -> [Stroke] in
                // Each point stands at an outer edge and sends its lines inwards.
                let p = V2(side == 0 ? 0.08 : Self.aspect - 0.08, rng.value(0.25...0.75)), inward = side == 0 ? 1.0 : -1
                return [Self.dot(p)] + (0..<9).compactMap { i in
                    let a = (-52 + 13 * Double(i) + rng.value(-2...2)).radians, d = V2(cos(a) * inward, sin(a))
                    guard let (_, end) = Self.clip(p, p + d * 0.54, Cell(lo: V2(0.05, 0.06), hi: V2(Self.aspect - 0.05, 0.94))), distance(end, p) > 0.3 else { return nil }
                    return Stroke(line: [p + d * 0.13, end], role: .contour, weight: 0.65)
                }
            }
        case .freeEllipses:
            return Self.cells(5, 3).flatMap { c in Self.ellipse(c.middle, c.size.min() * rng.value(0.4...0.5), rng.value(0.28...0.85), rng.value(-80...80).radians) }
        case .ellipseRows:
            return (0..<4).flatMap { row -> [Stroke] in
                let ratio = rng.value(0.3...0.75), turn = (row % 2 == 0 ? 0 : rng.value(-35...35)).radians
                return Self.cells(7, 4)[(row * 7)..<(row * 7 + 7)].flatMap { Self.ellipse($0.middle, $0.size.min() * 0.47, ratio, turn) }
            }
        case .openingEllipses:
            return (0..<3).flatMap { row -> [Stroke] in
                let turn = row == 0 ? 0.0 : rng.value(-30...30).radians
                return Self.cells(6, 3)[(row * 6)..<(row * 6 + 6)].enumerated().flatMap { i, c in Self.ellipse(c.middle, c.size.min() * 0.44, 0.16 + 0.16 * Double(i), turn) }
            }
        case .freeBoxes:
            let pitch = rng.value(22...34)
            return Self.cells(4, 3).flatMap { c in Self.box(c, yaw: rng.value(20...70), pitch: pitch + rng.value(-4...4), roll: 0, V3(rng.value(0.7...1.2), rng.value(0.6...1.3), rng.value(0.7...1.2))) }
        case .turnedBoxes:
            return Self.cells(4, 3).flatMap { c in Self.box(c, yaw: rng.value(20...70), pitch: rng.value(20...50), roll: rng.value(0...360), V3(rng.value(0.7...1.3), rng.value(0.6...1.3), rng.value(0.7...1.3))) }
        case .sharedBoxes:
            let horizon = rng.value(0.4...0.46), left = V2(-0.75, horizon), right = V2(Self.aspect + 0.75, horizon)
            return Self.cells(4, 3).enumerated().flatMap { i, c -> [Stroke] in
                // A box at eye level shows no top or bottom, so the middle row keeps clear of the horizon.
                var m = c.middle + V2(rng.value(-0.012...0.012), 0)
                if i / 4 == 1 { m.y = horizon + 0.135 }
                if i / 4 == 0 { m.y = min(m.y, horizon - 0.19) }
                if i / 4 == 2 { m.y = max(m.y, horizon + 0.36) }
                let tall = rng.value(0.07...0.11), wide = rng.value(0.075...0.1), deep = rng.value(0.075...0.1), up = m.y > horizon ? -1.0 : 1
                // The near corner that shows three sides: the top one below the horizon, the bottom one above it.
                let near = V2(m.x, m.y - up * -tall / 2), far = V2(m.x, near.y - up * tall)
                func cut(_ p: V2, _ v: V2, _ w: Double) -> V2 { p + (v - p) * (w / abs(v.x - p.x)) }
                let a = cut(near, left, wide), b = cut(near, right, deep), a2 = cut(far, left, wide), b2 = cut(far, right, deep)
                guard let back = Self.meet(a, right, b, left) else { return [] }
                return Self.edges(near, [a, back, b, b2, far, a2])
            }
        }
    }

    // MARK: Pieces

    struct Cell { var lo: V2, hi: V2; var middle: V2 { (lo + hi) / 2 }; var size: V2 { hi - lo } }

    /// Places on the sheet, row by row, with room between them.
    static func cells(_ columns: Int, _ rows: Int) -> [Cell] {
        let m = 0.07, w = (aspect - 2 * m) / Double(columns), h = (1 - 2 * m) / Double(rows), gap = min(w, h) * 0.09 + 0.012
        return (0..<rows).flatMap { r in (0..<columns).map { c in let o = V2(m + Double(c) * w, m + Double(r) * h); return Cell(lo: o + V2(gap, gap), hi: o + V2(w - gap, h - gap)) } }
    }

    private static func clip(_ a: V2, _ b: V2, _ c: Cell) -> (V2, V2)? {
        var lo = 0.0, hi = 1.0
        let d = b - a
        for k in 0..<2 {
            if abs(d[k]) < 1e-12 { if a[k] < c.lo[k] || a[k] > c.hi[k] { return nil }; continue }
            let u = (c.lo[k] - a[k]) / d[k], v = (c.hi[k] - a[k]) / d[k]
            (lo, hi) = (max(lo, min(u, v)), min(hi, max(u, v)))
        }
        return lo < hi ? (a + d * lo, a + d * hi) : nil
    }

    static func hatch(_ c: Cell, angle: Double, gap: Double, _ rng: inout SeededRandom) -> [Stroke] {
        let s = min(c.size.x, c.size.y), box = Cell(lo: c.middle - V2(s, s) / 2, hi: c.middle + V2(s, s) / 2), a = angle.radians, d = V2(cos(a), sin(a)), n = V2(-d.y, d.x)
        return stride(from: -0.75 * s, through: 0.75 * s, by: gap).compactMap { o in
            let m = box.middle + n * (o + rng.value(-0.05...0.05) * gap)
            guard let (p, q) = clip(m - d, m + d, box), distance(p, q) > 0.02 else { return nil }
            return Stroke(line: [p, q], role: .hatch, taper: 0.25)
        }
    }

    /// Lines that bend as if the block were a cylinder.
    private static func wrapped(_ c: Cell, gap: Double, _ rng: inout SeededRandom) -> [Stroke] {
        let s = min(c.size.x, c.size.y) / 2, bulge = s * 0.42
        return stride(from: -s, through: s - bulge, by: gap).map { y in
            let o = y + rng.value(-0.05...0.05) * gap
            return Stroke(line: (0...16).map { i in let u = Double(i) / 8 - 1; return c.middle + V2(u * s, o + bulge * (1 - u * u)) }, role: .hatch, taper: 0.25)
        }
    }

    private static func dots(_ c: Cell, gap: Double, _ rng: inout SeededRandom) -> [Stroke] {
        let s = min(c.size.x, c.size.y) / 2
        return stride(from: -s, through: s, by: gap).enumerated().flatMap { r, y in
            stride(from: -s + (r % 2 == 0 ? 0 : gap / 2), through: s, by: gap).map { x in
                let p = c.middle + V2(x, y) + V2(rng.value(-0.14...0.14), rng.value(-0.14...0.14)) * gap
                return Stroke(line: [p - V2(0.0016, 0.0008), p + V2(0.0016, 0.0008)], role: .hatch, weight: 1.6, taper: 0)
            }
        }
    }

    private static func dot(_ p: V2) -> Stroke { Stroke(line: (0...10).map { i in let a = Double(i) / 10 * 2 * .pi; return p + V2(cos(a), sin(a)) * 0.0028 }, role: .contour, weight: 0.8, taper: 0) }

    private static func ellipse(_ m: V2, _ r: Double, _ ratio: Double, _ turn: Double) -> [Stroke] {
        // A little more than once around, as the hand goes.
        [Stroke(line: (0...70).map { i in let a = Double(i) / 64 * 2 * .pi, p = V2(cos(a) * r, sin(a) * r * ratio); return m + V2(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn)) }, role: .contour, weight: 0.6)]
    }

    private static func meet(_ a: V2, _ b: V2, _ c: V2, _ d: V2) -> V2? {
        let u = b - a, v = d - c, k = cross2(u, v)
        return abs(k) < 1e-12 ? nil : a + u * (cross2(c - a, v) / k)
    }

    /// The nine edges of a box that shows three sides: from the near corner to every other corner of its outline, then the outline.
    private static func edges(_ near: V2, _ outline: [V2]) -> [Stroke] {
        [0, 2, 4].map { Stroke(line: [near, outline[$0]], role: .contour, weight: 0.65) } + (0..<6).map { Stroke(line: [outline[$0], outline[($0 + 1) % 6]], role: .contour, weight: 0.65) }
    }

    private static func box(_ c: Cell, yaw: Double, pitch: Double, roll: Double, _ size: V3) -> [Stroke] {
        let q = simd_quatd(angle: roll.radians, axis: V3(0, 0, 1)) * simd_quatd(angle: pitch.radians, axis: V3(1, 0, 0)) * simd_quatd(angle: yaw.radians, axis: V3(0, 1, 0)), far = 5.2
        // The viewer stands at +z. The near corner is where the three sides meet that face it.
        let axes = [V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)].map { a in let t = q.act(a); return t.z >= 0 ? t : -t }
        let e = zip(axes, [size.x, size.y, size.z]).map { $0 * $1 }, near = (e[0] + e[1] + e[2]) / 2
        func see(_ p: V3) -> V2 { V2(p.x, -p.y) / (far - p.z) }
        let corners = [near - e[1] - e[2] + e[1] + e[2], near - e[0], near - e[0] - e[1], near - e[1], near - e[1] - e[2], near - e[2], near - e[2] - e[0]].map(see)
        let lo = corners.reduce(corners[0]) { simd_min($0, $1) }, hi = corners.reduce(corners[0]) { simd_max($0, $1) }, k = min(c.size.x / (hi.x - lo.x), c.size.y / (hi.y - lo.y)) * 0.94
        let placed = corners.map { c.middle + ($0 - (lo + hi) / 2) * k }
        return edges(placed[0], Array(placed[1...]))
    }
}
