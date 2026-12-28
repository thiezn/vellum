import Foundation
import Geometry
import simd

/// A piece of cloth that has come to rest. It is worked out once on the GPU and then kept as a shape, so that every drawing,
/// picture, print and export shows the same folds.
public struct ClothSpec: Codable, Hashable, Sendable {
    /// Places of the weave, across and down.
    public let columns: Int, rows: Int
    /// The last column joins the first, as in a skirt.
    public let isTube: Bool
    /// In metres.
    public let thickness: Double
    /// Where the cloth is held, in local space: folds start there.
    public let anchors: [V3]
    public let style: DrapeStyle
    /// The form that the cloth was laid over or is worn by.
    public var owner: Int?
    private let low: V3, step: Double
    /// Three 16-bit numbers for each place, row by row.
    private let places: Data

    public init(columns: Int, rows: Int, isTube: Bool, thickness: Double, points: [V3], anchors: [V3], style: DrapeStyle) {
        (self.columns, self.rows, self.isTube, self.thickness, self.anchors, self.style) = (columns, rows, isTube, thickness, anchors, style)
        let lo = points.reduce(points[0]) { simd_min($0, $1) }, hi = points.reduce(points[0]) { simd_max($0, $1) }, step = max((hi - lo).max() / 65_535, 1e-9)
        (low, self.step) = (lo, step)
        var bytes = Data(capacity: points.count * 6)
        for p in points { for i in 0..<3 { let v = UInt16(((p[i] - lo[i]) / step).rounded().clamped(0, 65_535)); bytes.append(UInt8(v & 255)); bytes.append(UInt8(v >> 8)) } }
        places = bytes
    }

    /// The length down the cloth, which is what a cloth is asked for by: the size of a sheet, or the drop of a skirt.
    public var size: Double {
        let p = points, c = columns / 2
        guard p.count == columns * rows, rows > 1 else { return 1 }
        return (1..<rows).reduce(0) { $0 + distance(p[$1 * columns + c], p[($1 - 1) * columns + c]) }
    }
    public var fabric: Fabric { Fabric.allCases.min { abs($0.thickness - thickness) < abs($1.thickness - thickness) } ?? .linen }

    /// The same cloth with some body, for others to fall on. A real sheet is too thin to stop anything between two steps.
    func thickened(to t: Double) -> ClothSpec { ClothSpec(columns: columns, rows: rows, isTube: isTube, thickness: max(thickness, t), points: points, anchors: anchors, style: style) }

    public var points: [V3] {
        let n = columns * rows
        guard places.count == n * 6 else { return [] }
        return places.withUnsafeBytes { b -> [V3] in
            func number(_ k: Int) -> Double { Double(Int(b[k * 2]) + Int(b[k * 2 + 1]) * 256) * step }
            return (0..<n).map { i in low + V3(number(i * 3), number(i * 3 + 1), number(i * 3 + 2)) }
        }
    }

    /// Neighbours pull each place towards their middle; the hem stays where it is.
    private func smooth(_ from: [V3], passes: Int) -> [V3] {
        var p = from
        let w = columns, h = rows
        for _ in 0..<passes {
            var q = p
            for y in 0..<h { for x in 0..<w {
                let isHem = y == 0 || y == h - 1 || (!isTube && (x == 0 || x == w - 1))
                if isHem { continue }
                let l = p[y * w + (x + w - 1) % w], r = p[y * w + (x + 1) % w], u = p[(y - 1) * w + x], d = p[(y + 1) * w + x]
                q[y * w + x] = p[y * w + x] * 0.5 + (l + r + u + d) * 0.125
            } }
            p = q
        }
        return p
    }

    /// A crest or a hollow of a fold.
    public struct Fold: Sendable {
        public var points: [(position: V3, normal: V3)]
        /// Towards the side of the normals, or away from it.
        public var isCrest: Bool
        /// Length in metres times how sharply it bends.
        public var weight: Double
    }

