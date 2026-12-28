import Foundation
import simd

/// A half-space cut in the form's local space. Everything on the positive side of the plane is removed.
public struct CutPlane: Codable, Hashable, Sendable {
    public var normal: V3
    public var offset: Double
    public init(normal: V3, offset: Double) {
        self.normal = normalize(normal)
        self.offset = offset
    }
}

/// Triangles with per-corner smooth normals. Hard edges are places where neighbouring triangles disagree on the normal.
public struct Mesh: Sendable, Hashable {
    public var positions: [F3] = []
    public var normals: [F3] = []
    public var indices: [UInt32] = []

    public init() {}
    public init(positions: [F3], normals: [F3], indices: [UInt32]) {
        self.positions = positions
        self.normals = normals
        self.indices = indices
    }

    public var triangleCount: Int { indices.count / 3 }

    public var bounds: (min: F3, max: F3) {
        var lo = F3(repeating: .infinity), hi = F3(repeating: -.infinity)
        for p in positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        return (lo, hi)
    }

    public mutating func append(_ other: Mesh) {
        let base = UInt32(positions.count)
        positions += other.positions
        normals += other.normals
        indices += other.indices.map { $0 + base }
    }

    public mutating func addTriangle(_ a: Int, _ b: Int, _ c: Int) { indices += [UInt32(a), UInt32(b), UInt32(c)] }

    public mutating func addVertex(_ p: V3, _ n: V3) -> Int {
        positions.append(p.float)
        normals.append(n.float)
        return positions.count - 1
    }

    /// A parametric patch. `surface` maps (u, v) in 0...1 to a position and an outward normal, with u × v pointing outward.
    public mutating func addPatch(_ nu: Int, _ nv: Int, _ surface: (Double, Double) -> (V3, V3)) {
        let base = positions.count
        for j in 0...nv {
            for i in 0...nu {
                let (p, n) = surface(Double(i) / Double(nu), Double(j) / Double(nv))
                _ = addVertex(p, n)
            }
        }
        for j in 0..<nv {
            for i in 0..<nu {
                let a = base + j * (nu + 1) + i, b = a + 1, c = a + nu + 1, d = c + 1
                addTriangleIfSolid(a, b, d)
                addTriangleIfSolid(a, d, c)
            }
        }
    }

    private mutating func addTriangleIfSolid(_ a: Int, _ b: Int, _ c: Int) {
        let pa = positions[a], pb = positions[b], pc = positions[c]
        guard length(cross(pb - pa, pc - pa)) > 1e-12 || isApex(b, c) || isApex(a, b) || isApex(a, c) else { return }
        addTriangle(a, b, c)
    }

    /// Two corners at one point with different normals: the tip of a cone. The empty triangle is kept because
    /// an outline has to pass through it to reach the tip.
    private func isApex(_ a: Int, _ b: Int) -> Bool {
        positions[a] == positions[b] && dot(normals[a], normals[b]) < 0.999999
    }

    /// A flat polygon given counter-clockwise as seen from outside. May be concave.
    public mutating func addPolygon(_ points: [V3], normal: V3) {
        let base = positions.count
        for p in points { _ = addVertex(p, normal) }
        let u = anyPerpendicular(to: normal), v = cross(normal, u)
        for t in triangulate(points.map { V2(dot($0, u), dot($0, v)) }) { addTriangle(base + t.0, base + t.1, base + t.2) }
    }

    public func transformed(by t: Transform) -> Mesh {
        var m = self
        let flips = t.scale.x * t.scale.y * t.scale.z < 0
        for i in positions.indices {
            m.positions[i] = t.point(positions[i].double).float
            m.normals[i] = t.normal(normals[i].double).float
        }
        if flips { for t in stride(from: 0, to: indices.count, by: 3) { m.indices.swapAt(t + 1, t + 2) } }
        return m
    }

