import Foundation
import Geometry
import SceneCore
import simd

/// How a drawing tool leaves its mark. New media are new values, not new code.
public struct Medium: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Linear Rec. 709.
    public var ink: V3
    /// Multiplies every stroke's width.
    public var width: Double
    /// How much pressure widens the line: 0 for a ball, 1 for a soft stick.
    public var widthFromPressure: Double
    /// How much pressure darkens the line.
    public var toneFromPressure: Double
    /// How strongly the tooth of the paper breaks up the mark, 0 to 1.
    public var grain: Double
    /// Size of the paper's tooth, in plate heights.
    public var grainSize: Double
    /// Softness of the edge across the line, 0 to 1.
    public var softness: Double
    /// Darkest the medium can get in one pass.
    public var density: Double
    /// Irregularity along the line.
    public var wobble: Double

    public init(id: String, name: String, ink: V3, width: Double, widthFromPressure: Double, toneFromPressure: Double, grain: Double, grainSize: Double, softness: Double, density: Double, wobble: Double) {
        self.id = id
        self.name = name
        self.ink = ink
        self.width = width
        self.widthFromPressure = widthFromPressure
        self.toneFromPressure = toneFromPressure
        self.grain = grain
        self.grainSize = grainSize
        self.softness = softness
        self.density = density
        self.wobble = wobble
    }

    /// Graphite sits on top of the tooth and builds up with pressure.
    public static let pencil = Medium(id: "pencil", name: "Pencil", ink: V3(0.018, 0.018, 0.021), width: 1.15, widthFromPressure: 0.45, toneFromPressure: 0.85, grain: 0.5, grainSize: 1.0 / 560, softness: 0.45, density: 0.92, wobble: 0.12)
    /// Paste ink flows into the paper: an even line that hardly answers to pressure.
    public static let ballpoint = Medium(id: "ballpoint", name: "Ballpoint", ink: V3(0.008, 0.016, 0.12), width: 0.85, widthFromPressure: 0.12, toneFromPressure: 0.45, grain: 0.1, grainSize: 1.0 / 700, softness: 0.12, density: 0.96, wobble: 0.05)
    /// Loose carbon catches only the peaks of the paper unless pressed.
    public static let charcoal = Medium(id: "charcoal", name: "Charcoal", ink: V3(0.008, 0.007, 0.007), width: 2.5, widthFromPressure: 0.8, toneFromPressure: 0.9, grain: 0.85, grainSize: 1.0 / 430, softness: 0.8, density: 0.95, wobble: 0.3)
    public static let all: [Medium] = [.pencil, .ballpoint, .charcoal]
}