    /// Lines along the folds, strongest first. In local space.
    public func folds() -> [Fold] {
        let w = columns, h = rows, real = smooth(points, passes: 2), p = smooth(real, passes: 3)
        guard p.count == w * h, w > 8, h > 8 else { return [] }
        func index(_ x: Int, _ y: Int) -> Int? { y < 0 || y >= h ? nil : isTube ? y * w + (x + w) % w : x < 0 || x >= w ? nil : y * w + x }
        let ways = [(1, 0), (0, 1), (1, 1), (1, -1)]
        var normal = [V3](repeating: .yAxis, count: w * h), bend = [Double](repeating: 0, count: w * h), way = [Int](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x, a = p[index(x + 1, y) ?? i] - p[index(x - 1, y) ?? i], b = p[index(x, y + 1) ?? i] - p[index(x, y - 1) ?? i], n = cross(b, a)
            normal[i] = length(n) > 1e-12 ? normalize(n) : .yAxis
            for (k, d) in ways.enumerated() {
                guard let u = index(x + d.0 * 2, y + d.1 * 2), let v = index(x - d.0 * 2, y - d.1 * 2) else { continue }
                let reach = (distance(p[u], p[i]) + distance(p[v], p[i])) / 2, c = dot(p[u] + p[v] - p[i] * 2, normal[i]) / max(reach * reach, 1e-9)
                if abs(c) > abs(bend[i]) { (bend[i], way[i]) = (c, k) }
            }
        } }
        // Where the cloth bends more than on both sides, across the fold.
        var isLine = [Bool](repeating: false, count: w * h)
        for y in 1..<(h - 1) { for x in 0..<w {
            let i = y * w + x, d = ways[way[i]]
            guard abs(bend[i]) > 7, let u = index(x + d.0, y + d.1), let v = index(x - d.0, y - d.1) else { continue }
            isLine[i] = abs(bend[i]) >= abs(bend[u]) && abs(bend[i]) > abs(bend[v]) && bend[u] * bend[i] > 0 && bend[v] * bend[i] > 0
        } }
        var used = [Bool](repeating: false, count: w * h), out: [Fold] = []
        for i in (0..<(w * h)).filter({ isLine[$0] }).sorted(by: { abs(bend[$0]) > abs(bend[$1]) }) where !used[i] {
            used[i] = true
            func walk(_ from: Int, _ first: V3?) -> [Int] {
                var line: [Int] = [], at = from, ahead = first
                while true {
                    var best: (Int, Double)?
                    // Gaps of one place are bridged.
                    for dy in -2...2 { for dx in -2...2 where dx != 0 || dy != 0 {
                        guard let j = index(at % w + dx, at / w + dy), isLine[j], !used[j], bend[j] * bend[i] > 0 else { continue }
                        let d = p[j] - p[at], l = length(d), turn = ahead.map { dot($0, d / l) } ?? 1
                        let across = ways[way[at]], side = normalize(p[index(at % w + across.0, at / w + across.1) ?? at] - p[at] + V3(1e-9, 0, 0))
                        guard turn > 0.5, abs(dot(side, d / l)) < 0.85 else { continue }
                        let cost = l * (2.2 - turn)
                        if cost < best?.1 ?? .infinity { best = (j, cost) }
                    } }
                    guard let (j, _) = best else { return line }
                    let d = normalize(p[j] - p[at])
                    ahead = normalize((ahead ?? d) * 0.5 + d * 0.5)
                    used[j] = true
                    line.append(j)
                    at = j
                }
            }
            let one = walk(i, nil), back = one.first.map { normalize(p[i] - p[$0]) }, two = walk(i, back), line = two.reversed() + [i] + one
            guard line.count > 6 else { continue }
            // On the real cloth: the smoothed one lies below its crests.
            // The highest bend lies between the threads: a parabola through three places finds it.
            var q = line.map { k -> V3 in
                let d = ways[way[k]]
                guard let u = index(k % w + d.0, k / w + d.1), let v = index(k % w - d.0, k / w - d.1) else { return real[k] }
                let a = abs(bend[u]), b = abs(bend[k]), c = abs(bend[v]), under = a - 2 * b + c, t = abs(under) > 1e-9 ? (0.5 * (c - a) / under).clamped(-0.5, 0.5) : 0
                return real[k] + (t > 0 ? real[u] - real[k] : real[k] - real[v]) * t
            }
            for _ in 0..<4 { let r = q; for k in 1..<(q.count - 1) { q[k] = r[k] * 0.5 + (r[k - 1] + r[k + 1]) * 0.25 } }
            let long = zip(q, q.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }, sharp = line.reduce(0) { $0 + min(abs(bend[$1]), 60) } / Double(line.count)
            let isCrest = bend[i] < 0
            out.append(Fold(points: zip(q, line).map { ($0 + normal[$1] * (thickness / 2 + 0.003), normal[$1]) }, isCrest: isCrest, weight: long * sharp))
        }
        return out.sorted { $0.weight > $1.weight }
    }

    /// Two sides with a hem between them, so that the cloth has an inside and an outside like any other form.
    public func mesh(detail: Int = 96) -> Mesh {
        var p = points
        guard columns > 2, rows > 2, p.count == columns * rows else { return Mesh() }
        var w = columns, h = rows
        func column(_ x: Int, _ n: Int) -> Int { isTube ? (x + n) % n : min(max(x, 0), n - 1) }
        // Takes out the last tremble of single threads.
        p = smooth(p, passes: 2)
        if detail < 40 {
            let xs = Array(stride(from: 0, to: isTube ? w : w - 1, by: 2)) + (isTube ? [] : [w - 1]), ys = Array(stride(from: 0, to: h - 1, by: 2)) + [h - 1]
            p = ys.flatMap { y in xs.map { x in p[y * w + x] } }
            (w, h) = (xs.count, ys.count)
        }
        if detail >= 90 {
            // Twice as fine, along curves through the places, so that sharp folds have a round edge.
            func between(_ a: V3, _ b: V3, _ c: V3, _ d: V3) -> V3 { (b + c) * 0.5625 - (a + d) * 0.0625 }
            let w2 = isTube ? w * 2 : w * 2 - 1
            var wide = [V3](repeating: .zero, count: w2 * h)
            for y in 0..<h { for x in 0..<w {
                func at(_ k: Int) -> V3 { p[y * w + column(k, w)] }
                wide[y * w2 + x * 2] = at(x)
                if x * 2 + 1 < w2 { wide[y * w2 + x * 2 + 1] = between(at(x - 1), at(x), at(x + 1), at(x + 2)) }
            } }
            let h2 = h * 2 - 1
            var fine = [V3](repeating: .zero, count: w2 * h2)
            for y in 0..<h { for x in 0..<w2 {
                func at(_ k: Int) -> V3 { wide[min(max(k, 0), h - 1) * w2 + x] }
                fine[y * 2 * w2 + x] = at(y)
                if y + 1 < h { fine[(y * 2 + 1) * w2 + x] = between(at(y - 1), at(y), at(y + 1), at(y + 2)) }
            } }
            (p, w, h) = (fine, w2, h2)
        }
        var normals = [V3](repeating: .yAxis, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let a = p[y * w + column(x + 1, w)] - p[y * w + column(x - 1, w)], b = p[min(y + 1, h - 1) * w + x] - p[max(y - 1, 0) * w + x], n = cross(b, a)
            normals[y * w + x] = length(n) > 1e-12 ? normalize(n) : .yAxis
        } }
        var m = Mesh()
        m.positions.reserveCapacity(w * h * 2)
        for (v, n) in zip(p, normals) { _ = m.addVertex(v + n * thickness / 2, n) }
        for (v, n) in zip(p, normals) { _ = m.addVertex(v - n * thickness / 2, -n) }
        let back = w * h, across = isTube ? w : w - 1
        for y in 0..<(h - 1) { for x in 0..<across {
            let a = y * w + x, b = y * w + (x + 1) % w, c = a + w, d = b + w
            // Along the shorter diagonal the folds stay smooth.
            if distance_squared(p[a], p[d]) < distance_squared(p[b], p[c]) {
                m.addTriangle(a, c, d); m.addTriangle(a, d, b)
                m.addTriangle(back + a, back + d, back + c); m.addTriangle(back + a, back + b, back + d)
            } else {
                m.addTriangle(a, c, b); m.addTriangle(b, c, d)
                m.addTriangle(back + a, back + b, back + c); m.addTriangle(back + b, back + d, back + c)
            }
        } }
        func hem(_ line: [Int], _ inward: (Int) -> V3, closed: Bool) {
            let first = m.positions.count
            for i in line { let out = normalize(p[i] - inward(i)); _ = m.addVertex(p[i] + normals[i] * thickness / 2, out); _ = m.addVertex(p[i] - normals[i] * thickness / 2, out) }
            for k in 0..<(closed ? line.count : line.count - 1) {
                let a = first + k * 2, b = first + (k + 1) % line.count * 2, out = m.normals[a].double, face = cross((m.positions[b] - m.positions[a]).double, (m.positions[a + 1] - m.positions[a]).double)
                if dot(face, out) > 0 { m.addTriangle(a, b, a + 1); m.addTriangle(b, b + 1, a + 1) } else { m.addTriangle(a, a + 1, b); m.addTriangle(b, a + 1, b + 1) }
            }
        }
        hem((0..<w).map { $0 }, { p[$0 + w] }, closed: isTube)
        hem((0..<w).map { (h - 1) * w + $0 }, { p[$0 - w] }, closed: isTube)
        if !isTube {
            hem((0..<h).map { $0 * w }, { p[$0 + 1] }, closed: false)
            hem((0..<h).map { $0 * w + w - 1 }, { p[$0 - 1] }, closed: false)
        }
        return m
    }
}

