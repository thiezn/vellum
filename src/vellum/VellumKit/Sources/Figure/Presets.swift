import Foundation
import Geometry
import simd

/// A named pose, with what it is good practice for.
public struct PosePreset: Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var idea: String
    public var pose: Pose
    /// What carries the figure.
    public var contacts: [Contact] = [.foot(.left), .foot(.right)]

    /// The height of the seat, for figures that sit on something.
    public var seat: Double? { contacts.compactMap { if case .seat(let h) = $0, h > 0.05 { h } else { nil } }.first }

    /// The pose on the ground, for one body.
    public func stance(_ shape: BodyShape) -> Stance { Poser(shape).settled(pose, on: contacts) }
}

extension Pose {
    /// Hands that hang loosely: the fingers close a little more towards the little finger.
    mutating func relaxHands(_ sides: [Side] = Side.allCases, by k: Double = 1) {
        for s in sides {
            for (i, f) in ["index", "middle", "ring", "little"].enumerated() {
                let more = Double(i) * 5
                self[Joint.Part(rawValue: f + "1")!, s] = JointAngles(bend: (18 + more) * k, spread: [5, 1, -3, -8][i])
                self[Joint.Part(rawValue: f + "2")!, s] = JointAngles(bend: (26 + more) * k)
            }
            self[.thumb1, s] = JointAngles(bend: 18 * k, spread: -6)
            self[.thumb2, s] = JointAngles(bend: 8 * k)
        }
    }

    mutating func fist(_ s: Side) {
        for f in ["index", "middle", "ring", "little"] {
            self[Joint.Part(rawValue: f + "1")!, s] = JointAngles(bend: 78)
            self[Joint.Part(rawValue: f + "2")!, s] = JointAngles(bend: 98)
        }
        self[.thumb1, s] = JointAngles(bend: 46, spread: -8)
        self[.thumb2, s] = JointAngles(bend: 42)
        self[.thumb3, s] = JointAngles(bend: 48)
    }
}

extension PosePreset {
    private static func make(_ id: String, _ name: String, _ idea: String, on contacts: [Contact] = [.foot(.left), .foot(.right)], _ edit: (inout Pose) -> Void) -> PosePreset {
        var p = Pose()
        p.relaxHands()
        edit(&p)
        return PosePreset(id: id, name: name, idea: idea, pose: p, contacts: contacts)
    }

    private static func turn(_ yaw: Double = 0, forward: Double = 0, left: Double = 0) -> simd_quatd {
        simd_quatd(angle: yaw.radians, axis: .yAxis) * simd_quatd(angle: forward.radians, axis: .xAxis) * simd_quatd(angle: -left.radians, axis: .zAxis)
    }

