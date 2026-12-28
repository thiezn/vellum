import Foundation
import Geometry
import simd

/// Joins the construction forms into one simplified body: a smooth union of distances, turned into a mesh.
enum BlendedBody {
    static func mesh(_ solids: [Solid], cell: Float, blend: Float, cuts: [CutPlane]) -> Mesh {
        guard !solids.isEmpty else { return Mesh() }
        let boxes = solids.map(\.box), pad = blend + cell * 2
        let lo = boxes.reduce(boxes[0].lo) { simd_min($0, $1.lo) } - pad, hi = boxes.reduce(boxes[0].hi) { simd_max($0, $1.hi) } + pad
        let size = SIMD3<Int32>((hi - lo) / cell) &+ 2, nx = Int(size.x), ny = Int(size.y), nz = Int(size.z)
        // Which forms melt into each other. Others only touch: a hand on a knee stays a hand on a knee.
        let anatomy = Anatomy.shared
        let near: [[Int]] = solids.indices.map { i in
            let a = solids[i], side = a.mass.hasSuffix(".L") ? ".L" : a.mass.hasSuffix(".R") ? ".R" : ""
            let joins = anatomy.mass(a.mass)?.joins ?? []
            return solids.indices.filter { j in
                let b = solids[j]
                if i == j { return false }
                if a.mass == b.mass { return abs((a.id.last?.wholeNumberValue ?? 0) - (b.id.last?.wholeNumberValue ?? 0)) == 1 }
                func fits(_ joins: [String], _ side: String, _ other: Solid) -> Bool { joins.contains { $0 == other.mass || $0 + side == other.mass } }
                let sideB = b.mass.hasSuffix(".L") ? ".L" : b.mass.hasSuffix(".R") ? ".R" : ""
                let joined = fits(joins, side, b) || fits(anatomy.mass(b.mass)?.joins ?? [], sideB, a)
                // Only the first phalanx grows out of the palm.
                return joined && ![a, b].contains { ($0.id.last?.wholeNumberValue ?? 1) > 1 }
            }
        }
        var field = [Float](repeating: .infinity, count: nx * ny * nz)
        struct Grid: @unchecked Sendable { var p: UnsafeMutablePointer<Float> }
        field.withUnsafeMutableBufferPointer { b in
            let g = Grid(p: b.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: nz) { z in
                var d = [Float](repeating: .infinity, count: solids.count)
                for y in 0..<ny { for x in 0..<nx {
                    let p = lo + F3(Float(x), Float(y), Float(z)) * cell
                    var touched = false
                    for i in solids.indices {
                        let b = boxes[i]
                        let outside = simd_max(simd_max(b.lo - p, p - b.hi), .zero)
                        if outside.max() < pad { d[i] = solids[i].distance(p); touched = true } else { d[i] = .infinity }
                    }
                    guard touched else { continue }
                    var best = Float.infinity
                    for i in solids.indices where d[i] < pad {
                        var f = d[i]
                        for j in near[i] where d[j] < pad {
                            let k = min(blend, reach(solids[i], solids[j])), h = max(k - abs(f - d[j]), 0) / k
                            f = min(f, d[j]) - h * h * k / 4
                        }
                        best = min(best, f)
                    }
                    g.p[(z * ny + y) * nx + x] = best
                } }
            }
        }
        var mesh = net(field, nx, ny, nz, lo, cell)
        for c in cuts { mesh = mesh.cut(by: c) }
        return mesh
    }

    /// Small forms blend over a short distance.
    private static func reach(_ a: Solid, _ b: Solid) -> Float {
        func small(_ s: Solid) -> Double { s.rings.map { min(length($0.u), length($0.v)) }.max() ?? 0.01 }
        return Float(min(small(a), small(b)) * 0.9)
    }

    /// Naive surface nets: one vertex in every cell that the surface crosses.
    private static func net(_ f: [Float], _ nx: Int, _ ny: Int, _ nz: Int, _ lo: F3, _ cell: Float) -> Mesh {
        func at(_ x: Int, _ y: Int, _ z: Int) -> Float { min(f[(z * ny + y) * nx + x], 10 * cell) }
        var index = [Int32](repeating: -1, count: nx * ny * nz), points: [F3] = [], quads: [SIMD4<Int32>] = []
        for z in 0..<(nz - 1) { for y in 0..<(ny - 1) { for x in 0..<(nx - 1) {
            var v = [Float](repeating: 0, count: 8), mask = 0
            for c in 0..<8 { v[c] = at(x + (c & 1), y + ((c >> 1) & 1), z + (c >> 2)); if v[c] < 0 { mask |= 1 << c } }
            guard mask != 0, mask != 255 else { continue }
            var sum = F3.zero, n: Float = 0
            for a in 0..<8 { for bit in [1, 2, 4] where a & bit == 0 {
                let b = a | bit
                guard (v[a] < 0) != (v[b] < 0) else { continue }
                let t = v[a] / (v[a] - v[b]), pa = F3(Float(a & 1), Float((a >> 1) & 1), Float(a >> 2)), pb = F3(Float(b & 1), Float((b >> 1) & 1), Float(b >> 2))
                sum += pa + (pb - pa) * t
                n += 1
            } }
            index[(z * ny + y) * nx + x] = Int32(points.count)
            points.append(lo + (F3(Float(x), Float(y), Float(z)) + sum / n) * cell)
        } } }
        for z in 1..<(nz - 1) { for y in 1..<(ny - 1) { for x in 1..<(nx - 1) {
            let inside = at(x, y, z) < 0
            func i(_ x: Int, _ y: Int, _ z: Int) -> Int32 { index[(z * ny + y) * nx + x] }
            func face(_ q: SIMD4<Int32>, _ flip: Bool) { if q.min() >= 0 { quads.append(flip ? SIMD4(q.w, q.z, q.y, q.x) : q) } }
            if inside != (at(x + 1, y, z) < 0) { face(SIMD4(i(x, y - 1, z - 1), i(x, y, z - 1), i(x, y, z), i(x, y - 1, z)), !inside) }
            if inside != (at(x, y + 1, z) < 0) { face(SIMD4(i(x - 1, y, z - 1), i(x - 1, y, z), i(x, y, z), i(x, y, z - 1)), !inside) }
            if inside != (at(x, y, z + 1) < 0) { face(SIMD4(i(x - 1, y - 1, z), i(x, y - 1, z), i(x, y, z), i(x - 1, y, z)), !inside) }
        } } }
        // Even out the steps of the grid.
        var surface = QuadSurface(points: points, quads: quads)
        for _ in 0..<6 {
            var sum = [F3](repeating: .zero, count: surface.points.count), n = [Float](repeating: 0, count: sum.count)
            for q in quads { let c = (surface.points[Int(q.x)] + surface.points[Int(q.y)] + surface.points[Int(q.z)] + surface.points[Int(q.w)]) / 4; for k in 0..<4 { sum[Int(q[k])] += c; n[Int(q[k])] += 1 } }
            for v in sum.indices where n[v] > 0 { surface.points[v] = simd_mix(surface.points[v], sum[v] / n[v], F3(repeating: 0.6)) }
        }
        return surface.mesh
    }
}

extension ResolvedFigure {
    /// All construction forms as one simplified body.
    public func blended() -> Mesh {
        let isSmall = spec.part != .body
        return BlendedBody.mesh(solids(), cell: isSmall ? (spec.part == .bust ? 0.007 : 0.003) : 0.012, blend: isSmall ? 0.02 : 0.06, cuts: cuts)
    }
}
