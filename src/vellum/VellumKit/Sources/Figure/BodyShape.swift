import Foundation
import Geometry

/// Local changes of proportion, each from -1 to 1.
public enum BodyControl: String, Codable, Sendable, CaseIterable, Identifiable, CodingKeyRepresentable {
    case shoulders, chest, waist, hips, torso, legs, arms, neck, head, hands, feet, fingers, jaw, chin, forehead, cheekbones
    /// Firm and trained, or soft. It changes the muscles and the fat of the limbs and the trunk together.
    case tone
    /// Only as far as the body has female sex characteristics.
    case breasts
    /// The hollows between the muscles. It follows from `tone` and cannot be set by itself.
    case relief
    public var id: Self { self }
}

/// An adult body. Every value runs from 0 to 1. The detailed body is for adults only: age starts at a young adult.
public struct BodyShape: Codable, Hashable, Sendable {
    /// 0 has male and 1 has female sex characteristics.
    public var sex: Double
    /// Young adult to old.
    public var age: Double
    public var height: Double
    /// Lean to heavy.
    public var build: Double
    public var muscle: Double
    /// Compact to long-limbed ideal proportions.
    public var proportions: Double
    public var controls: [BodyControl: Double]

    public init(sex: Double = 0.5, age: Double = 0.1, height: Double = 0.5, build: Double = 0.5, muscle: Double = 0.5, proportions: Double = 0.5, controls: [BodyControl: Double] = [:]) {
        self.sex = sex
        self.age = age
        self.height = height
        self.build = build
        self.muscle = muscle
        self.proportions = proportions
        self.controls = controls
    }

    /// How clearly muscles show through the skin, from 0 to 1.
    public var definition: Double { (0.62 + 0.6 * (muscle - 0.5) + 0.4 * (controls[.tone] ?? 0) - 1.1 * max(0, build - 0.5) + 0.3 * max(0, 0.5 - build) - 0.25 * age).clamped(0, 1) }

    /// How far a control is turned for this body, from -1 to 1.
    func amount(_ c: BodyControl) -> Float {
        func own(_ c: BodyControl) -> Double { (controls[c] ?? 0).clamped(-1, 1) }
        return switch c {
        case .breasts: Float(own(c) * sex.clamped(0, 1))
        // Fat covers it, and so does age.
        case .relief: Float(max(own(.tone), 0) * (1 - 0.8 * max(0, build * 2 - 1)) * (1 - 0.6 * age.clamped(0, 1)))
        default: Float(own(c))
        }
    }

    /// What the source data needs to show this body. Its weight control hardly does anything at average muscle, so a
    /// heavier build also takes firmness away, less so for a muscular body.
    var modelled: BodyShape {
        var s = self
        s.muscle = muscle * (1 - 0.85 * max(0, build * 2 - 1) * (1 - muscle * muscle))
        return s
    }
}
