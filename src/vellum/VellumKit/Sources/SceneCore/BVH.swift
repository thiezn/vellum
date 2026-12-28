import Geometry
import Foundation
import simd

/// One node, laid out so that it can be handed to the GPU unchanged.
public struct BVHNode: Sendable, BitwiseCopyable {
    /// xyz: lower corner. w: first triangle (leaf) or left child (inner), as raw bits.
    public var lower: SIMD4<Float>
    /// xyz: upper corner. w: triangle count, 0 for inner nodes, as raw bits.
    public var upper: SIMD4<Float>
    var first: Int { Int(lower.w.bitPattern) }
    var count: Int { Int(upper.w.bitPattern) }
}

public struct Hit: Sendable {
    public var distance: Float
    public var triangle: Int
    public var u: Float
    public var v: Float
}

/// Bounding volume hierarchy over triangles, built with a binned surface-area heuristic.
public struct BVH: Sendable {
    public private(set) var nodes: [BVHNode] = []
    /// Triangle numbers in leaf order.
    public private(set) var order: [UInt32] = []
    /// Corner and two edge vectors per triangle, in leaf order.
    private var corners: [(F3, F3, F3)] = []

    public init(positions: [F3], indices: [UInt32]) {
        let count = indices.count / 3
        guard count > 0 else { return }
        var lows = [F3](), highs = [F3](), centres = [F3]()
        lows.reserveCapacity(count); highs.reserveCapacity(count); centres.reserveCapacity(count)
        for t in 0..<count {
            let a = positions[Int(indices[3 * t])], b = positions[Int(indices[3 * t + 1])], c = positions[Int(indices[3 * t + 2])]
            lows.append(simd_min(a, simd_min(b, c)))
            highs.append(simd_max(a, simd_max(b, c)))
            centres.append((lows[t] + highs[t]) / 2)
        }
        order = (0..<UInt32(count)).map { $0 }
        nodes.reserveCapacity(count)
        nodes.append(BVHNode(lower: .zero, upper: .zero))
        var stack = [(node: 0, first: 0, count: count)]
        while let job = stack.popLast() {
            var lo = F3(repeating: .infinity), hi = -lo, clo = lo, chi = hi
            for i in job.first..<(job.first + job.count) {
                let t = Int(order[i])
                lo = simd_min(lo, lows[t]); hi = simd_max(hi, highs[t])
                clo = simd_min(clo, centres[t]); chi = simd_max(chi, centres[t])
            }
            func leaf() {
                nodes[job.node] = BVHNode(lower: SIMD4(lo, Float(bitPattern: UInt32(job.first))), upper: SIMD4(hi, Float(bitPattern: UInt32(job.count))))
            }
            let extent = chi - clo
            let axis = extent.x > extent.y ? (extent.x > extent.z ? 0 : 2) : (extent.y > extent.z ? 1 : 2)
            guard job.count > 4, extent[axis] > 1e-9 else { leaf(); continue }

            let bins = 12
            var binLo = [F3](repeating: F3(repeating: .infinity), count: bins), binHi = [F3](repeating: F3(repeating: -.infinity), count: bins)
            var binCount = [Int](repeating: 0, count: bins)
            let k = Float(bins) * 0.9999 / extent[axis]
            func bin(_ t: Int) -> Int { Int((centres[t][axis] - clo[axis]) * k) }
            for i in job.first..<(job.first + job.count) {
                let t = Int(order[i]), b = bin(t)
                binCount[b] += 1
                binLo[b] = simd_min(binLo[b], lows[t]); binHi[b] = simd_max(binHi[b], highs[t])
            }
            func area(_ a: F3, _ b: F3) -> Float { let d = simd_max(b - a, .zero); return d.x * d.y + d.y * d.z + d.z * d.x }
            var best = Float.infinity, split = 0
            for s in 1..<bins {
                var l = (F3(repeating: .infinity), F3(repeating: -.infinity), 0), r = l
                for b in 0..<s where binCount[b] > 0 { l = (simd_min(l.0, binLo[b]), simd_max(l.1, binHi[b]), l.2 + binCount[b]) }
                for b in s..<bins where binCount[b] > 0 { r = (simd_min(r.0, binLo[b]), simd_max(r.1, binHi[b]), r.2 + binCount[b]) }
                guard l.2 > 0, r.2 > 0 else { continue }
                let cost = area(l.0, l.1) * Float(l.2) + area(r.0, r.1) * Float(r.2)
                if cost < best { best = cost; split = s }
            }
            guard split > 0 else { leaf(); continue }
            let mid = order[job.first..<(job.first + job.count)].partition { bin(Int($0)) >= split }
            let left = nodes.count
            nodes.append(BVHNode(lower: .zero, upper: .zero))
            nodes.append(BVHNode(lower: .zero, upper: .zero))
            nodes[job.node] = BVHNode(lower: SIMD4(lo, Float(bitPattern: UInt32(left))), upper: SIMD4(hi, 0))
            stack.append((left, job.first, mid - job.first))
            stack.append((left + 1, mid, job.first + job.count - mid))
        }
        corners = order.map { t in
            let a = positions[Int(indices[3 * Int(t)])]
            return (a, positions[Int(indices[3 * Int(t) + 1])] - a, positions[Int(indices[3 * Int(t) + 2])] - a)
        }
    }

