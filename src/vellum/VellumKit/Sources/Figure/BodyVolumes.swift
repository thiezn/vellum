import Foundation
import Geometry
import simd

/// The body as a few round volumes, fitted to its shape. Used to keep limbs from passing through each other and to find
/// the centre of mass. The construction primitives in the drawings are separate and more careful.
public struct BodyVolumes: Sendable {
    public struct Capsule: Sendable {
        public var name: String
        /// The bone that carries it, and its axis in that bone's `Segment` space.
        public var bone: Int
        public var a: V3, b: V3
        public var radius: Double
        /// How deep others may press into it: flesh gives way.
        public var give: Double
    }
    public let capsules: [Capsule]
    /// Pairs that may not pass through each other.
    let pairs: [(Int, Int)]
    /// Parts of the body with their share of the mass: a line on a bone, and a point along it.
    let masses: [(bone: Int, point: V3, share: Double)]

    /// Points of the sole, on the foot's bone: heel, inner and outer ball. And the tip of the middle toe on its own bone.
    let soles: [Side: (heel: V3, inner: V3, outer: V3, toe: V3)]
    /// Radius of the seat below the hip joints, of the back behind the chest and of the back of the head.
    let seat: Double, back: Double, skull: Double

    init(_ skeleton: Skeleton, vertices: [F3], sex: Double) {
        let model = skeleton.model, rest = skeleton.posed(atRest: true)
        func seg(_ n: String) -> Segment { skeleton.segment(n, in: rest) }
        // Vertices that belong mostly to a set of bones, in one bone's space.
        func skin(_ bones: [String], in s: Segment) -> [V3] {
            let set = Set(bones.map(skeleton.boneIndex))
            return vertices.indices.compactMap { v in
                var share: Float = 0
                for i in Int(model.skinStart[v])..<Int(model.skinStart[v + 1]) where set.contains(Int(model.skinBones[i])) { share += model.skinWeights[i] }
                return share > 0.6 ? s.inverse(vertices[v].double) : nil
            }
        }
        func median(_ x: [Double], _ q: Double = 0.5) -> Double { x.isEmpty ? 0.05 : x.sorted()[Int(Double(x.count - 1) * q)] }
        var out: [Capsule] = [], number: [String: Int] = [:]
        func add(_ name: String, _ bone: String, _ a: V3, _ b: V3, _ r: Double, give: Double) {
            number[name] = out.count
            out.append(Capsule(name: name, bone: skeleton.boneIndex(bone), a: a, b: b, radius: r, give: give))
        }
        /// A flat oval, lying across the trunk.
        func slab(_ name: String, _ bone: String, _ skinned: [String], from lo: Double, to hi: Double, give: Double) {
            let s = seg(bone), p = skin(skinned, in: s).filter { $0.y > lo && $0.y < hi }
            guard let first = p.first else { return }
            let l = p.reduce(first) { simd_min($0, $1) }, h = p.reduce(first) { simd_max($0, $1) }
            let depth = (h.z - l.z) / 2, half = max((h.x - l.x) / 2 - depth, 0.01), z = (l.z + h.z) / 2, y = (lo + hi) / 2
            add(name, bone, V3(-half, y, z), V3(half, y, z), depth, give: give)
        }
        let spine = ["spine01", "spine02", "spine03", "spine04", "spine05", "root", "pelvis.L", "pelvis.R", "clavicle.L", "clavicle.R", "shoulder01.L", "shoulder01.R", "upperleg01.L", "upperleg01.R"]
        let height = (seg("spine01").origin.y - seg("root").origin.y)
        slab("pelvis", "root", spine, from: -height * 0.2, to: height * 0.12, give: 0.025)
        slab("belly", "spine04", spine, from: 0, to: height * 0.2, give: 0.05)
        slab("ribs", "spine02", spine, from: -height * 0.12, to: height * 0.12, give: 0.025)
        slab("chest", "spine01", spine, from: -height * 0.25, to: 0, give: 0.03)
        let head = seg("head"), hp = skin(["head"], in: head)
        let lo = hp.reduce(hp[0]) { simd_min($0, $1) }, hi = hp.reduce(hp[0]) { simd_max($0, $1) }, wide = (hi.x - lo.x) / 2 * 0.95
        add("head", "head", V3(0, lo.y + wide, (lo.z + hi.z) / 2), V3(0, hi.y - wide, (lo.z + hi.z) / 2), wide, give: 0.008)
        add("neck", "neck02", V3(0, -0.03, 0), V3(0, 0.05, 0), median(skin(["neck01", "neck02", "neck03"], in: seg("neck02")).map { length(V2($0.x, $0.z)) }), give: 0.015)

        for side in Side.allCases {
            let s = "." + side.rawValue
            func limb(_ name: String, _ bone: String, _ end: String, _ skinned: [String], give: Double, cover: ClosedRange<Double> = 0...1) {
                let g = seg(bone), l = distance(seg(end).origin, g.origin)
                let r = median(skin(skinned.map { $0 + s }, in: g).filter { $0.y < -l * 0.2 && $0.y > -l * 0.85 }.map { length(V2($0.x, $0.z)) }, 0.6)
                add(name + s, bone, V3(0, -l * cover.lowerBound, 0), V3(0, -l * cover.upperBound, 0), r, give: give)
            }
            limb("arm", "upperarm02" + s, "lowerarm01" + s, ["upperarm01", "upperarm02"], give: 0.02, cover: 0.1...1)
            limb("forearm", "lowerarm01" + s, "wrist" + s, ["lowerarm01", "lowerarm02"], give: 0.01, cover: 0...0.95)
            limb("thigh", "upperleg02" + s, "lowerleg01" + s, ["upperleg01", "upperleg02"], give: 0.03, cover: 0.1...1)
            limb("shank", "lowerleg01" + s, "foot" + s, ["lowerleg01", "lowerleg02"], give: 0.02)
            let hand = seg("wrist" + s), reach = distance(seg("finger3-1" + s).origin, hand.origin)
            add("hand" + s, "wrist" + s, V3(0, -reach * 0.3, 0), V3(0, -reach * 1.15, 0), reach * 0.28, give: 0.012)
            add("fingers" + s, "finger3-2" + s, V3(0, reach * 0.3, 0), V3(0, -reach * 0.35, 0), reach * 0.16, give: 0.012)
            let foot = seg("foot" + s), fp = skin(["foot"] .map { $0 + s }, in: foot), low = fp.map(\.y).min() ?? -0.06, front = fp.map(\.z).max() ?? 0.12, rear = fp.map(\.z).min() ?? -0.05
            add("foot" + s, "foot" + s, V3(0, low + 0.035, rear + 0.035), V3(0, low + 0.035, front), 0.035, give: 0.01)
        }
        capsules = out

        // What can meet what. Neighbours are left out: their joints' limits deal with them.
        var pairs: [(Int, Int)] = []
        func meet(_ a: [String], _ b: [String]) { for x in a { for y in b { if let i = number[x], let j = number[y], i != j { pairs.append((i, j)) } } } }
        for side in Side.allCases {
            let s = "." + side.rawValue, o = "." + (side == .left ? "R" : "L")
            meet(["forearm" + s, "hand" + s, "fingers" + s], ["head", "neck", "chest", "ribs", "belly", "pelvis", "thigh.L", "thigh.R", "shank.L", "shank.R", "foot.L", "foot.R"])
            meet(["arm" + s], ["head", "ribs", "belly", "thigh.L", "thigh.R"])
            meet(["thigh" + s], ["ribs", "chest"])
            meet(["shank" + s, "foot" + s], ["pelvis", "belly", "ribs", "chest", "head", "thigh" + o])
        }
        meet(["arm.L", "forearm.L", "hand.L", "fingers.L"], ["arm.R", "forearm.R", "hand.R", "fingers.R"])
        meet(["thigh.L", "shank.L", "foot.L"], ["thigh.R", "shank.R", "foot.R"])
        self.pairs = pairs

        // Segment masses and centres after de Leva, Adjustments to Zatsiorsky-Seluyanov's segment inertia parameters,
        // Journal of Biomechanics 29, 1996, between the male and female values.
        func mix(_ m: Double, _ f: Double) -> Double { m + (f - m) * sex }
        var masses: [(Int, V3, Double)] = []
        func mass(_ bone: String, _ p: V3, _ m: Double, _ f: Double) { masses.append((skeleton.boneIndex(bone), p, mix(m, f) / 100)) }
        func middle(_ n: String) -> V3 { let c = out[number[n]!]; return (c.a + c.b) / 2 }
        mass("head", middle("head"), 6.94, 6.68)
        mass("spine01", middle("chest"), 15.96, 15.45)
        mass("spine03", V3(0, 0, 0.01), 16.33, 14.65)
        mass("root", middle("pelvis"), 11.17, 12.47)
        for side in Side.allCases {
            let s = "." + side.rawValue
            func along(_ bone: String, _ end: String, _ k: Double) -> V3 { V3(0, -distance(seg(bone + s).origin, seg(end + s).origin) * k, 0) }
            mass("upperarm02" + s, along("upperarm02", "lowerarm01", 0.4), 2.71, 2.55)
            mass("lowerarm01" + s, along("lowerarm01", "wrist", mix(0.457, 0.456)), 1.62, 1.38)
            mass("wrist" + s, along("wrist", "finger3-1", 0.8), 0.61, 0.56)
            mass("upperleg02" + s, along("upperleg02", "lowerleg01", mix(0.41, 0.36)), 14.16, 14.78)
            mass("lowerleg01" + s, along("lowerleg01", "foot", mix(0.446, 0.442)), 4.33, 4.81)
            mass("foot" + s, middle("foot" + s), 1.37, 1.29)
        }
        self.masses = masses

        var soles: [Side: (V3, V3, V3, V3)] = [:]
        for side in Side.allCases {
            let s = "." + side.rawValue, foot = seg("foot" + s), p = skin(["foot" + s], in: foot), low = p.map(\.y).min() ?? 0
            let ground = p.filter { $0.y < low + 0.012 }, front = ground.map(\.z).max() ?? 0.1, rear = ground.map(\.z).min() ?? -0.05
            let ball = ground.filter { $0.z > front - 0.05 }
            let toe = seg("toe3-1" + s), tip = distance(foot.point(V3(0, 0, front)), toe.origin) + 0.02
            soles[side] = (V3(0, low, rear + 0.02), V3((side == .left ? ball.map(\.x).min() : ball.map(\.x).max()) ?? 0, low, front - 0.015), V3((side == .left ? ball.map(\.x).max() : ball.map(\.x).min()) ?? 0, low, front - 0.03), V3(0, low - (toe.origin.y - foot.origin.y), tip * 0.7))
        }
        self.soles = soles.mapValues { ($0.0, $0.1, $0.2, $0.3) }
        // From the hip joint to the skin below it when the thigh is bent forward: about the depth of the buttock.
        let behind = skin(["root", "pelvis.L", "pelvis.R", "upperleg01.L", "upperleg01.R"], in: seg("root")).filter { $0.y < 0.02 }.map(\.z).min() ?? -0.1
        seat = (seg("upperleg01.L").origin.z - seg("root").origin.z) - behind - 0.012
        back = -(skin(["spine01", "spine02"], in: seg("spine01")).map(\.z).min() ?? -0.12)
        skull = -(lo.z)
    }

