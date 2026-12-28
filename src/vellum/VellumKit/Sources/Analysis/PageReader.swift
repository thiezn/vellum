import CoreGraphics
import Foundation
import Geometry
import StageEngine
import simd

/// One thing found on a page of practice: a block of hatching, a line, an ellipse or a box. Places are in page units: the page is 1 high.
public struct PageItem: Codable, Hashable, Sendable, Identifiable {
    public enum Verdict: String, Codable, Sendable { case great, fine, improve, unread }
    /// A line that the drawing itself asks for, such as an edge carried on to its vanishing point.
    public struct Guide: Codable, Hashable, Sendable {
        public var points: [V2]
        /// Guides that belong together have the same number.
        public var family: Int
        public var isHidden = false
        public init(_ points: [V2], _ family: Int, isHidden: Bool = false) { (self.points, self.family, self.isHidden) = (points, family, isHidden) }
    }

    public var id: Int
    /// Its outline, to tap and to light up.
    public var region: [V2]
    /// The error against what a careful hand may miss: below 1 is good. Nil when it was found but could not be read.
    public var error: Double?
    public var title: String
    public var statement: String
    public var advice: String
    public var marks: [Finding.Mark] = []
    public var guides: [Guide] = []
    /// How dark a block is, 0 to 1.
    public var tone: Double?

    public var verdict: Verdict { error.map { $0 < 0.6 ? .great : $0 > 1 ? .improve : .fine } ?? .unread }
    public var centre: V2 { region.reduce(V2.zero, +) / Double(max(region.count, 1)) }
    /// Whether a place lies in the outline or close to it. Lines are thin, so a finger needs some room.
    public func distance(to p: V2) -> Double {
        var isInside = false, near = Double.infinity
        for (a, b) in zip(region, region.dropFirst() + region.prefix(1)) {
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { isInside.toggle() }
            let d = b - a, t = (dot(p - a, d) / max(length_squared(d), 1e-12)).clamped(0, 1)
            near = min(near, simd.distance(p, a + d * t))
        }
        return isInside ? 0 : near
    }
}

/// What was found on a page, in reading order.
public struct PageReading: Codable, Hashable, Sendable {
    public var kind: PageKind
    public var items: [PageItem]
    public var remarks: [String] = []

    public var great: [PageItem] { items.filter { $0.verdict == .great }.sorted { ($0.error ?? 9) < ($1.error ?? 9) } }
    public var improve: [PageItem] { items.filter { $0.verdict == .improve }.sorted { ($0.error ?? 0) > ($1.error ?? 0) } }
    public var noun: (one: String, many: String) {
        switch kind {
        case .hatching, .steps: ("block", "blocks")
        case .lines, .fans: ("line", "lines")
        case .ellipses, .equalEllipses: ("ellipse", "ellipses")
        case .boxes, .sharedBoxes: ("box", "boxes")
        }
    }
    public var summary: String {
        guard !items.isEmpty else { return "No \(noun.many) were found on this page." }
        let a = great.count, b = improve.count, all = items.count == 1 ? "One \(noun.one)." : "\(items.count) \(noun.many)."
        let good = a == 0 ? "" : a == items.count && a > 1 ? " All of them are very good." : " \(a) \(a == 1 ? "is" : "are") very good."
        let less = b == 0 ? "" : " \(b) could be better."
        return all + good + less
    }
}

/// Reads a straightened page without knowing what exactly was drawn on it, only what kind of thing.
public enum PageReader {
    @concurrent public static func read(_ page: CGImage, as kind: PageKind) async -> PageReading {
        guard let map = InkMap(page, side: 1500), map.extent != nil else { return PageReading(kind: kind, items: [], remarks: ["The page looks empty."]) }
        let sheet = InkSheet(map)
        var out = switch kind {
        case .hatching, .steps: PageReading(kind: kind, items: sheet.blocks(asSteps: kind == .steps))
        case .lines, .fans: PageReading(kind: kind, items: sheet.lines(asFans: kind == .fans))
        case .ellipses, .equalEllipses: PageReading(kind: kind, items: sheet.ellipses(alike: kind == .equalEllipses))
        case .boxes, .sharedBoxes: PageReading(kind: kind, items: sheet.boxes(shared: kind == .sharedBoxes))
        }
        for i in out.items.indices { out.items[i].id = i }
        if out.items.isEmpty { out.remarks.append("Nothing on this page looks like \(out.noun.many). Check the corners of the page, and leave some paper free around each one.") }
        let lost = out.items.count { $0.verdict == .unread }
        if lost > 0 { out.remarks.append("\(lost) could not be read, because lines are missing or run into something else.") }
        return out
    }
}

