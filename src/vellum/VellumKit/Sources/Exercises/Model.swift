import Foundation
import Geometry
import SceneCore
import StageEngine

/// topic > concept > drill. Plain data: the app shows it, the generator turns drills into scenes.
public struct Topic: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var summary: String
    public var symbol: String
    public var concepts: [Concept]
}

public struct Concept: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// The idea in a few sentences.
    public var idea: String
    public var lookFor: [String]
    public var mistakes: [String]
    /// Concepts to know first.
    public var needs: [String]
    /// Overlays that are on when the scene is opened to explore.
    public var explore: [Overlay]
    /// One per level, easiest first.
    public var drills: [Drill]
}

public enum Overlay: String, Codable, Hashable, Sendable, CaseIterable {
    case horizon, convergence, hidden, crossContours, edges, light, zones, values
}

public struct Drill: Codable, Hashable, Sendable, Identifiable {
    /// Concept id and level, for example "form.box.2".
    public var id: String
    public var title: String
    /// 1 first steps, 2 practised, 3 complex.
    public var level: Int
    /// What this drill trains. The limits exist to keep it true in every variation.
    public var goal: String
    public var task: String
    public var setup: Setup
    public var limits: Limits
    public var stages: [StageKind]
    /// Suggested timed set.
    public var count: Int
    public var minutes: Int

    public var conceptID: String { id.split(separator: ".").dropLast().joined(separator: ".") }
    /// Set when this is a page to fill and not a scene to draw.
    public var page: PageTask? { if case .page(let p) = setup { p } else { nil } }
    public var topicID: String { String(id.split(separator: ".")[0]) }
}

/// What is in the scene. The limits decide how it is placed, seen and lit.
public enum Setup: Codable, Hashable, Sendable {
    /// Forms picked from these kinds, without repeats while the list lasts.
    case solids([Solid])
    case objects([PropKind])
    /// Two or more solids pushed into each other.
    case joined([Solid])
    /// Boards side by side, for long straight lines.
    case boards
    /// Loose sticks at all angles.
    case sticks
    /// Discs on one rod, each seen from a different height.
    case discs
    /// Equal posts at equal distances.
    case posts
    /// Blocks from light to dark in even steps.
    case tiles
    case room
    case street
    case stairs
    /// People, hands or heads.
    case figures(Cast)
    /// Dolls with the proportions of these ages.
    case ages([String])
    /// Settled cloths, by their names in `Drapes`.
    case drapery([String])
    /// A page to fill, without a scene.
    case page(PageTask)
}

/// Who is in a figure drill. The limits decide how many, how far they turn, and the light.
public struct Cast: Codable, Hashable, Sendable {
    public enum Row: String, Codable, Sendable {
        /// Different bodies in one pose, or one body in different poses.
        case bodies, poses
    }
    public var part: Part
    public enum Part: String, Codable, Sendable { case body, hand, head }
    /// Ids of pose presets.
    public var poses: [String]
    /// Ids of body presets.
    public var bodies: [String]
    /// What differs when there is more than one figure.
    public var row: Row = .bodies
}

public enum Solid: String, Codable, Hashable, Sendable, CaseIterable {
    case box, slab, tower, sphere, egg, cylinder, disc, cone, cutCone, bevelled, wedge, cutBox, cutSphere, cutCylinder, bentBox, bentCylinder, ring
}

/// The room a variation has. Everything outside would teach something else, or hide the lesson.
public struct Limits: Codable, Hashable, Sendable {
    /// Focal length in millimetres.
    public var focal: ClosedRange<Double> = 45...75
    public var plane: CameraSpec.PicturePlane = .free
    public var isOrthographic = false
    public var distortion: ClosedRange<Double> = 0...0
    /// How far the eye looks down on the group, in degrees. Negative is from below.
    public var eye: ClosedRange<Double> = 18...32
    public var forms: ClosedRange<Int> = 1...1
    /// Turn of a form around the upright, in degrees from square to the viewer.
    public var turn: ClosedRange<Double> = 22...68
    /// Lean away from upright, in degrees.
    public var tilt: ClosedRange<Double> = 0...0
    /// Largest share of any form hidden behind others.
    public var overlap: ClosedRange<Double> = 0...0
    /// Direction of the main light, in degrees from the line of sight: 0 comes from the viewer, 90 from the side, 180 from behind the group.
    public var lightSide: ClosedRange<Double> = 50...105
    /// Height of the light above the horizon, in degrees.
    public var lightHeight: ClosedRange<Double> = 32...55
    /// Radius of the lamp over its distance: 0.01 is crisp, 0.2 very soft.
    public var lampSize: ClosedRange<Double> = 0.02...0.05
    public var kelvin: ClosedRange<Double> = 2700...5000
    /// Hours of solar time. When set, the sun lights the scene and the light limits are met by turning the scene.
    public var hours: ClosedRange<Double>?
    public var lights: Int = 1
    public var materials: [MaterialSpec] = [.plaster]
    public var ground: MaterialSpec = .paper
    public var ambient: Double = 4
    /// Width over height.
    public var aspects: [Double] = [4.0 / 3]
    /// How much of the sheet the group fills.
    public var fill: Double = 0.68
    /// Keep the shadows on the sheet as well.
    public var framesShadows = false

    public init() {}
}