    // MARK: Questions about a pose

    static func gap(_ a0: V3, _ a1: V3, _ b0: V3, _ b1: V3) -> Double {
        // Closest points of two line pieces (Ericson, Real-Time Collision Detection, 5.1.9).
        let u = a1 - a0, v = b1 - b0, r = a0 - b0
        let a = dot(u, u), e = dot(v, v), f = dot(v, r), c = dot(u, r), b = dot(u, v), den = a * e - b * b
        var s = den > 1e-12 ? ((b * f - c * e) / den).clamped(0, 1) : 0
        var t = e > 1e-12 ? (b * s + f) / e : 0
        if t < 0 { t = 0; s = a > 1e-12 ? (-c / a).clamped(0, 1) : 0 } else if t > 1 { t = 1; s = a > 1e-12 ? ((b - c) / a).clamped(0, 1) : 0 }
        return length(r + u * s - v * t)
    }

    /// How deep pairs of volumes pass into each other beyond what flesh allows. Zero for pairs that are clear.
    /// With a reach, volumes that are that close count too, as a negative depth.
    func overlaps(_ p: Skeleton.Posed, reach: Double = 0) -> [Double] {
        let ends = capsules.map { c in (p.heads[c.bone] + p.axes[c.bone].act(c.a), p.heads[c.bone] + p.axes[c.bone].act(c.b)) }
        return pairs.map { i, j in
            let a = capsules[i], b = capsules[j]
            return max(-reach, a.radius + b.radius - max(a.give, b.give) - Self.gap(ends[i].0, ends[i].1, ends[j].0, ends[j].1))
        }
    }

    func centreOfMass(_ p: Skeleton.Posed) -> V3 {
        var sum = V3.zero, total = 0.0
        for m in masses { sum += (p.heads[m.bone] + p.axes[m.bone].act(m.point)) * m.share; total += m.share }
        return sum / total
    }
}