    /// Remove everything on the positive side of a plane and close the opening with a flat face.
    public func cut(by plane: CutPlane) -> Mesh {
        var out = Mesh()
        var remap = [Int](repeating: -1, count: positions.count)
        let n = plane.normal.float, d = Float(plane.offset)
        let side = positions.map { dot($0, n) - d }
        var segments: [(F3, F3)] = []

        func keep(_ i: Int) -> Int {
            if remap[i] < 0 {
                remap[i] = out.positions.count
                out.positions.append(positions[i])
                out.normals.append(normals[i])
            }
            return remap[i]
        }
        func split(_ i: Int, _ j: Int) -> Int {
            // Always interpolate in the same direction in space, so that neighbouring faces produce exactly the same point.
            let p = positions[i], q = positions[j]
            let (a, b) = (p.x, p.y, p.z) < (q.x, q.y, q.z) ? (i, j) : (j, i)
            let t = side[a] / (side[a] - side[b])
            out.positions.append(simd_mix(positions[a], positions[b], F3(repeating: t)))
            out.normals.append(normalize(simd_mix(normals[a], normals[b], F3(repeating: t))))
            return out.positions.count - 1
        }

        for t in stride(from: 0, to: indices.count, by: 3) {
            let v = (0..<3).map { Int(indices[t + $0]) }
            var polygon: [Int] = [], crossing: [Int] = []
            for k in 0..<3 {
                let a = v[k], b = v[(k + 1) % 3]
                if side[a] <= 0 { polygon.append(keep(a)) }
                if (side[a] <= 0) != (side[b] <= 0) {
                    let s = split(a, b)
                    polygon.append(s)
                    crossing.append(s)
                }
            }
            for k in 1..<max(polygon.count - 1, 1) { out.addTriangleIfSolid(polygon[0], polygon[k], polygon[k + 1]) }
            if crossing.count == 2 {
                segments.append((out.positions[crossing[0]], out.positions[crossing[1]]))
            }
        }
        for loop in chainLoops(segments) where loop.count >= 3 {
            var points = loop.map(\.double)
            var area = V3.zero
            for i in points.indices { area += cross(points[i], points[(i + 1) % points.count]) }
            if dot(area, plane.normal) < 0 { points.reverse() }
            out.addPolygon(points, normal: plane.normal)
        }
        return out
    }
}

/// Ear clipping. Returns index triples, counter-clockwise.
func triangulate(_ p: [V2]) -> [(Int, Int, Int)] {
    var ring = Array(p.indices), out: [(Int, Int, Int)] = []
    var area = 0.0
    for i in p.indices { area += cross2(p[i], p[(i + 1) % p.count]) }
    if area < 0 { ring.reverse() }
    var stuck = 0, i = 0
    while ring.count > 3 && stuck < ring.count {
        let n = ring.count
        let a = ring[(i + n - 1) % n], b = ring[i % n], c = ring[(i + 1) % n]
        let turn = cross2(p[b] - p[a], p[c] - p[b])
        let isEar = turn > 1e-14 && !ring.contains { k in
            k != a && k != b && k != c
                && cross2(p[b] - p[a], p[k] - p[a]) >= 0 && cross2(p[c] - p[b], p[k] - p[b]) >= 0 && cross2(p[a] - p[c], p[k] - p[c]) >= 0
        }
        // Points along a straight side are kept: dropping them would leave gaps against the neighbouring face.
        if isEar {
            out.append((a, b, c))
            ring.remove(at: i % n)
            stuck = 0
            // Skip ahead so that fans do not degenerate into slivers.
            i = (i + 1) % ring.count
        } else {
            stuck += 1
            i = (i + 1) % n
        }
    }
    if ring.count == 3 { out.append((ring[0], ring[1], ring[2])) }
    return out
}

/// Joins loose segments into closed loops or open chains by matching end points.
public func chainLoops(_ segments: [(F3, F3)], tolerance: Float = 1e-5) -> [[F3]] {
    func key(_ p: F3) -> SIMD3<Int32> {
        let q = (p / tolerance).rounded(.toNearestOrAwayFromZero)
        return SIMD3<Int32>(Int32(clamping: Int(q.x)), Int32(clamping: Int(q.y)), Int32(clamping: Int(q.z)))
    }
    var ends: [SIMD3<Int32>: [Int]] = [:]
    let real = segments.filter { distance($0.0, $0.1) > tolerance }
    for (i, s) in real.enumerated() {
        ends[key(s.0), default: []].append(i)
        ends[key(s.1), default: []].append(i)
    }
    // Neighbouring cells are searched too, because equal points can round to different cells.
    func neighbour(of p: F3, unused: [Bool]) -> Int? {
        let k = key(p)
        for dx in Int32(-1)...1 { for dy in Int32(-1)...1 { for dz in Int32(-1)...1 {
            if let i = ends[k &+ SIMD3(dx, dy, dz)]?.first(where: { unused[$0] }) { return i }
        } } }
        return nil
    }
    var unused = [Bool](repeating: true, count: real.count), out: [[F3]] = []
    for start in real.indices where unused[start] {
        unused[start] = false
        var chain = [real[start].0, real[start].1]
        for _ in 0..<2 {
            while let next = neighbour(of: chain[chain.count - 1], unused: unused) {
                unused[next] = false
                let s = real[next], end = chain[chain.count - 1]
                chain.append(distance(s.0, end) < distance(s.1, end) ? s.1 : s.0)
            }
            chain.reverse()
        }
        if chain.count > 2 && distance(chain[0], chain[chain.count - 1]) < tolerance * 4 { chain.removeLast() }
        out.append(chain)
    }
    return out
}
