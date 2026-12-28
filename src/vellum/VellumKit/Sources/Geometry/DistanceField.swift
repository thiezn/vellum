import Foundation
import simd

/// Distance to the surface of closed meshes on a regular grid, negative inside. Exact near the surface, flat further away.
public struct DistanceField: Sendable {
    public let origin: F3, cell: Float, size: SIMD3<Int32>
    public let values: [Float]
    /// Distances are cut off here.
    public let band: Float

    public init(_ meshes: [Mesh], from lo: V3, to hi: V3, cell: Double) {
        let n = SIMD3<Int32>(Int32(((hi.x - lo.x) / cell).rounded(.up)) + 1, Int32(((hi.y - lo.y) / cell).rounded(.up)) + 1, Int32(((hi.z - lo.z) / cell).rounded(.up)) + 1)
        let o = lo.float, s = Float(cell), nx = Int(n.x), ny = Int(n.y), nz = Int(n.z), count = nx * ny * nz, limit = s * 3.5
        (origin, self.cell, size, band) = (o, s, n, limit)
        var out = [Float](repeating: limit * limit, count: count)
        var inside = [Bool](repeating: false, count: count)
        // Slabs across z are independent of each other.
        out.withUnsafeMutableBufferPointer { d in
            nonisolated(unsafe) let d = d
            DispatchQueue.concurrentPerform(iterations: nz) { z in
                let pz = o.z + Float(z) * s
                for m in meshes { for t in stride(from: 0, to: m.indices.count, by: 3) {
                    let a = m.positions[Int(m.indices[t])], b = m.positions[Int(m.indices[t + 1])], c = m.positions[Int(m.indices[t + 2])]
                    let l = simd_min(a, simd_min(b, c)) - limit, h = simd_max(a, simd_max(b, c)) + limit
                    if pz < l.z || pz > h.z { continue }
                    let x0 = max(Int(((l.x - o.x) / s).rounded(.up)), 0), x1 = min(Int((h.x - o.x) / s), nx - 1), y0 = max(Int(((l.y - o.y) / s).rounded(.up)), 0), y1 = min(Int((h.y - o.y) / s), ny - 1)
                    guard x0 <= x1, y0 <= y1 else { continue }
                    for y in y0...y1 { for x in x0...x1 {
                        let e = squaredDistance(F3(o.x + Float(x) * s, o.y + Float(y) * s, pz), a, b, c), i = (z * ny + y) * nx + x
                        if e < d[i] { d[i] = e }
                    } }
                } }
            }
        }
        // A place is inside when the surface winds around it. Three directions vote, because a body has small openings at eyes and mouth.
        var votes = [UInt8](repeating: 0, count: count)
        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3, dims = [nx, ny, nz], nu = dims[u], nv = dims[v], na = dims[axis], step = [1, nx, nx * ny]
            var hits = [[(Float, Int8)]](repeating: [], count: nu * nv)
            for m in meshes { for t in stride(from: 0, to: m.indices.count, by: 3) {
                let a = m.positions[Int(m.indices[t])], b = m.positions[Int(m.indices[t + 1])], c = m.positions[Int(m.indices[t + 2])]
                // Shifted a hair, so that no line runs exactly through an edge.
                func flat(_ p: F3) -> SIMD2<Double> { SIMD2(Double((p[u] - o[u]) / s) + 1.7e-4, Double((p[v] - o[v]) / s) + 2.3e-4) }
                let p = flat(a), q = flat(b), r = flat(c), area = (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
                guard abs(area) > 1e-12 else { continue }
                let i0 = max(Int(min(p.x, q.x, r.x).rounded(.up)), 0), i1 = min(Int(max(p.x, q.x, r.x).rounded(.down)), nu - 1), j0 = max(Int(min(p.y, q.y, r.y).rounded(.up)), 0), j1 = min(Int(max(p.y, q.y, r.y).rounded(.down)), nv - 1)
                guard i0 <= i1, j0 <= j1 else { continue }
                for j in j0...j1 { for i in i0...i1 {
                    let g = SIMD2(Double(i), Double(j))
                    let w0 = ((q.x - g.x) * (r.y - g.y) - (q.y - g.y) * (r.x - g.x)) / area, w1 = ((r.x - g.x) * (p.y - g.y) - (r.y - g.y) * (p.x - g.x)) / area, w2 = 1 - w0 - w1
                    guard w0 >= 0, w1 >= 0, w2 >= 0 else { continue }
                    hits[j * nu + i].append((Float(w0) * a[axis] + Float(w1) * b[axis] + Float(w2) * c[axis], area > 0 ? 1 : -1))
                } }
            } }
            for j in 0..<nv { for i in 0..<nu where !hits[j * nu + i].isEmpty {
                let h = hits[j * nu + i].sorted { $0.0 < $1.0 }
                var k = 0, wind = 0
                for x in 0..<na {
                    let at = o[axis] + Float(x) * s
                    while k < h.count, h[k].0 < at { wind += Int(h[k].1); k += 1 }
                    if wind != 0, k < h.count { votes[x * step[axis] + i * step[u] + j * step[v]] += 1 }
                }
            } }
        }
        for i in 0..<count { inside[i] = votes[i] >= 2 }
        values = zip(out, inside).map { $1 ? -$0.squareRoot() : $0.squareRoot() }
    }

    public func callAsFunction(_ p: V3) -> Double {
        let q = (p.float - origin) / cell
        guard q.min() >= 0, q.x < Float(size.x - 1), q.y < Float(size.y - 1), q.z < Float(size.z - 1) else { return Double(band) }
        let i = Int(q.x), j = Int(q.y), k = Int(q.z), f = q - F3(Float(i), Float(j), Float(k)), nx = Int(size.x), ny = Int(size.y)
        func v(_ a: Int, _ b: Int, _ c: Int) -> Float { values[((k + c) * ny + j + b) * nx + i + a] }
        func row(_ b: Int, _ c: Int) -> Float { v(0, b, c) * (1 - f.x) + v(1, b, c) * f.x }
        return Double((row(0, 0) * (1 - f.y) + row(1, 0) * f.y) * (1 - f.z) + (row(0, 1) * (1 - f.y) + row(1, 1) * f.y) * f.z)
    }
}

/// Squared distance from a point to a triangle.
@inline(__always) func squaredDistance(_ p: F3, _ a: F3, _ b: F3, _ c: F3) -> Float {
    let ab = b - a, ac = c - a, ap = p - a, d1 = dot(ab, ap), d2 = dot(ac, ap)
    if d1 <= 0, d2 <= 0 { return length_squared(ap) }
    let bp = p - b, d3 = dot(ab, bp), d4 = dot(ac, bp)
    if d3 >= 0, d4 <= d3 { return length_squared(bp) }
    let vc = d1 * d4 - d3 * d2
    if vc <= 0, d1 >= 0, d3 <= 0 { return length_squared(ap - ab * (d1 / (d1 - d3))) }
    let cp = p - c, d5 = dot(ab, cp), d6 = dot(ac, cp)
    if d6 >= 0, d5 <= d6 { return length_squared(cp) }
    let vb = d5 * d2 - d1 * d6
    if vb <= 0, d2 >= 0, d6 <= 0 { return length_squared(ap - ac * (d2 / (d2 - d6))) }
    let va = d3 * d6 - d5 * d4
    if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 { return length_squared(bp - (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))) }
    let n = cross(ab, ac), h = dot(ap, n)
    return h * h / max(length_squared(n), 1e-20)
}
