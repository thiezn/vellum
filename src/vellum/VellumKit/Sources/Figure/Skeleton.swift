import Foundation
import Geometry
import simd

/// A rigid stretch of the body between joints.
public struct Segment: Hashable, Sendable {
    /// Where its joint is, in the figure's space.
    public var origin: V3
    /// Its own axes in the figure's space. In the anatomical position these are x to the body's left, y up and z forward.
    public var axes: simd_quatd
    public func point(_ p: V3) -> V3 { origin + axes.act(p) }
    public func inverse(_ p: V3) -> V3 { axes.inverse.act(p - origin) }
}

/// The skeleton of one body, ready to be posed. Joints move with the body's shape.
public struct Skeleton: Sendable {
    /// Bone heads in the body at rest.
    public let joints: [F3]
    /// Directions of each bone at rest, in the convention of `Segment`.
    private let frames: [simd_quatd]
    /// Twist of the hand against the forearm, and of upper arm and thigh against the trunk, at rest.
    private let restTwist: [Side: (arm: Swing, forearm: Double, leg: Swing)]
    /// Rest directions of the thumb seen from the hand.
    private let thumb: [Side: [simd_quatd]]
    private let index: [String: Int]
    let model: BodyModel

    /// A rotation as a lean of the long axis (around x and z) after a twist around it.
    struct Swing: Sendable {
        var lean: V3
        var twist: Double
        init(lean: V3, twist: Double) { self.lean = lean; self.twist = twist }
        init(_ q: simd_quatd) {
            let t = simd_quatd(ix: 0, iy: q.imag.y, iz: 0, r: q.real)
            let twisting = t.length > 1e-9 ? t.normalized : simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
            var s = q * twisting.inverse
            if s.real < 0 { s = -s }
            let l = length(s.imag)
            lean = l > 1e-12 ? s.imag / l * 2 * atan2(l, s.real) : .zero
            twist = 2 * atan2(twisting.imag.y, twisting.real)
            if twist > .pi { twist -= 2 * .pi } else if twist < -.pi { twist += 2 * .pi }
        }
        /// Part of the lean and part of the twist.
        func turn(_ leaning: Double = 1, _ twisting: Double = 1) -> simd_quatd {
            let l = length(lean)
            let s = l > 1e-12 ? simd_quatd(angle: l * leaning, axis: lean / l) : simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
            return s * simd_quatd(angle: twist * twisting, axis: .yAxis)
        }
    }

    static let fingers = ["thumb", "index", "middle", "ring", "little"]