    public static let bodies: [PosePreset] = [
        make("standing", "Standing", "Everything upright: a calm start for measuring proportions.") { p in
            for s in Side.allCases {
                p[.shoulder, s] = JointAngles(bend: 2, spread: 9, twist: 12)
                p[.elbow, s] = JointAngles(bend: 12)
                p[.forearm, s] = JointAngles(twist: 18)
                p[.hip, s] = JointAngles(spread: 4, twist: -8)
                p[.ankle, s] = JointAngles(spread: 4)
            }
        },
        make("contrapposto", "Weight on one leg", "Hips and shoulders tilt against each other, and the spine makes a gentle S.", on: [.foot(.left), .foot(.right)]) { p in
            p.orientation = turn(left: -8)
            p[.lumbar] = JointAngles(bend: -2, spread: 13)
            p[.chest] = JointAngles(bend: -2, spread: 6, twist: -8)
            p[.neck] = JointAngles(bend: 4, spread: -8, twist: 14)
            p[.head] = JointAngles(bend: 4, spread: -4, twist: 8)
            // The left leg carries, the right knee is loose.
            p[.hip, .left] = JointAngles(bend: 0, spread: -9, twist: -8)
            p[.ankle, .left] = JointAngles(bend: 1, spread: -1)
            p[.hip, .right] = JointAngles(bend: 24, spread: 15, twist: -16)
            p[.knee, .right] = JointAngles(bend: 38)
            p[.ankle, .right] = JointAngles(bend: 8, spread: 6)
            p[.shoulder, .left] = JointAngles(bend: 4, spread: 12, twist: 14)
            p[.elbow, .left] = JointAngles(bend: 14)
            p[.shoulder, .right] = JointAngles(bend: -10, spread: 38, twist: 50)
            p[.elbow, .right] = JointAngles(bend: 88)
            p[.forearm, .right] = JointAngles(twist: 30)
            p[.wrist, .right] = JointAngles(bend: 30)
        },
        make("walking", "Walking", "Arms and legs swing in opposition, and the shoulders turn against the hips.", on: [.foot(.left), .ball(.right)]) { p in
            p.orientation = turn(-6, forward: 3)
            p[.lumbar] = JointAngles(bend: 3)
            p[.chest] = JointAngles(bend: 1, twist: 14)
            p[.neck] = JointAngles(twist: -6)
            p[.hip, .left] = JointAngles(bend: 28, spread: 1)
            p[.knee, .left] = JointAngles(bend: 6)
            p[.ankle, .left] = JointAngles(bend: 4)
            p[.hip, .right] = JointAngles(bend: -16, spread: 1)
            p[.knee, .right] = JointAngles(bend: 24)
            p[.ankle, .right] = JointAngles(bend: -8)
            p[.toes, .right] = JointAngles(bend: 40)
            p[.shoulder, .left] = JointAngles(bend: -26, spread: 10, twist: 8)
            p[.elbow, .left] = JointAngles(bend: 20)
            p[.shoulder, .right] = JointAngles(bend: 28, spread: 8, twist: 16)
            p[.elbow, .right] = JointAngles(bend: 36)
        },
        make("seated", "Seated", "The thighs come towards you and shorten. The pelvis rolls back a little.", on: [.seat(height: 0.46), .foot(.left), .foot(.right)]) { p in
            p.orientation = turn(forward: -10)
            p[.lumbar] = JointAngles(bend: 18)
            p[.chest] = JointAngles(bend: 10, twist: 4)
            p[.neck] = JointAngles(bend: -4)
            p[.head] = JointAngles(bend: 4, twist: 12)
            for s in Side.allCases {
                p[.hip, s] = JointAngles(bend: 78, spread: 14)
                p[.knee, s] = JointAngles(bend: s == .left ? 84 : 96)
                p[.ankle, s] = JointAngles(bend: s == .left ? 0 : 12)
                p[.shoulder, s] = JointAngles(bend: 34, spread: 8, twist: 20)
                p[.elbow, s] = JointAngles(bend: 46)
                p[.forearm, s] = JointAngles(twist: 55)
            }
        },
        make("floor", "Sitting on the floor", "One knee up, one leg folded. Large overlaps, and an arm that carries weight.", on: [.seat(height: 0), .foot(.left), .side(.right), .hand(.right)]) { p in
            p.orientation = turn(forward: -24)
            p[.lumbar] = JointAngles(bend: 20, spread: 2)
            p[.chest] = JointAngles(bend: 10, spread: 3, twist: -12)
            p[.neck] = JointAngles(bend: 8, twist: 10)
            p[.head] = JointAngles(bend: 6, twist: 14)
            p[.hip, .left] = JointAngles(bend: 92, spread: 10, twist: -6)
            p[.knee, .left] = JointAngles(bend: 112)
            p[.ankle, .left] = JointAngles(bend: -20)
            p[.hip, .right] = JointAngles(bend: 54, spread: 42, twist: -80)
            p[.knee, .right] = JointAngles(bend: 118)
            p[.ankle, .right] = JointAngles(bend: -30)
            p[.shoulder, .left] = JointAngles(bend: 58, spread: 12, twist: 4)
            p[.elbow, .left] = JointAngles(bend: 34)
            p[.shoulder, .right] = JointAngles(bend: -36, spread: 26, twist: -20)
            p[.elbow, .right] = JointAngles(bend: 6)
            p[.wrist, .right] = JointAngles(bend: -60)
            p[.thumb1, .right] = JointAngles(bend: -14, spread: 6)
        },
        make("twist", "Twisted", "The ribcage turns away from the pelvis. The folds between them show the twist.") { p in
            p.orientation = turn(-24)
            p[.lumbar] = JointAngles(bend: 8, spread: -4, twist: 7)
            p[.chest] = JointAngles(bend: 6, spread: -6, twist: 33)
            p[.neck] = JointAngles(twist: 22)
            p[.head] = JointAngles(bend: 2, twist: 24)
            p[.hip, .left] = JointAngles(bend: 10, spread: 16, twist: -18)
            p[.knee, .left] = JointAngles(bend: 14)
            p[.hip, .right] = JointAngles(bend: 4, spread: 14, twist: 6)
            p[.knee, .right] = JointAngles(bend: 10)
            p[.shoulder, .left] = JointAngles(bend: -20, spread: 58, twist: -10)
            p[.elbow, .left] = JointAngles(bend: 34)
            p[.shoulder, .right] = JointAngles(bend: 78, spread: 6, twist: 30)
            p[.elbow, .right] = JointAngles(bend: 62)
        },
        make("reaching", "Reaching up", "One long line from foot to fingertip. The shoulder blade rises with the arm.", on: [.ball(.left), .ball(.right)]) { p in
            p.orientation = turn(left: 3)
            p[.lumbar] = JointAngles(bend: -8, spread: -10)
            p[.chest] = JointAngles(bend: -6, spread: -10, twist: 6)
            p[.neck] = JointAngles(bend: -16, spread: 4, twist: 8)
            p[.head] = JointAngles(bend: -10, twist: 10)
            p[.shoulder, .left] = JointAngles(bend: 96, spread: 118, twist: 0)
            p[.elbow, .left] = JointAngles(bend: 12)
            p[.shoulder, .right] = JointAngles(bend: -14, spread: 24)
            p[.elbow, .right] = JointAngles(bend: 26)
            p[.hip, .left] = JointAngles(bend: -4, spread: 8)
            p[.hip, .right] = JointAngles(bend: 2, spread: 2)
            for s in Side.allCases { p[.ankle, s] = JointAngles(bend: -26); p[.toes, s] = JointAngles(bend: 26) }
        },
        make("crouch", "Crouching", "The body closes like a spring. Compare the masses, not the limbs.", on: [.ball(.left), .ball(.right)]) { p in
            p.orientation = turn(forward: 14)
            p[.lumbar] = JointAngles(bend: 30)
            p[.chest] = JointAngles(bend: 16)
            p[.neck] = JointAngles(bend: -24)
            p[.head] = JointAngles(bend: -14)
            for s in Side.allCases {
                p[.hip, s] = JointAngles(bend: 100, spread: 18, twist: -8)
                p[.knee, s] = JointAngles(bend: 128)
                p[.ankle, s] = JointAngles(bend: 19)
                p[.shoulder, s] = JointAngles(bend: 62, spread: 10, twist: 16)
                p[.elbow, s] = JointAngles(bend: 52)
                p[.forearm, s] = JointAngles(twist: 40)
            }
        },
        make("lunge", "Lunge", "Weight thrown forward, with the back leg as a straight strut.", on: [.foot(.left), .ball(.right)]) { p in
            p.orientation = turn(14, forward: 16)
            p[.lumbar] = JointAngles(bend: 4, twist: -4)
            p[.chest] = JointAngles(bend: 2, twist: -18)
            p[.neck] = JointAngles(bend: -14, twist: 6)
            p[.head] = JointAngles(bend: -6)
            p[.hip, .left] = JointAngles(bend: 92, spread: 8)
            p[.knee, .left] = JointAngles(bend: 78)
            p[.ankle, .left] = JointAngles(bend: 2)
            p[.hip, .right] = JointAngles(bend: -14, spread: 10, twist: -10)
            p[.knee, .right] = JointAngles(bend: 8)
            p[.ankle, .right] = JointAngles(bend: 16)
            p[.toes, .right] = JointAngles(bend: 34)
            p[.shoulder, .left] = JointAngles(bend: -30, spread: 34)
            p[.elbow, .left] = JointAngles(bend: 24)
            p[.shoulder, .right] = JointAngles(bend: 92, spread: 14)
            p[.elbow, .right] = JointAngles(bend: 8)
        },
        make("lying", "Lying down", "Seen from the feet the body is mostly overlap: strong foreshortening.", on: [.seat(height: 0), .back, .head, .foot(.left)]) { p in
            p.orientation = turn(forward: -90)
            p[.lumbar] = JointAngles(bend: 2)
            p[.neck] = JointAngles(bend: 10)
            p[.head] = JointAngles(bend: 6, twist: 26)
            p[.shoulder, .left] = JointAngles(bend: -6, spread: 40, twist: 10)
            p[.elbow, .left] = JointAngles(bend: 8)
            p[.forearm, .left] = JointAngles(twist: 60)
            p[.shoulder, .right] = JointAngles(bend: 30, spread: 30, twist: 50)
            p[.elbow, .right] = JointAngles(bend: 74)
            p[.hip, .left] = JointAngles(bend: 44, spread: 8)
            p[.knee, .left] = JointAngles(bend: 86)
            p[.ankle, .left] = JointAngles(bend: -34)
            p[.hip, .right] = JointAngles(bend: 3, spread: 12, twist: -20)
            p[.knee, .right] = JointAngles(bend: 6)
            p[.ankle, .right] = JointAngles(bend: -22)
        },
        make("pointing", "Pointing at you", "The arm comes straight towards the eye: the hand is large and hides the shoulder.") { p in
            p[.chest] = JointAngles(bend: 2, twist: 14)
            p[.neck] = JointAngles(twist: -8)
            p[.hip, .left] = JointAngles(bend: 10, spread: 10, twist: -10)
            p[.knee, .left] = JointAngles(bend: 12)
            p[.hip, .right] = JointAngles(bend: -10, spread: 8, twist: -8)
            p[.knee, .right] = JointAngles(bend: 4)
            p[.ankle, .right] = JointAngles(bend: 8)
            p[.shoulder, .right] = JointAngles(bend: 84, spread: 8, twist: 0)
            p[.elbow, .right] = JointAngles(bend: 6)
            p[.forearm, .right] = JointAngles(twist: 70)
            p.fist(.right)
            p[.index1, .right] = JointAngles(bend: 4)
            p[.index2, .right] = JointAngles(bend: 6)
            p[.shoulder, .left] = JointAngles(bend: -8, spread: 26, twist: 40)
            p[.elbow, .left] = JointAngles(bend: 70)
        },
    ]

