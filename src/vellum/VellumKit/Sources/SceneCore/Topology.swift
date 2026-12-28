import Foundation
import simd

/// Which triangles share which edges, after joining vertices at the same place.
public struct MeshTopology: Sendable {
    public struct Edge: Sendable {
        public var a: Int
        public var b: Int
        public var left: Int
        /// -1 at an open border.
        public var right: Int
        /// The surface turns a hard corner here.
        public var isCrease: Bool
    }

    /// One position per joined vertex.
    public let points: [F3]
    public let edges: [Edge]
    /// Hard edges joined into runs of joined-vertex numbers. A closed run repeats its first vertex.
    public let creases: [[Int]]
    /// Edge numbers along each run.
    public let creaseEdges: [[Int]]

    public init(_ mesh: Mesh, creaseDegrees: Double = 25) {
        var ids: [SIMD3<Int32>: Int] = [:], points: [F3] = []
        let b = mesh.bounds
        let cell = max((b.max - b.min).max() * 2e-6, 1e-7)
        let weld = mesh.positions.map { p -> Int in
            let q = ((p - b.min) / cell).rounded(.toNearestOrAwayFromZero)
            let k = SIMD3<Int32>(Int32(q.x), Int32(q.y), Int32(q.z))
            if let i = ids[k] { return i }
            ids[k] = points.count
            points.append(p)
            return points.count - 1
        }
        struct Half { var triangle: Int; var na: F3; var nb: F3 }
        var open: [SIMD2<Int32>: Half] = [:], edges: [Edge] = []
        open.reserveCapacity(mesh.triangleCount)
        edges.reserveCapacity(mesh.triangleCount * 3 / 2)
        let limit = Float(cos(creaseDegrees.radians))
        for t in 0..<mesh.triangleCount {
            let v = (0..<3).map { Int(mesh.indices[3 * t + $0]) }, w = v.map { weld[$0] }
            for k in 0..<3 {
                let i = k, j = (k + 1) % 3
                guard w[i] != w[j] else { continue }
                let flipped = w[i] > w[j]
                let (lo, hi) = flipped ? (j, i) : (i, j)
                let key = SIMD2(Int32(w[lo]), Int32(w[hi]))
                let na = mesh.normals[v[lo]], nb = mesh.normals[v[hi]]
                if let other = open.removeValue(forKey: key) {
                    let crease = dot(other.na, na) < limit && dot(other.nb, nb) < limit
                    edges.append(Edge(a: w[lo], b: w[hi], left: other.triangle, right: t, isCrease: crease))
                } else {
                    open[key] = Half(triangle: t, na: na, nb: nb)
                }
            }
        }
        // Dictionary order varies between runs; sort so that the same scene always gives the same strokes.
        for (k, h) in open.sorted(by: { ($0.key.x, $0.key.y) < ($1.key.x, $1.key.y) }) {
            edges.append(Edge(a: Int(k.x), b: Int(k.y), left: h.triangle, right: -1, isCrease: true))
        }
        self.points = points
        self.edges = edges

        // Join hard edges, going straight on and stopping at corners.
        var at: [Int: [Int]] = [:]
        for (i, e) in edges.enumerated() where e.isCrease {
            at[e.a, default: []].append(i)
            at[e.b, default: []].append(i)
        }
        var used = Set<Int>(), runs: [[Int]] = [], runEdges: [[Int]] = []
        func far(_ e: Int, from v: Int) -> Int { edges[e].a == v ? edges[e].b : edges[e].a }
        for start in edges.indices where edges[start].isCrease && !used.contains(start) {
            used.insert(start)
            var chain = [edges[start].a, edges[start].b], chainEdges = [start]
            for _ in 0..<2 {
                while chain.first != chain.last || chain.count < 3 {
                    let end = chain[chain.count - 1], before = points[chain[chain.count - 2]]
                    let direction = normalize(points[end] - before)
                    // Three hard edges at one point is a corner of the form: lines end there.
                    let next = at[end, default: []].filter { !used.contains($0) }
                    guard at[end, default: []].count == 2, let e = next.first, dot(direction, normalize(points[far(e, from: end)] - points[end])) > 0.75 else { break }
                    used.insert(e)
                    chain.append(far(e, from: end))
                    chainEdges.append(e)
                }
                chain.reverse()
                chainEdges.reverse()
            }
            runs.append(chain)
            runEdges.append(chainEdges)
        }
        creases = runs
        creaseEdges = runEdges
    }
}