    public init(_ model: BodyModel, joints: [F3], vertices: [F3]) {
        self.model = model
        self.joints = joints
        let index = Dictionary(uniqueKeysWithValues: model.boneNames.enumerated().map { ($1, $0) })
        self.index = index
        func at(_ n: String) -> V3 { joints[index[n]!].double }
        /// Axes with y against `down`, and x as near as possible to `x`.
        func axes(down: V3, x: V3) -> simd_quatd {
            let y = -normalize(down), z = normalize(cross(x, y))
            return simd_quatd(simd_double3x3(cross(y, z), y, z))
        }
        var frames = [simd_quatd](repeating: simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), count: joints.count)
        var twists: [Side: (Swing, Double, Swing)] = [:], thumbs: [Side: [simd_quatd]] = [:]
        for side in Side.allCases {
            let s = "." + side.rawValue
            let shoulder = at("upperarm01" + s), elbow = at("lowerarm01" + s), wrist = at("wrist" + s)
            let hinge = normalize(cross(wrist - elbow, elbow - shoulder))
            let upper = axes(down: elbow - shoulder, x: hinge), lower = axes(down: wrist - elbow, x: hinge)
            let u = at("finger2-1" + s) - wrist, v = at("finger5-1" + s) - wrist, palm = -normalize(cross(u, v)) * side.sign
            let hand = axes(down: at("finger3-1" + s) - wrist, x: -palm * side.sign)
            let arm = Swing(upper), turned = Swing(lower.inverse * hand).twist
            frames[index["upperarm01" + s]!] = arm.turn(1, 0.35)
            frames[index["upperarm02" + s]!] = upper
            frames[index["lowerarm01" + s]!] = lower
            frames[index["lowerarm02" + s]!] = lower * simd_quatd(angle: turned * 0.7, axis: .yAxis)
            for b in ["wrist", "metacarpal1", "metacarpal2", "metacarpal3", "metacarpal4"] { frames[index[b + s]!] = hand }
            for (f, _) in Self.fingers.enumerated() {
                for k in 1...3 {
                    let b = index["finger\(f + 1)-\(k)" + s]!, head = joints[b].double
                    let end = k < 3 ? at("finger\(f + 1)-\(k + 1)" + s) : Self.tip(model, vertices, bone: b, from: head)
                    let down = normalize(end - head)
                    if f == 0 {
                        // The thumb's pad looks at the side of the index finger and a little across the palm.
                        let across = normalize(at("finger5-1" + s) - at("finger2-1" + s)), ahead = normalize(at("finger3-1" + s) - wrist)
                        let pad = normalize(across * 0.6 + ahead * 0.6 + palm * 0.6)
                        frames[b] = axes(down: down, x: -pad * side.sign)
                    } else {
                        frames[b] = axes(down: down, x: -palm * side.sign)
                    }
                }
            }
            thumbs[side] = (1...3).map { k in (k == 1 ? hand : frames[index["finger1-\(k - 1)" + s]!]).inverse * frames[index["finger1-\(k)" + s]!] }

            let hip = at("upperleg01" + s), knee = at("lowerleg01" + s), ankle = at("foot" + s), toe = at("toe2-1" + s)
            let thigh = axes(down: knee - hip, x: .xAxis), shank = axes(down: ankle - knee, x: .xAxis), leg = Swing(thigh)
            frames[index["upperleg01" + s]!] = leg.turn(1, 0.5)
            frames[index["upperleg02" + s]!] = thigh
            frames[index["lowerleg01" + s]!] = shank
            frames[index["lowerleg02" + s]!] = shank
            let ahead = normalize(V3(toe.x - ankle.x, 0, toe.z - ankle.z)), foot = simd_quatd(simd_double3x3(cross(.yAxis, ahead), .yAxis, ahead))
            for (i, n) in model.boneNames.enumerated() where n.hasSuffix(s) && (n.hasPrefix("foot") || n.hasPrefix("toe")) { frames[i] = foot }
            twists[side] = (arm, turned, leg)
        }
        self.frames = frames
        restTwist = twists.mapValues { ($0.0, $0.1, $0.2) }
        thumb = thumbs
    }

    /// The far end of a finger: the vertex moved mostly by the last bone that lies furthest from its joint.
    private static func tip(_ model: BodyModel, _ vertices: [F3], bone: Int, from head: V3) -> V3 {
        var best = head, far = 0.0
        for v in vertices.indices {
            for i in Int(model.skinStart[v])..<Int(model.skinStart[v + 1]) where Int(model.skinBones[i]) == bone && model.skinWeights[i] > 0.6 {
                let d = distance(vertices[v].double, head)
                if d > far { far = d; best = vertices[v].double }
            }
        }
        return best
    }

    // MARK: Posing

    /// The turn of one joint from its angles.
    static func swing(_ j: Joint, _ a: JointAngles) -> Swing {
        // Axes for the left side. The right side mirrors them.
        let bend: V3, spread: V3, twist: Double
        switch j.part {
        case .lumbar, .chest, .neck, .head: (bend, spread, twist) = (.xAxis, -.zAxis, 1)
        case .girdle: (bend, spread, twist) = (-.yAxis, .zAxis, 0)
        case .shoulder, .hip: (bend, spread, twist) = (-.xAxis, .zAxis, -1)
        case .elbow: (bend, spread, twist) = (-.xAxis, .zero, 0)
        case .forearm: (bend, spread, twist) = (.zero, .zero, -1)
        case .knee: (bend, spread, twist) = (.xAxis, .zero, 0)
        case .ankle: (bend, spread, twist) = (-.xAxis, -.zAxis, 0)
        case .toes: (bend, spread, twist) = (-.xAxis, .zero, 0)
        case .thumb1: (bend, spread, twist) = (-.yAxis, -.xAxis, 0)
        default: (bend, spread, twist) = (-.zAxis, -.xAxis, 0)
        }
        let isRight = j.side == .right
        func mirror(_ v: V3) -> V3 { isRight ? V3(v.x, -v.y, -v.z) : v }
        return Swing(lean: (mirror(bend) * a.bend + mirror(spread) * a.spread) * .pi / 180, twist: a.twist.radians * twist * (isRight ? -1 : 1))
    }

    public struct Posed: Sendable {
        /// Moves from rest to pose for every bone.
        public var moves: [simd_double4x4]
        /// Axes of every bone in the pose, in the convention of `Segment`.
        public var axes: [simd_quatd]
        public var heads: [V3]
    }

    /// The body as it is stored, with its bones in the convention of `Segment`.
    func posed(atRest: Bool) -> Posed {
        Posed(moves: joints.map { _ in matrix_identity_double4x4 }, axes: frames, heads: joints.map(\.double))
    }

    /// Puts every bone in place. The pelvis joint stays at the origin of the figure's space.
    public func posed(_ pose: Pose) -> Posed {
        var axes = [simd_quatd](repeating: pose.orientation, count: joints.count)
        func set(_ bone: String, _ q: simd_quatd) { axes[index[bone]!] = q }
        func swing(_ p: Joint.Part, _ s: Side? = nil) -> Swing { let j = Joint(p, s); return Self.swing(j, pose[j]) }
        let pelvis = pose.orientation, lumbar = swing(.lumbar), chest = swing(.chest), neck = swing(.neck), head = swing(.head)
        for (i, b) in ["spine05", "spine04", "spine03"].enumerated() { let k = Double(i + 1) / 3; set(b, pelvis * lumbar.turn(k, k)) }
        let waist = pelvis * lumbar.turn()
        set("spine02", waist * chest.turn(0.5, 0.5))
        let ribs = waist * chest.turn()
        set("spine01", ribs)
        for (i, b) in ["neck01", "neck02", "neck03"].enumerated() { let k = Double(i + 1) / 3; set(b, ribs * neck.turn(k, k)) }
        let skull = ribs * neck.turn() * head.turn()
        for b in ["head", "eye.L", "eye.R"] { set(b, skull) }

        for side in Side.allCases {
            let s = "." + side.rawValue
            let arm = swing(.shoulder, side)
            // The shoulder blade follows the arm: from about 30 degrees on, a third of the rise comes from the girdle.
            let rise = length(arm.lean).degrees, up = max(0, rise - 30) * 0.24
            let forward = rise > 1 ? max(0, -arm.lean.x) / length(arm.lean) * min(rise, 90) * 0.12 : 0
            var g = pose[.girdle, side]
            g.spread = min(g.spread + up, 42)
            g.bend = min(g.bend + forward, 26)
            let girdle = Self.swing(Joint(.girdle, side), g)
            func lifted(_ k: Double) -> simd_quatd {
                let l = length(girdle.lean)
                return l > 1e-9 ? simd_quatd(angle: l * k, axis: girdle.lean / l) : simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
            }
            set("clavicle" + s, ribs * lifted(0.6))
            set("shoulder01" + s, ribs * lifted(1))
            // The arm itself is measured against the ribcage, whatever the girdle does.
            let upper = ribs * arm.turn()
            set("upperarm01" + s, ribs * arm.turn(1, 0.35))
            set("upperarm02" + s, upper)
            let lower = upper * swing(.elbow, side).turn(), turning = swing(.forearm, side).twist
            set("lowerarm01" + s, lower)
            set("lowerarm02" + s, lower * simd_quatd(angle: turning * 0.7, axis: .yAxis))
            let hand = lower * simd_quatd(angle: turning, axis: .yAxis) * swing(.wrist, side).turn()
            for b in ["wrist", "metacarpal1", "metacarpal2", "metacarpal3", "metacarpal4"] { set(b + s, hand) }
            for (f, name) in Self.fingers.enumerated() {
                var q = hand
                for k in 1...3 {
                    let part = Joint.Part(rawValue: "\(name)\(k)")!
                    // The base of the thumb is a saddle that swings the whole thumb around the palm.
                    if f == 0, k == 1 { q = q * swing(part, side).turn() * thumb[side]![0] } else {
                        if f == 0 { q = q * thumb[side]![k - 1] }
                        q = q * swing(part, side).turn()
                    }
                    set("finger\(f + 1)-\(k)" + s, q)
                }
            }
            let leg = swing(.hip, side)
            set("pelvis" + s, pelvis)
            set("upperleg01" + s, pelvis * leg.turn(1, 0.5))
            let thigh = pelvis * leg.turn(), shank = thigh * swing(.knee, side).turn(), foot = shank * swing(.ankle, side).turn(), toes = foot * swing(.toes, side).turn()
            set("upperleg02" + s, thigh)
            set("lowerleg01" + s, shank)
            set("lowerleg02" + s, shank)
            set("foot" + s, foot)
            for i in 1...5 { for k in 1...3 { if let b = index["toe\(i)-\(k)" + s] { axes[b] = k == 1 ? toes : foot * swing(.toes, side).turn(k == 2 ? 0.6 : 0.4) } } }
        }
        let turns = zip(axes, frames).map { $0 * $1.inverse }
        let moves = model.boneMoves(joints: joints, turns: turns, origin: .zero)
        let heads = joints.indices.map { b in let q = moves[b] * SIMD4(joints[b].double, 1); return V3(q.x, q.y, q.z) }
        return Posed(moves: moves, axes: axes, heads: heads)
    }

    public func segment(_ bone: String, in p: Posed) -> Segment { let b = index[bone]!; return Segment(origin: p.heads[b], axes: p.axes[b]) }
    public func boneIndex(_ name: String) -> Int { index[name]! }
}
