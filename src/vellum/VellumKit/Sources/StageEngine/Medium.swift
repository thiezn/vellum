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
    /// How flat the nib is: 0 for a point, 1 for an edge that only makes thin lines along itself.
    public var nib: Double
    /// Direction of the nib's edge on the sheet, in degrees.
    public var nibAngle: Double
    /// How much wet ink gathers at the edges of the line.
    public var pool: Double
    /// Colour of the paper it is used on (linear), if not white.
    public var paper: V3?
    /// Colour of a second stick for the lights, on toned paper.
    public var lights: V3?

    public init(id: String, name: String, ink: V3, width: Double, widthFromPressure: Double, toneFromPressure: Double, grain: Double, grainSize: Double, softness: Double, density: Double, wobble: Double, nib: Double = 0, nibAngle: Double = -40, pool: Double = 0, paper: V3? = nil, lights: V3? = nil) {
        self.nib = nib
        self.nibAngle = nibAngle
        self.pool = pool
        self.paper = paper
        self.lights = lights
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
    /// A broad nib held at a steady angle: lines swell and thin as they turn. Iron gall ink pools at the edges as it dries.
    public static let calligraphy = Medium(id: "calligraphy", name: "Broad nib", ink: V3(0.042, 0.014, 0.005), width: 1.4, widthFromPressure: 0.6, toneFromPressure: 0.3, grain: 0.06, grainSize: 1.0 / 620, softness: 0.0, density: 0.98, wobble: 0.06, nib: 0.86, nibAngle: -40, pool: 0.16)
    /// Red chalk for the darks and white for the lights; the paper itself is the middle value.
    public static let chalks = Medium(id: "chalks", name: "Red and white chalk", ink: V3(0.200, 0.028, 0.012), width: 1.55, widthFromPressure: 0.6, toneFromPressure: 0.7, grain: 0.62, grainSize: 1.0 / 520, softness: 0.4, density: 0.97, wobble: 0.16, paper: V3(0.47, 0.42, 0.33), lights: V3(0.97, 0.95, 0.90))
    public static let all: [Medium] = [.pencil, .ballpoint, .calligraphy, .chalks]

    /// The medium with this name, or pencil.
    public static func named(_ id: String) -> Medium { all.first { $0.id == id } ?? .pencil }
}