func whole(_ v: Double) -> String { "\(Int(abs(v).rounded()))" }

/// The ink of a page, with the tools to take it apart.
struct InkSheet {
    let map: InkMap
    let width: Int, height: Int
    /// Ink darker than this belongs to a drawn line.
    let least: Double

    init(_ m: InkMap) {
        map = m
        (width, height) = (m.width, m.height)
        let strong = stride(from: 0, to: m.ink.count, by: 5).map { m.ink[$0] }.filter { $0 > 0.05 }.sorted()
        // Half as dark as a usual line on this page, so that a faint hand is read as well as a heavy one.
        least = strong.isEmpty ? 0.1 : (strong[strong.count * 3 / 4] * 0.4).clamped(0.055, 0.22)
    }

    /// Pixels per page height.
    var scale: Double { Double(height) }
    func place(_ i: Int) -> V2 { V2(Double(i % width) + 0.5, Double(i / width) + 0.5) / scale }

    /// Grows a mask by `r` pixels in every direction, or shrinks it when `r` is negative.
    func grown(_ a: [Bool], by r: Int) -> [Bool] {
        guard r != 0 else { return a }
        let n = abs(r), full = r < 0
        func pass(_ a: [Bool], _ count: Int, _ rows: Int, _ at: (Int, Int) -> Int) -> [Bool] {
            var out = a
            for j in 0..<rows {
                var sum = 0
                for i in 0..<min(n, count) where a[at(i, j)] != full { sum += 1 }
                for i in 0..<count {
                    if i + n < count, a[at(i + n, j)] != full { sum += 1 }
                    if i - n - 1 >= 0, a[at(i - n - 1, j)] != full { sum -= 1 }
                    out[at(i, j)] = (sum > 0) != full
                }
            }
            return out
        }
        return pass(pass(a, width, height) { $1 * width + $0 }, height, width) { $0 * width + $1 }
    }

    /// Pixels that hang together, each group by itself. What touches the edge of the page is table or shadow.
    func groups(_ mask: [Bool], atLeast n: Int) -> [[Int]] {
        var seen = [Bool](repeating: false, count: mask.count), out: [[Int]] = []
        let m = height / 90
        for s in mask.indices where mask[s] && !seen[s] {
            var part = [s], k = 0, isAtEdge = false
            seen[s] = true
            while k < part.count {
                let i = part[k], x = i % width, y = i / width
                k += 1
                if x < m || y < m || x >= width - m || y >= height - m { isAtEdge = true }
                for v in max(y - 1, 0)...min(y + 1, height - 1) { for u in max(x - 1, 0)...min(x + 1, width - 1) { let j = v * width + u; if mask[j], !seen[j] { seen[j] = true; part.append(j) } } }
            }
            if part.count >= n, !isAtEdge { out.append(part) }
        }
        return out
    }

    var inked: [Bool] { map.ink.map { $0 > least } }

    static func hull(_ points: [V2]) -> [V2] {
        let p = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard p.count > 2 else { return p }
        func half(_ a: some Sequence<V2>) -> [V2] {
            var h: [V2] = []
            for q in a { while h.count > 1, cross2(h[h.count - 1] - h[h.count - 2], q - h[h.count - 2]) <= 0 { h.removeLast() }; h.append(q) }
            return h.dropLast()
        }
        return half(p) + half(p.reversed())
    }
    /// The outline of a group, from the ends of its rows.
    func hull(_ part: [Int]) -> [V2] {
        var ends: [Int: (Int, Int)] = [:]
        for i in part { let y = i / width, x = i % width, e = ends[y] ?? (x, x); ends[y] = (min(e.0, x), max(e.1, x)) }
        return Self.hull(ends.flatMap { y, e in [V2(Double(e.0) + 0.5, Double(y) + 0.5) / scale, V2(Double(e.1) + 0.5, Double(y) + 0.5) / scale] })
    }
    /// Rows from the top, each from the left.
    static func inReadingOrder(_ items: [PageItem]) -> [PageItem] {
        let heights = items.map { i in (i.region.map(\.y).max() ?? 0) - (i.region.map(\.y).min() ?? 0) }.sorted(), step = max(heights.isEmpty ? 0 : heights[heights.count / 2] * 0.6, 0.03)
        var rows: [[PageItem]] = []
        for i in items.sorted(by: { $0.centre.y < $1.centre.y }) { if let last = rows.last?.last, i.centre.y - last.centre.y < step { rows[rows.count - 1].append(i) } else { rows.append([i]) } }
        return rows.flatMap { $0.sorted { $0.centre.x < $1.centre.x } }
    }