    private static func hand(_ id: String, _ name: String, _ idea: String, _ edit: (inout Pose) -> Void) -> PosePreset {
        make(id, name, idea) { p in
            // The forearm stands straight up.
            p.orientation = turn(forward: -35)
            p[.elbow, .right] = JointAngles(bend: 145)
            edit(&p)
        }
    }

    public static let hands: [PosePreset] = [
        hand("relaxed", "Relaxed", "Nothing is straight: every finger curls a little more than the one before.") { $0[.wrist, .right] = JointAngles(bend: 12) },
        hand("open", "Open", "The fingers spread from one point near the wrist, and the knuckles lie on an arc.") { p in
            for (f, s) in [("index", 14.0), ("middle", 3), ("ring", -8), ("little", -17)] {
                p[Joint.Part(rawValue: f + "1")!, .right] = JointAngles(bend: -4, spread: s)
                p[Joint.Part(rawValue: f + "2")!, .right] = JointAngles(bend: 5)
            }
            p[.thumb1, .right] = JointAngles(bend: -12, spread: 8)
            p[.thumb2, .right] = JointAngles(bend: 2)
        },
        hand("fist", "Fist", "A box with a thumb across it. The knuckles make the top edge.") { $0.fist(.right) },
        hand("point", "Pointing", "One long finger against a closed block.") { p in
            p.fist(.right)
            p[.index1, .right] = JointAngles(bend: 6)
            p[.index2, .right] = JointAngles(bend: 8)
        },
        hand("pinch", "Holding a pencil", "Thumb, index and middle finger meet in one point.") { p in
            p[.wrist, .right] = JointAngles(bend: -22)
            p[.index1, .right] = JointAngles(bend: 48, spread: 2)
            p[.index2, .right] = JointAngles(bend: 52)
            p[.middle1, .right] = JointAngles(bend: 54)
            p[.middle2, .right] = JointAngles(bend: 60)
            p[.ring1, .right] = JointAngles(bend: 58)
            p[.ring2, .right] = JointAngles(bend: 76)
            p[.little1, .right] = JointAngles(bend: 58)
            p[.little2, .right] = JointAngles(bend: 78)
            p[.thumb1, .right] = JointAngles(bend: 42, spread: -4)
            p[.thumb2, .right] = JointAngles(bend: 16)
            p[.thumb3, .right] = JointAngles(bend: 20)
        },
        hand("grip", "Gripping", "The hand wraps around a cylinder, with the thumb against the fingers.") { p in
            for f in ["index", "middle", "ring", "little"] {
                p[Joint.Part(rawValue: f + "1")!, .right] = JointAngles(bend: 52)
                p[Joint.Part(rawValue: f + "2")!, .right] = JointAngles(bend: 58)
            }
            p[.thumb1, .right] = JointAngles(bend: 52, spread: 0)
            p[.thumb2, .right] = JointAngles(bend: 26)
            p[.thumb3, .right] = JointAngles(bend: 26)
        },
    ]

