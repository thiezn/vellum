import Foundation
import Geometry
import simd

public enum Side: String, Codable, Sendable, CaseIterable {
    case left = "L", right = "R"
    public var sign: Double { self == .left ? 1 : -1 }
    public var name: String { self == .left ? "left" : "right" }
}

/// A joint of the body as an artist or physiotherapist would name it. Several bones of the skeleton can share one joint.
public struct Joint: Hashable, Sendable, RawRepresentable, Codable, CodingKeyRepresentable {
    public enum Part: String, Sendable, CaseIterable {
        case lumbar, chest, neck, head
        case girdle, shoulder, elbow, forearm, wrist
        case hip, knee, ankle, toes
        case thumb1, thumb2, thumb3, index1, index2, index3, middle1, middle2, middle3, ring1, ring2, ring3, little1, little2, little3
        public var isPaired: Bool { switch self { case .lumbar, .chest, .neck, .head: false; default: true } }
        /// Knuckle 1, 2 or 3 of a finger.
        public var knuckle: Int? { rawValue.last.flatMap { $0.wholeNumberValue } }
    }

    public var part: Part
    public var side: Side?

    public init(_ part: Part, _ side: Side? = nil) {
        self.part = part
        self.side = part.isPaired ? side ?? .left : nil
    }

    public init?(rawValue: String) {
        let words = rawValue.split(separator: ".")
        guard let part = words.first.flatMap({ Part(rawValue: String($0)) }) else { return nil }
        self.init(part, words.count > 1 ? Side(rawValue: String(words[1])) : nil)
    }
    public var rawValue: String { side.map { "\(part.rawValue).\($0.rawValue)" } ?? part.rawValue }

    public static let all: [Joint] = Part.allCases.flatMap { p in p.isPaired ? Side.allCases.map { Joint(p, $0) } : [Joint(p)] }
    public var mirrored: Joint { Joint(part, side.map { $0 == .left ? .right : .left }) }
}

/// Angles of one joint in degrees, measured from the anatomical position: standing, arms hanging, thumbs forward.
/// Equal numbers on the left and the right mirror each other.
///
/// | Joint | bend | spread | twist |
/// |---|---|---|---|
/// | lumbar, chest, neck, head | forward | to the body's left | to the body's left |
/// | girdle | shoulder forward | shoulder up | |
/// | shoulder, hip | forward | away from the middle | inward |
/// | elbow, knee | closing | | |
/// | forearm | | | palm turning back or down (pronation) |
/// | wrist | towards the palm | towards the thumb | |
/// | ankle | toes up | sole turning inward | |
/// | toes | up | | |
/// | fingers | closing | towards the thumb side | |
/// | thumb, first joint | across the palm (opposition) | away from the index finger | |
public struct JointAngles: Codable, Hashable, Sendable {
    public var bend: Double
    public var spread: Double
    public var twist: Double
    public init(bend: Double = 0, spread: Double = 0, twist: Double = 0) {
        self.bend = bend
        self.spread = spread
        self.twist = twist
    }
    public static let zero = JointAngles()
    public subscript(_ i: Int) -> Double {
        get { i == 0 ? bend : i == 1 ? spread : twist }
        set { if i == 0 { bend = newValue } else if i == 1 { spread = newValue } else { twist = newValue } }
    }
}

/// How far a joint goes, in degrees.
///
/// Sources: Greene and Heckman (eds.), The Clinical Measurement of Joint Motion, American Academy of Orthopaedic
/// Surgeons, 1994; Norkin and White, Measurement of Joint Motion, 5th ed., 2016; Soucie et al., Range of motion
/// measurements: reference values and a database for comparison studies, Haemophilia 17, 2011 (knee, elbow, hip).
/// The spine's total is divided over lumbar and chest after White and Panjabi, Clinical Biomechanics of the Spine, 1990.
public struct JointLimits: Sendable, Hashable {
    public var bend: ClosedRange<Double>
    public var spread: ClosedRange<Double>
    public var twist: ClosedRange<Double>
    /// Bend and spread share one cone, as in the shoulder and hip: far in one direction leaves less for the other.
    public var isCone: Bool

    private init(_ bend: ClosedRange<Double> = 0...0, _ spread: ClosedRange<Double> = 0...0, _ twist: ClosedRange<Double> = 0...0, cone: Bool = false) {
        self.bend = bend
        self.spread = spread
        self.twist = twist
        isCone = cone
    }

    public static func of(_ part: Joint.Part) -> JointLimits {
        switch part {
        case .lumbar: JointLimits(-20...50, -20...20, -8...8, cone: true)
        case .chest: JointLimits(-10...32, -18...18, -35...35, cone: true)
        case .neck: JointLimits(-30...30, -30...30, -40...40, cone: true)
        case .head: JointLimits(-25...20, -12...12, -40...40, cone: true)
        case .girdle: JointLimits(-20...22, -8...35)
        case .shoulder: JointLimits(-60...175, -45...175, -90...70, cone: true)
        case .elbow: JointLimits(-3...148)
        case .forearm: JointLimits(0...0, 0...0, -85...80)
        case .wrist: JointLimits(-70...80, -32...20, 0...0, cone: true)
        case .hip: JointLimits(-25...125, -28...45, -45...42, cone: true)
        case .knee: JointLimits(-3...142)
        case .ankle: JointLimits(-50...20, -15...33, 0...0, cone: true)
        case .toes: JointLimits(-30...65)
        case .thumb1: JointLimits(-20...65, -30...30, 0...0, cone: true)
        case .thumb2: JointLimits(-8...55)
        case .thumb3: JointLimits(-18...80)
        case .index1, .middle1, .ring1, .little1: JointLimits(-35...90, -18...18, 0...0, cone: true)
        case .index2, .middle2, .ring2, .little2: JointLimits(0...105)
        case .index3, .middle3, .ring3, .little3: JointLimits(-5...75)
        }
    }

