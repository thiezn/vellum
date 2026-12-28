import Foundation
import Geometry
import simd

/// A place on the skin that stays with it in every shape and pose: a triangle of the mesh and weights of its corners.
public struct SurfacePoint: Hashable, Sendable {
    public var corners: SIMD3<Int32>
    public var weights: F3
    public func on(_ skin: [F3]) -> F3 { skin[Int(corners.x)] * weights.x + skin[Int(corners.y)] * weights.y + skin[Int(corners.z)] * weights.z }
}

/// Finds places on the skin of a reference body by looking at it square on. Landmarks and muscles are written down this
/// way: as distances in centimetres in a front, back or side view of one average body.
public struct SurfaceMap: Sendable {
    public enum View: String, Codable, Sendable, CaseIterable {
        case front, back
        /// The outside and the inside of the body's left.
        case outer, inner
        case top, under
        /// From the front and the left at 45 degrees.
        case corner

        /// Direction from the body to the viewer.
        public var towards: V3 {
            switch self {
            case .front: .zAxis
            case .back: -.zAxis
            case .outer: .xAxis
            case .inner: -.xAxis
            case .top: .yAxis
            case .under: -.yAxis
            case .corner: normalize(V3(1, 0, 1))
            }
        }
        /// The two directions that are measured. In the side views the first is towards the front, so that both read alike.
        public var across: V3 {
            switch self {
            case .front, .back, .top, .under: .xAxis
            case .outer, .inner: .zAxis
            case .corner: normalize(V3(1, 0, -1))
            }
        }
        public var up: V3 { self == .top || self == .under ? .zAxis : .yAxis }
    }

    /// The body that everything is written down on: average, arms a little away from the trunk, palms forward.
    public static let reference: ResolvedFigure = {
        var p = Pose()
        for s in Side.allCases {
            p[.shoulder, s] = JointAngles(spread: 28)
            p[.forearm, s] = JointAngles(twist: -80)
            p[.hip, s] = JointAngles(spread: 8)
        }
        return ResolvedFigure(FigureSpec(pose: p))
    }()

    public let triangles: [SIMD3<Int32>]
    public let skin: [F3]
    /// Looks at the body in a mirror, so that places on the left are found on the right.
    private let mirrored: Bool

    /// Looks only at skin that moves mostly with bones whose names start with one of `bones`, or at all of it.
    public init(bones: [String] = [], mirrored: Bool = false, on figure: ResolvedFigure = SurfaceMap.reference) {
        self.mirrored = mirrored
        let m = figure.model
        skin = figure.vertices
        let set = Set(m.boneNames.indices.filter { i in bones.contains { m.boneNames[i].hasPrefix($0) } })
        let share = bones.isEmpty ? [] : skin.indices.map { v in (Int(m.skinStart[v])..<Int(m.skinStart[v + 1])).reduce(Float(0)) { $0 + (set.contains(Int(m.skinBones[$1])) ? m.skinWeights[$1] : 0) } }
        var t: [SIMD3<Int32>] = []
        for q in m.quads where bones.isEmpty || (0..<4).contains(where: { share[Int(q[$0])] > 0.4 }) {
            t.append(SIMD3(q[0], q[1], q[2]))
            t.append(SIMD3(q[0], q[2], q[3]))
        }
        triangles = t
    }

    /// The skin nearest to the viewer at a point in a view, in metres.
    public func hit(_ view: View, _ p: V2) -> (point: SurfacePoint, position: V3, normal: V3)? {
        let turn = F3(mirrored ? -1 : 1, 1, 1), u = view.across.float * turn, v = view.up.float * turn, w = view.towards.float * turn, q = SIMD2<Float>(p)
        func flat(_ a: F3) -> SIMD2<Float> { SIMD2(dot(a, u), dot(a, v)) - q }
        var best: (Float, SurfacePoint)?
        for t in triangles {
            let a = skin[Int(t.x)], b = skin[Int(t.y)], c = skin[Int(t.z)]
            let pa = flat(a), pb = flat(b), pc = flat(c), lo = simd_min(pa, simd_min(pb, pc)), hi = simd_max(pa, simd_max(pb, pc))
            if lo.x > 0 || lo.y > 0 || hi.x < 0 || hi.y < 0 { continue }
            let x = simd_determinant(simd_float2x2(pb, pc)), y = simd_determinant(simd_float2x2(pc, pa)), z = simd_determinant(simd_float2x2(pa, pb)), sum = x + y + z
            let isInside = (x >= 0 && y >= 0 && z >= 0) || (x <= 0 && y <= 0 && z <= 0)
            guard isInside, abs(sum) > 1e-14 else { continue }
            let k = F3(x, y, z) / sum, at: F3 = a * k.x + b * k.y + c * k.z, d = dot(at, w)
            if d > best?.0 ?? -.infinity { best = (d, SurfacePoint(corners: t, weights: k)) }
        }
        guard let s = best?.1 else { return nil }
        let n = cross(skin[Int(s.corners.y)] - skin[Int(s.corners.x)], skin[Int(s.corners.z)] - skin[Int(s.corners.x)])
        return (s, s.on(skin).double, normalize(n).double)
    }
}
