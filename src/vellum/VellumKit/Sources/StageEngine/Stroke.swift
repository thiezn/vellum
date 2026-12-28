import Foundation
import Geometry
import SceneCore
import simd

public struct StrokePoint: Codable, Hashable, Sendable {
    /// Plate coordinates: height 1, y down.
    public var position: V2
    /// 0 to 1.
    public var pressure: Double
    public init(_ position: V2, _ pressure: Double = 1) {
        self.position = position
        self.pressure = pressure
    }
}

/// What a stroke is for. Decides its weight, order and colour.
public enum StrokeRole: String, Codable, Hashable, Sendable, CaseIterable {
    case horizon, convergence, envelope, axis, primitive, hidden, crossContour, contour, crease, intersection, shadowEdge, hatch, measure

    /// Line width at full pressure, in plate heights.
    public var width: Double {
        switch self {
        case .horizon: 0.0016
        case .convergence, .measure: 0.0011
        case .envelope, .axis: 0.0015
        case .primitive: 0.0019
        case .hidden: 0.0013
        case .crossContour: 0.0014
        case .contour: 0.0042
        case .crease: 0.0027
        case .intersection: 0.0030
        case .shadowEdge: 0.0018
        case .hatch: 0.0019
        }
    }

    /// How dark the mark is at full pressure, 0 to 1.
    public var tone: Double {
        switch self {
        case .horizon: 0.55
        case .convergence, .measure: 0.38
        case .envelope, .axis: 0.42
        case .primitive: 0.55
        case .hidden: 0.30
        case .crossContour: 0.42
        case .contour: 0.95
        case .crease: 0.80
        case .intersection: 0.85
        case .shadowEdge: 0.5
        case .hatch: 0.68
        }
    }
}

public struct Stroke: Codable, Hashable, Sendable {
    public var points: [StrokePoint]
    public var role: StrokeRole
    /// Multiplies the role's width.
    public var weight: Double
    /// Multiplies the role's tone.
    public var strength: Double
    /// The form or body part this belongs to.
    public var formID: Int?

    public init(_ points: [StrokePoint], role: StrokeRole, weight: Double = 1, strength: Double = 1, formID: Int? = nil) {
        self.points = points
        self.role = role
        self.weight = weight
        self.strength = strength
        self.formID = formID
    }

    /// A mark whose ends are lifted off the paper, as a hand does.
    public init(line: [V2], role: StrokeRole, weight: Double = 1, strength: Double = 1, taper: Double = 0.35, formID: Int? = nil) {
        let total = line.pathLength
        let reach = min(total * 0.25, 0.05)
        var s = 0.0
        points = line.indices.map { i in
            if i > 0 { s += distance(line[i], line[i - 1]) }
            let edge = reach > 0 ? min(1, min(s, total - s) / reach) : 1
            return StrokePoint(line[i], 1 - taper * (1 - edge))
        }
        self.role = role
        self.weight = weight
        self.strength = strength
        self.formID = formID
    }

    public var length: Double { points.map(\.position).pathLength }
}

extension [V2] {
    public var pathLength: Double { zip(self, dropFirst()).reduce(0) { $0 + simd.distance($1.0, $1.1) } }

    /// Evenly spaced points along the path, keeping both ends.
    public func resampled(spacing: Double) -> [V2] {
        let total = pathLength
        guard count > 1, total > 1e-9 else { return self }
        let n = Swift.max(1, Int((total / spacing).rounded(.up)))
        var out = [self[0]], i = 1, walked = 0.0
        for k in 1..<Swift.max(n, 1) {
            let goal = total * Double(k) / Double(n)
            while i < count - 1 && walked + simd.distance(self[i - 1], self[i]) < goal { walked += simd.distance(self[i - 1], self[i]); i += 1 }
            let d = simd.distance(self[i - 1], self[i])
            out.append(mix(self[i - 1], self[i], t: d > 0 ? ((goal - walked) / d).clamped(0, 1) : 0))
        }
        out.append(self[count - 1])
        return out
    }

    /// Takes out jitter smaller than a few samples without moving the ends. Taubin's method, which does not shrink curves.
    public func smoothed(passes: Int, closed: Bool = false) -> [V2] {
        guard count > 4 else { return self }
        var p = self
        for pass in 0..<(passes * 2) {
            let k = pass % 2 == 0 ? 0.5 : -0.53
            let q = p
            for i in p.indices {
                if !closed && (i == 0 || i == count - 1) { continue }
                let a = q[i == 0 ? count - 2 : i - 1], b = q[i == count - 1 ? 1 : i + 1]
                p[i] = q[i] + ((a + b) / 2 - q[i]) * k
            }
        }
        return p
    }
}

/// One step of a construction.
public struct Stage: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// What to do in this step.
    public var note: String
    /// In drawing order.
    public var strokes: [Stroke]
    public var callouts: [Callout]

    public init(id: String, title: String, note: String, strokes: [Stroke], callouts: [Callout] = []) {
        self.id = id
        self.title = title
        self.note = note
        self.strokes = strokes
        self.callouts = callouts
    }
}

/// A name attached to a place in the picture.
public struct Callout: Codable, Hashable, Sendable {
    public var anchor: V2
    public var text: String
    public var detail: String
    public init(anchor: V2, text: String, detail: String = "") {
        self.anchor = anchor
        self.text = text
        self.detail = detail
    }
}

/// A frozen view: the scene it came from and the drawing in stages.
public struct Plate: Codable, Hashable, Sendable {
    public var scene: SceneSpec
    public var stages: [Stage]
    public var aspect: Double { scene.camera.frame.aspect }
    public init(scene: SceneSpec, stages: [Stage]) {
        self.scene = scene
        self.stages = stages
    }
}