    public subscript(_ i: Int) -> ClosedRange<Double> { i == 0 ? bend : i == 1 ? spread : twist }

    /// The nearest angles that the joint can reach.
    public func nearest(_ a: JointAngles) -> JointAngles {
        let twist = twist(leaning: a)
        var out = JointAngles(bend: a.bend.clamped(bend.lowerBound, bend.upperBound), spread: a.spread.clamped(spread.lowerBound, spread.upperBound), twist: a.twist.clamped(twist.lowerBound, twist.upperBound))
        guard isCone else { return out }
        // A quarter ellipse between each pair of neighbouring limits.
        let u = out.bend / max(out.bend < 0 ? -bend.lowerBound : bend.upperBound, 1e-6)
        let v = out.spread / max(out.spread < 0 ? -spread.lowerBound : spread.upperBound, 1e-6)
        let r = (u * u + v * v).squareRoot()
        if r > 1 { out.bend /= r; out.spread /= r }
        return out
    }

    /// Rotation is measured with the limb straight ahead or straight down. When it also points outward, the same muscles
    /// and ligaments allow the range that goes with that direction: a thigh that is raised and then swung outward has
    /// not used up any of its rotation. Without this nobody could sit cross-legged.
    func twist(leaning a: JointAngles) -> ClosedRange<Double> {
        guard isCone, bend.upperBound > 100, a.bend > 0, a.spread > 0 else { return twist }
        let side = atan2(a.spread, a.bend).degrees, lean = min((a.bend * a.bend + a.spread * a.spread).squareRoot(), 90)
        let shift = side * (1 - cos(lean.radians)) * ((90 - side) / 30).clamped(0, 1)
        return (twist.lowerBound - shift)...(twist.upperBound - shift)
    }

    public func allows(_ a: JointAngles, tolerance: Double = 0.01) -> Bool {
        let n = nearest(a)
        return abs(n.bend - a.bend) < tolerance && abs(n.spread - a.spread) < tolerance && abs(n.twist - a.twist) < tolerance
    }
}

/// A pose of the whole body. Joints that are not listed stand in the anatomical position.
public struct Pose: Codable, Hashable, Sendable {
    /// How the pelvis is turned, as a quaternion (x, y, z, w).
    public var turn: SIMD4<Double>
    public private(set) var angles: [Joint: JointAngles]

    public init(turn: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), angles: [Joint: JointAngles] = [:]) {
        self.turn = turn.vector
        self.angles = [:]
        for (j, a) in angles { self[j] = a }
    }

    /// Reads as anatomical where nothing is set. Writing keeps to the joint's limits.
    public subscript(_ j: Joint) -> JointAngles {
        get { angles[j] ?? .zero }
        set {
            let a = JointLimits.of(j.part).nearest(newValue)
            angles[j] = a
            // The last joint of a finger follows the one before it: they share a tendon.
            if j.part.knuckle == 2, j.part != .thumb2, let last = Joint.Part(rawValue: j.part.rawValue.dropLast() + "3") {
                angles[Joint(last, j.side)] = JointLimits.of(last).nearest(JointAngles(bend: a.bend * 0.66))
            }
        }
    }
    /// Sets one joint without looking at limits, for measuring slopes.
    func nudged(_ j: Joint, _ axis: Int, by degrees: Double) -> Pose {
        var p = self
        p.angles[j, default: .zero][axis] += degrees
        return p
    }

    public subscript(_ p: Joint.Part, _ s: Side? = nil) -> JointAngles {
        get { self[Joint(p, s)] }
        set { self[Joint(p, s)] = newValue }
    }

    public var orientation: simd_quatd {
        get { simd_quatd(vector: turn) }
        set { turn = newValue.normalized.vector }
    }

    public var mirrored: Pose {
        var p = Pose(turn: simd_quatd(ix: turn.x, iy: -turn.y, iz: -turn.z, r: turn.w))
        for (j, a) in angles {
            var b = a
            if j.side == nil { b.spread = -a.spread; b.twist = -a.twist }
            p.angles[j.mirrored] = b
        }
        return p
    }

    /// Between two poses, for animation and for softening an exercise.
    public func blended(to other: Pose, _ t: Double) -> Pose {
        var p = Pose(turn: simd_slerp(orientation, other.orientation, t))
        for j in Set(angles.keys).union(other.angles.keys) {
            let a = self[j], b = other[j]
            p.angles[j] = JointAngles(bend: a.bend + (b.bend - a.bend) * t, spread: a.spread + (b.spread - a.spread) * t, twist: a.twist + (b.twist - a.twist) * t)
        }
        return p
    }
}