    public static let heads: [PosePreset] = [
        make("level", "Level", "Eyes halfway up the head. The planes are easiest to see like this.") { _ in },
        make("tipped", "Looking down", "The features slide down and curve like a smile, and more of the skull shows.") { p in
            p[.neck] = JointAngles(bend: 20)
            p[.head] = JointAngles(bend: 16)
        },
        make("raised", "Looking up", "The features slide up and curve the other way. The jaw shows its underside.") { p in
            p[.neck] = JointAngles(bend: -20)
            p[.head] = JointAngles(bend: -18)
        },
        make("turned", "Over the shoulder", "The neck muscle from ear to collarbone stands out.") { p in
            p[.neck] = JointAngles(bend: 2, spread: 4, twist: 32)
            p[.head] = JointAngles(bend: 2, spread: 3, twist: 26)
        },
    ]
}

/// A body to start from.
public struct BodyPreset: Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var shape: BodyShape

    public static let all: [BodyPreset] = [
        BodyPreset(id: "woman", name: "Woman", shape: BodyShape(sex: 1, age: 0.05, height: 0.41, build: 0.45, muscle: 0.5, proportions: 0.35)),
        BodyPreset(id: "man", name: "Man", shape: BodyShape(sex: 0, age: 0.05, height: 0.4, build: 0.48, muscle: 0.55, proportions: 0.35)),
        BodyPreset(id: "athlete", name: "Muscular", shape: BodyShape(sex: 0.05, age: 0.05, height: 0.46, build: 0.5, muscle: 0.95, proportions: 0.1)),
        BodyPreset(id: "toned.woman", name: "Toned woman", shape: BodyShape(sex: 1, age: 0.05, height: 0.45, build: 0.33, muscle: 0.6, proportions: 0.2, controls: [.tone: 0.9])),
        BodyPreset(id: "toned.man", name: "Toned man", shape: BodyShape(sex: 0, age: 0.05, height: 0.43, build: 0.32, muscle: 0.7, proportions: 0.2, controls: [.tone: 0.9])),
        BodyPreset(id: "runner", name: "Lean and tall", shape: BodyShape(sex: 0.9, age: 0.05, height: 0.53, build: 0.18, muscle: 0.6, proportions: 0.15)),
        BodyPreset(id: "heavy", name: "Heavy", shape: BodyShape(sex: 0.1, age: 0.4, height: 0.4, build: 1, muscle: 0.4, proportions: 0.6)),
        BodyPreset(id: "curvy", name: "Full figure", shape: BodyShape(sex: 1, age: 0.2, height: 0.4, build: 0.85, muscle: 0.4, proportions: 0.45, controls: [.hips: 0.3])),
        BodyPreset(id: "elder", name: "Older", shape: BodyShape(sex: 0.4, age: 0.95, height: 0.36, build: 0.45, muscle: 0.3, proportions: 0.55)),
        BodyPreset(id: "short", name: "Short and strong", shape: BodyShape(sex: 0.6, age: 0.1, height: 0.24, build: 0.6, muscle: 0.8, proportions: 0.5)),
    ]
}
