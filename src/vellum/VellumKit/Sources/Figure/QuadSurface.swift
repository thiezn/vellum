import Foundation
import Geometry
import simd

/// A surface of four-sided faces, with Catmull-Clark smoothing.
struct QuadSurface {
    var points: [F3]
    var quads: [SIMD4<Int32>]

    /// The faces moved mostly by the given bones.
    func keeping(_ bones: Set<Int>, of model: BodyModel) -> QuadSurface {
        let share = points.indices.map { v in (Int(model.skinStart[v])..<Int(model.skinStart[v + 1])).reduce(Float(0)) { $0 + (bones.contains(Int(model.skinBones[$1])) ? model.skinWeights[$1] : 0) } }
        return QuadSurface(points: points, quads: quads.filter { q in (0..<4).allSatisfy { share[Int(q[$0])] > 0.5 } }).packed
    }

    private var packed: QuadSurface {
        var remap = [Int32](repeating: -1, count: points.count), kept: [F3] = [], out = quads
        for i in out.indices { for k in 0..<4 {
            let v = Int(out[i][k])
            if remap[v] < 0 { remap[v] = Int32(kept.count); kept.append(points[v]) }
            out[i][k] = remap[v]
        } }
        return QuadSurface(points: kept, quads: out)
    }

    /// One Catmull-Clark step. Open borders become smooth curves of their own.
    func smoothed() -> QuadSurface {
        let n = points.count, f = quads.count
        // Edges, found by sorting: faster than a dictionary for tens of thousands of faces.
        var keys: [(key: UInt64, corner: Int32)] = []
        keys.reserveCapacity(f * 4)
        for (i, q) in quads.enumerated() {
            for k in 0..<4 {
                let a = UInt64(q[k]), b = UInt64(q[(k + 1) & 3])
                keys.append((min(a, b) << 32 | max(a, b), Int32(i * 4 + k)))
            }
        }
        keys.sort { $0.key < $1.key }
        var facePoint = [F3](repeating: .zero, count: f)
        for (i, q) in quads.enumerated() { facePoint[i] = (points[Int(q[0])] + points[Int(q[1])] + points[Int(q[2])] + points[Int(q[3])]) / 4 }

        var edgeOfCorner = [Int32](repeating: 0, count: f * 4), edgePoint: [F3] = []
        edgePoint.reserveCapacity(f * 2)
        var faceSum = [F3](repeating: .zero, count: n), edgeSum = faceSum, borderSum = faceSum
        var faces = [Float](repeating: 0, count: n), edges = faces, borders = faces
        for (i, q) in quads.enumerated() { for k in 0..<4 { let v = Int(q[k]); faceSum[v] += facePoint[i]; faces[v] += 1 } }
        var i = 0
        while i < keys.count {
            var j = i + 1
            while j < keys.count, keys[j].key == keys[i].key { j += 1 }
            let a = Int(keys[i].key >> 32), b = Int(keys[i].key & 0xFFFF_FFFF), middle = (points[a] + points[b]) / 2, e = Int32(edgePoint.count)
            for k in i..<j { edgeOfCorner[Int(keys[k].corner)] = e }
            if j - i == 2 {
                edgePoint.append((middle + (facePoint[Int(keys[i].corner) / 4] + facePoint[Int(keys[i + 1].corner) / 4]) / 2) / 2)
            } else {
                edgePoint.append(middle)
                for v in [a, b] { borderSum[v] += middle; borders[v] += 1 }
            }
            for v in [a, b] { edgeSum[v] += middle; edges[v] += 1 }
            i = j
        }
        var out = [F3]()
        out.reserveCapacity(n + edgePoint.count + f)
        for v in 0..<n {
            if borders[v] > 0 {
                out.append(points[v] / 2 + borderSum[v] / (2 * borders[v]))
            } else if faces[v] > 0 {
                let k = faces[v]
                out.append((faceSum[v] / k + 2 * edgeSum[v] / edges[v] + (k - 3) * points[v]) / k)
            } else { out.append(points[v]) }
        }
        out += edgePoint
        out += facePoint
        var next: [SIMD4<Int32>] = []
        next.reserveCapacity(f * 4)
        let edgeBase = Int32(n), faceBase = Int32(n + edgePoint.count)
        for (i, q) in quads.enumerated() {
            let e = (0..<4).map { edgeBase + edgeOfCorner[i * 4 + $0] }, c = faceBase + Int32(i)
            for k in 0..<4 { next.append(SIMD4(q[k], e[k], c, e[(k + 3) & 3])) }
        }
        return QuadSurface(points: out, quads: next)
    }

    /// Triangles with smooth normals. Each quad is split along its shorter diagonal.
    var mesh: Mesh {
        var normals = [F3](repeating: .zero, count: points.count), indices: [UInt32] = []
        indices.reserveCapacity(quads.count * 6)
        for q in quads {
            let a = points[Int(q[0])], b = points[Int(q[1])], c = points[Int(q[2])], d = points[Int(q[3])]
            let n = cross(c - a, d - b)
            for k in 0..<4 { normals[Int(q[k])] += n }
            let v = (UInt32(q[0]), UInt32(q[1]), UInt32(q[2]), UInt32(q[3]))
            if distance_squared(a, c) <= distance_squared(b, d) { indices += [v.0, v.1, v.2, v.0, v.2, v.3] } else { indices += [v.0, v.1, v.3, v.1, v.2, v.3] }
        }
        return Mesh(positions: points, normals: normals.map { let l = length($0); return l > 0 ? $0 / l : F3(0, 1, 0) }, indices: indices)
    }
}
