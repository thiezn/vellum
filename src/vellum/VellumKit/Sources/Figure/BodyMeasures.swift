import Foundation
import Geometry
import simd

/// Lengths of an upright body, counted in heads as in a drawing lesson.
public struct BodyMeasures: Sendable, Hashable {
    /// Crown to sole, in metres.
    public var height: Double
    /// Crown to chin, in metres.
    public var head: Double
    /// Places along the height, from the crown down, in head lengths.
    public var levels: [Level]
    /// Widths in head heights.
    public var shoulders: Double, hips: Double
    public var heads: Double { height / head }
    /// Around the waist and the hips, in metres.
    public var waist: Double, seat: Double

    public struct Level: Sendable, Hashable, Identifiable {
        public var name: String
        public var heads: Double
        public var id: String { name }
    }

    public static func of(_ shape: BodyShape) -> BodyMeasures {
        // Upright, so that all lengths are vertical. The arms hang at the sides.
        var pose = Pose()
        for s in Side.allCases { pose[.shoulder, s] = JointAngles(bend: 0, spread: 6) }
        let r = ResolvedFigure(FigureSpec(shape: shape, pose: pose)), v = r.vertices
        let sole = Double(v.map(\.y).min() ?? 0)
        func mark(_ id: String) -> V3 { AnatomyMap.shared.marks.first { $0.id == id }?.point.on(v).double ?? .zero }
        func joint(_ bone: String) -> V3 { r.segment(bone).origin }
        let top = Double(v.map(\.y).max() ?? 0), head = top - mark("chin").y
        func level(_ name: String, _ y: Double) -> Level { Level(name: name, heads: (top - y) / head) }
        let levels = [
            level("Chin", mark("chin").y), level("Pit of the neck", mark("pit").y), level("Nipples", mark("nipple").y), level("Navel", mark("navel").y),
            level("Hip joints", joint("upperleg01.L").y), level("Knees", joint("lowerleg01.L").y), level("Soles", sole),
        ]
        func width(_ a: String) -> Double { abs(mark(a).x) * 2 / head }
        // A tape measure lies on the outermost points of a slice. The arms are left out.
        let model = BodyModel.shared, isArm = model.boneNames.map { n in ["upperarm", "lowerarm", "wrist", "finger", "metacarpal", "clavicle"].contains { n.hasPrefix($0) } }
        let trunk = v.indices.filter { i in
            let s = Int(model.skinStart[i])..<Int(model.skinStart[i + 1])
            return s.reduce(Float(0)) { $0 + (isArm[Int(model.skinBones[$1])] ? model.skinWeights[$1] : 0) } < 0.5
        }.map { v[$0].double }
        func around(_ y: Double) -> Double {
            let h = Poser.hull(trunk.filter { abs($0.y - y) < 0.012 }.map { V2($0.x, $0.z) })
            return h.count < 3 ? 0 : zip(h, h.dropFirst() + h.prefix(1)).reduce(0) { $0 + distance($1.0, $1.1) }
        }
        let hip = joint("upperleg01.L").y, navel = mark("navel").y
        let waist = around(navel), seat = stride(from: hip - 0.1, through: hip + 0.08, by: 0.01).map(around).max() ?? 0
        return BodyMeasures(height: top - sole, head: head, levels: levels.filter { $0.heads.isFinite }, shoulders: width("acromion"), hips: width("trochanter"), waist: waist, seat: seat)
    }
}