/// How a cloth is held.
public enum DrapeStyle: String, Codable, Hashable, Sendable, CaseIterable {
    /// A sheet dropped over a form.
    case cover
    /// Held at one point.
    case onePoint
    /// Held at two points, with slack between them.
    case twoPoints
    /// Around the waist of a figure.
    case skirt
    /// Around the neck of a figure, open at the front.
    case cape
    /// Over the legs of a seated figure.
    case lap

    public var title: String {
        switch self { case .cover: "Over the form"; case .onePoint: "From one point"; case .twoPoints: "Between two points"; case .skirt: "Skirt"; case .cape: "Cape"; case .lap: "Over the lap" }
    }
    public var needsFigure: Bool { [.skirt, .cape, .lap].contains(self) }
}

/// How a cloth resists bending, and how heavy it hangs.
public enum Fabric: String, Codable, Hashable, Sendable, CaseIterable {
    case silk, linen, wool
    public var title: String { rawValue.capitalized }
    public var thickness: Double { switch self { case .silk: 0.003; case .linen: 0.004; case .wool: 0.006 } }
    /// In newtons per metre between places two threads apart.
    public var stiffness: Double { switch self { case .silk: 0.02; case .linen: 0.12; case .wool: 0.5 } }
    /// In kilograms per square metre.
    public var weight: Double { switch self { case .silk: 0.08; case .linen: 0.2; case .wool: 0.45 } }
}