    public func closestHit(origin: F3, direction: F3, minDistance: Float = 1e-4, maxDistance: Float = .infinity) -> Hit? {
        var best: Hit?
        traverse(origin, direction, minDistance, maxDistance) { best = $0; return $0.distance }
        return best
    }

    public func isBlocked(origin: F3, direction: F3, minDistance: Float = 1e-4, maxDistance: Float) -> Bool {
        var blocked = false
        traverse(origin, direction, minDistance, maxDistance) { _ in blocked = true; return -1 }
        return blocked
    }

    /// The same, but triangles that `skip` names let the ray through.
    public func isBlocked(origin: F3, direction: F3, minDistance: Float = 1e-4, maxDistance: Float, skipping skip: (Int) -> Bool) -> Bool {
        var blocked = false
        traverse(origin, direction, minDistance, maxDistance) { if skip($0.triangle) { return maxDistance }; blocked = true; return -1 }
        return blocked
    }

    /// Every crossing along the ray, nearest first. Used to count layers and to draw through forms.
    public func allHits(origin: F3, direction: F3, minDistance: Float = 1e-4, maxDistance: Float = .infinity) -> [Hit] {
        var hits: [Hit] = []
        traverse(origin, direction, minDistance, maxDistance) { hits.append($0); return maxDistance }
        return hits.sorted { $0.distance < $1.distance }
    }

    /// Calls `accept` for hits nearer than the current limit; it returns the new limit.
    @inline(__always)
    private func traverse(_ o: F3, _ d: F3, _ tMin: Float, _ tMax: Float, _ accept: (Hit) -> Float) {
        guard !nodes.isEmpty else { return }
        // Rays along an axis would give 0 × infinity on a box face, so nudge zero components.
        let inv = 1 / d.replacing(with: 1e-20, where: abs(d) .< 1e-20)
        var limit = tMax
        withUnsafeTemporaryAllocation(of: Int.self, capacity: 128) { stack in
            nodes.withUnsafeBufferPointer { nodes in
                corners.withUnsafeBufferPointer { corners in
                    func entry(_ n: BVHNode) -> Float {
                        let a = (F3(n.lower.x, n.lower.y, n.lower.z) - o) * inv, b = (F3(n.upper.x, n.upper.y, n.upper.z) - o) * inv
                        let near = simd_min(a, b).max(), far = simd_max(a, b).min()
                        return near <= far && far >= 0 && near < limit ? near : .infinity
                    }
                    var top = 0
                    stack[0] = 0
                    top = 1
                    while top > 0 {
                        top -= 1
                        let n = nodes[stack[top]]
                        if entry(n) == .infinity { continue }
                        if n.count == 0 {
                            let l = n.first, a = entry(nodes[l]), b = entry(nodes[l + 1])
                            let (near, far) = a <= b ? (l, l + 1) : (l + 1, l)
                            if max(a, b) < .infinity { stack[top] = far; top += 1 }
                            if min(a, b) < .infinity { stack[top] = near; top += 1 }
                            continue
                        }
                        for i in n.first..<(n.first + n.count) {
                            let (p, e1, e2) = corners[i]
                            let h = cross(d, e2), det = dot(e1, h)
                            if abs(det) < 1e-14 { continue }
                            let f = 1 / det, s = o - p, u = f * dot(s, h)
                            // A hair of overlap, so that rays cannot slip between neighbouring triangles.
                            if u < -1e-6 || u > 1.000001 { continue }
                            let q = cross(s, e1), v = f * dot(d, q)
                            if v < -1e-6 || u + v > 1.000001 { continue }
                            let t = f * dot(e2, q)
                            if t > tMin && t < limit {
                                limit = accept(Hit(distance: t, triangle: Int(order[i]), u: u, v: v))
                                if limit < 0 { return }
                            }
                        }
                    }
                }
            }
        }
    }
}