    // MARK: Straight pieces

    /// A straight line laid through the ink near `a` to `b`. `share` says how much of it is really there, `rms` how unsteady it is.
    struct Fit { var a: V2, b: V2, share: Double, rms: Double, tone: Double }
    func fit(_ a: V2, _ b: V2, reach: Double) -> Fit? {
        let d = b - a, long = length(d)
        guard long > 0.012 else { return nil }
        let n = V2(-d.y, d.x) / long, count = max(Int(long * scale / 3), 14)
        var found: [(q: Double, off: Double, w: Double)] = []
        for i in 0..<count {
            let q = 0.08 + 0.84 * Double(i) / Double(count - 1), p = a + d * q
            var best = (off: 0.0, v: 0.0), s = -reach
            while s <= reach { let v = map.ink(at: p + n * s) * (1 - 0.5 * abs(s) / reach); if v > best.v { best = (s, v) }; s += 0.6 / scale }
            if best.v > least * 0.55 { found.append((q, best.off, min(best.v, 0.4))) }
        }
        guard found.count > count / 3 else { return nil }
        var u = 0.0, slope = 0.0, rms = 0.0
        for round in 0..<5 {
            var w = 1e-9, x = 0.0, y = 0.0, xx = 0.0, xy = 0.0
            let soft = round == 0 ? 1.0 : 6e-6
            for f in found { let r = f.off - u - slope * f.q, k = f.w / (1 + r * r / soft); w += k; x += k * f.q; y += k * f.off; xx += k * f.q * f.q; xy += k * f.q * f.off }
            let det = w * xx - x * x
            guard det > 1e-14 else { return nil }
            slope = (w * xy - x * y) / det
            u = (y - slope * x) / w
        }
        let near = found.filter { abs($0.off - u - slope * $0.q) < 0.0035 }
        rms = (near.reduce(0) { $0 + pow($1.off - u - slope * $1.q, 2) } / Double(max(near.count, 1))).squareRoot()
        return Fit(a: a + n * u, b: b + n * (u + slope), share: Double(near.count) / Double(count), rms: rms, tone: near.reduce(0) { $0 + $1.w } / Double(max(near.count, 1)))
    }

    /// The line and direction of the ink at every pixel: how much it looks like a line, and which way it runs (0 to pi).
    func directions(_ r: Int) -> (angle: [Double], clear: [Double]) {
        let soft = InkMap.blurred(map.ink, width, height, 1), n = soft.count
        var xx = [Double](repeating: 0, count: n), yy = xx, xy = xx
        for y in 1..<(height - 1) { for x in 1..<(width - 1) {
            let i = y * width + x, gx = soft[i + 1] - soft[i - 1], gy = soft[i + width] - soft[i - width]
            (xx[i], yy[i], xy[i]) = (gx * gx, gy * gy, gx * gy)
        } }
        (xx, yy, xy) = (InkMap.blurred(xx, width, height, r), InkMap.blurred(yy, width, height, r), InkMap.blurred(xy, width, height, r))
        var angle = [Double](repeating: 0, count: n), clear = angle
        for i in 0..<n {
            let a = xx[i] - yy[i], b = 2 * xy[i], sum = xx[i] + yy[i]
            // The gradient stands across the line.
            var t = atan2(b, a) / 2 + .pi / 2
            if t >= .pi { t -= .pi }
            angle[i] = t
            clear[i] = sum > 1e-7 ? (a * a + b * b).squareRoot() / sum : 0
        }
        return (angle, clear)
    }
}

/// Smallest turn between two directions of lines, 0 to pi / 2.
func lineTurn(_ a: Double, _ b: Double) -> Double { let d = abs(a - b).truncatingRemainder(dividingBy: .pi); return min(d, .pi - d) }
