import Foundation
import Geometry
import simd

/// Takes the pinches out of a posed skin.
///
/// Moving skin with its bones alone folds it like paper at a raised shoulder or a bent wrist. This smooths the posed
/// skin and then puts back the detail that the same smoothing takes from the body at rest, measured in a frame that
/// turns with the skin (Mancewicz et al., Delta Mush, 2014). Where the skin moves as one piece nothing changes.
struct SkinRelaxation: Sendable {
    private let model: BodyModel
    /// Neighbours of each vertex, and how strongly it is smoothed.
    private let start: [Int32], near: [Int32], strength: [Float]
    private let detail: [F3]
    private static let rounds = 16

    init(_ model: BodyModel, rest: [F3]) {
        self.model = model
        (start, near, strength) = Self.net(of: model)
        let smooth = Self.smoothed(rest, start, near, strength)
        let frames = Self.frames(smooth, model.quads, start, near)
        detail = rest.indices.map { frames[$0].transpose * (rest[$0] - smooth[$0]) }
    }

    func relaxed(_ skin: [F3]) -> [F3] {
        let smooth = Self.smoothed(skin, start, near, strength), frames = Self.frames(smooth, model.quads, start, near)
        return skin.indices.map { smooth[$0] + frames[$0] * detail[$0] }
    }

    private static func net(of model: BodyModel) -> ([Int32], [Int32], [Float]) {
        let n = model.skinStart.count - 1
        var around = [[Int32]](repeating: [], count: n)
        for q in model.quads { for k in 0..<4 {
            let a = Int(q[k]), b = q[(k + 1) & 3]
            if !around[a].contains(b) { around[a].append(b) }
            if !around[Int(b)].contains(Int32(a)) { around[Int(b)].append(Int32(a)) }
        } }
        var start: [Int32] = [0], near: [Int32] = [], strength: [Float] = []
        for v in 0..<n {
            near += around[v]
            start.append(Int32(near.count))
            // Fingers, toes and the face are small: a little goes a long way there.
            var fine: Float = 0
            for i in Int(model.skinStart[v])..<Int(model.skinStart[v + 1]) {
                let b = model.boneNames[Int(model.skinBones[i])]
                if ["finger", "toe", "metacarpal", "eye", "head"].contains(where: b.hasPrefix) { fine += model.skinWeights[i] }
            }
            strength.append(0.55 - 0.43 * min(fine, 1))
        }
        return (start, near, strength)
    }

    private static func smoothed(_ p: [F3], _ start: [Int32], _ near: [Int32], _ strength: [Float]) -> [F3] {
        var a = p, b = p
        for _ in 0..<rounds {
            for v in a.indices {
                let lo = Int(start[v]), hi = Int(start[v + 1])
                guard hi > lo else { continue }
                var sum = F3.zero
                for i in lo..<hi { sum += a[Int(near[i])] }
                b[v] = a[v] + (sum / Float(hi - lo) - a[v]) * strength[v]
            }
            swap(&a, &b)
        }
        return a
    }

    private static func frames(_ p: [F3], _ quads: [SIMD4<Int32>], _ start: [Int32], _ near: [Int32]) -> [simd_float3x3] {
        var normals = [F3](repeating: .zero, count: p.count)
        for q in quads {
            let n = cross(p[Int(q[2])] - p[Int(q[0])], p[Int(q[3])] - p[Int(q[1])])
            for k in 0..<4 { normals[Int(q[k])] += n }
        }
        return p.indices.map { v in
            let l = length(normals[v])
            guard l > 0, start[v + 1] > start[v] else { return matrix_identity_float3x3 }
            let n = normals[v] / l, e = p[Int(near[Int(start[v])])] - p[v], t = e - n * dot(e, n), m = length(t)
            guard m > 1e-9 else { return matrix_identity_float3x3 }
            return simd_float3x3(t / m, cross(n, t / m), n)
        }
    }
}
