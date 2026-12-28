import Foundation
import Geometry
import simd

/// The body as an artist studies it: body part, mass, plane, muscle group, landmark. Read from `anatomy.json`.
public struct Anatomy: Decodable, Sendable {
    public struct Part: Decodable, Sendable, Identifiable {
        public var id: String, name: String, note: String
        public var masses: [Mass]
    }
    public struct Mass: Decodable, Sendable, Identifiable {
        public var id: String, name: String, note: String
        /// Left and right each have one.
        public var paired: Bool?
        /// Beginnings of the names of the bones that move its skin.
        public var bones: [String]
        /// Masses it grows into when the primitives are joined to one body.
        public var joins: [String]
        public var primitive: Primitive
        public var planes: [Plane]
        public var muscles: [Muscle]
        public var landmarks: [Landmark]
    }
    /// How the construction form of a mass is measured on the skin. Factors are shares of what is measured.
    public struct Primitive: Decodable, Sendable {
        public var kind: String
        public var width: Double?, depth: Double?, widest: Double?, tilt: Double?
        public var from: String?, to: String?, tail: String?
        /// Where along a limb its rings are placed, and where each is measured: both as shares of its length.
        public var stations: [V2]?
    }
    public struct Plane: Decodable, Sendable {
        public var name: String
        /// Direction in the space of the mass's bone, on the left.
        public var faces: V3
    }
    public struct Stretch: Decodable, Sendable {
        public var view: SurfaceMap.View
        public var points: [V2]
    }
    public struct Muscle: Decodable, Sendable, Identifiable {
        public var id: String, name: String, note: String
        /// Lies on the middle, so it has no left and right.
        public var single: Bool?
        public var curves: [[Stretch]]
    }
    public struct Landmark: Decodable, Sendable, Identifiable {
        public var id: String, name: String, note: String
        public var at: Stretch
        public var single: Bool?
    }
    /// A line that belongs in the final drawing although the outline does not show it, such as an eyelid.
    public struct Feature: Decodable, Sendable, Identifiable {
        public var id: String, name: String
        public var curves: [[Stretch]]
        public var weight: Double
        public var bones: [String]?
        public var single: Bool?
    }

    public var parts: [Part]
    public var features: [Feature]

    public static let shared: Anatomy = {
        guard let url = Bundle.module.url(forResource: "anatomy", withExtension: "json"), let data = try? Data(contentsOf: url) else { fatalError("The anatomy data is missing from the app.") }
        do { return try JSONDecoder().decode(Anatomy.self, from: data) } catch { fatalError("The anatomy data cannot be read: \(error)") }
    }()

    public func mass(_ id: String) -> Mass? {
        let base = id.split(separator: ".").first.map(String.init) ?? id
        return parts.lazy.flatMap(\.masses).first { $0.id == base }
    }
}

/// The anatomy fixed to the skin, for both sides of the body.
public struct AnatomyMap: Sendable {
    public struct Curve: Sendable {
        public enum Kind: Sendable { case muscle, feature }
        public var kind: Kind
        public var id: String
        public var mass: String
        public var name: String, note: String
        public var side: Side?
        public var weight: Double
        public var points: [SurfacePoint]
    }
    public struct Mark: Sendable {
        public var id: String
        public var mass: String
        public var name: String, note: String
        public var side: Side?
        public var point: SurfacePoint
    }
    public let curves: [Curve]
    public let marks: [Mark]
    /// The mass that each quad of the mesh belongs to, as an index in `masses`, and the plane within it.
    public let masses: [String]
    public let massOfQuad: [Int32]
    public let planeOfQuad: [Int32]

    public static let shared = AnatomyMap(.shared)

    init(_ anatomy: Anatomy) {
        var curves: [Curve] = [], marks: [Mark] = []
        func map(_ bones: [String], _ side: Side?) -> SurfaceMap {
            SurfaceMap(bones: bones, mirrored: side == .right)
        }
        func trace(_ stretches: [Anatomy.Stretch], on map: SurfaceMap) -> [SurfacePoint] {
            stretches.flatMap { s in Self.smooth(s.points.map { $0 / 100 }).compactMap { map.hit(s.view, $0)?.point } }
        }
        // Curves run on beyond the skin of their own mass, so each may use the whole body part and its neighbours.
        let all = anatomy.parts.flatMap(\.masses)
        for part in anatomy.parts {
            let bones: [String] = switch part.id {
            case "head": ["head", "neck", "eye", "spine01", "clavicle", "shoulder"]
            case "trunk": ["root", "pelvis", "spine", "neck", "clavicle", "shoulder", "upperarm01", "upperleg01"]
            case "arm": ["shoulder", "clavicle", "upperarm", "lowerarm", "wrist"]
            case "hand": ["wrist", "metacarpal", "finger", "lowerarm02"]
            case "leg": ["pelvis", "root", "upperleg", "lowerleg", "foot"]
            default: ["foot", "toe", "lowerleg02"]
            }
            let left = map(bones, .left), right = map(bones, .right)
            for m in part.masses {
                func each(_ single: Bool?) -> [Side?] { single == true ? [nil] : [.left, .right] }
                func label(_ s: Side?) -> String { m.paired == true ? m.id + "." + (s ?? .left).rawValue : m.id }
                for muscle in m.muscles { for s in each(muscle.single) { for c in muscle.curves {
                    let p = trace(c, on: s == .right ? right : left)
                    if p.count > 1 { curves.append(Curve(kind: .muscle, id: muscle.id, mass: label(s), name: muscle.name, note: muscle.note, side: s, weight: 1, points: p)) }
                } } }
                for l in m.landmarks { for s in each(l.single) {
                    if let p = (s == .right ? right : left).hit(l.at.view, l.at.points[0] / 100)?.point { marks.append(Mark(id: l.id, mass: label(s), name: l.name, note: l.note, side: s, point: p)) }
                } }
            }
        }
        for f in anatomy.features {
            let isHand = f.id == "nails", bones = f.bones ?? (isHand ? ["finger"] : ["head"])
            for s in f.single == true ? [nil] : [Side.left, .right] as [Side?] {
                let m = map(bones, s)
                for c in f.curves {
                    let p = trace(c, on: m)
                    if p.count > 1 { curves.append(Curve(kind: .feature, id: f.id, mass: isHand ? "hand" : "jaw", name: f.name, note: "", side: s, weight: f.weight, points: p)) }
                }
            }
        }
        self.curves = curves
        self.marks = marks

        // Regions: the mass whose bones move the quad most; then the plane that it faces.
        let figure = SurfaceMap.reference, model = figure.model, skin = figure.vertices
        var names: [String] = [], ofBone: [[(Int32, Float)]] = Array(repeating: [], count: model.boneNames.count), bone: [Int] = []
        for m in all where !["mitten", "breast", "buttock", "yoke"].contains(m.id) {
            for s in m.paired == true ? [Side.left, .right] : [nil] as [Side?] {
                let id = Int32(names.count)
                names.append(m.id + (s.map { "." + $0.rawValue } ?? ""))
                let own = model.boneNames.indices.filter { i in
                    let n = model.boneNames[i]
                    return m.bones.contains(where: n.hasPrefix) && (s == nil || n.hasSuffix("." + s!.rawValue))
                }
                bone.append(own.first ?? 0)
                for b in own { ofBone[b].append((id, m.id == "shoulder" && model.boneNames[b].hasPrefix("upperarm01") ? 1.2 : 1)) }
            }
        }
        masses = names
        var massOf: [Int32] = [], planeOf: [Int32] = []
        let chin = marks.first { $0.id == "chin" }!.point.on(skin), brow = marks.first { $0.id == "brow" }!.point.on(skin)
        for q in model.quads {
            var share = [Float](repeating: 0, count: names.count)
            for k in 0..<4 { for i in Int(model.skinStart[Int(q[k])])..<Int(model.skinStart[Int(q[k]) + 1]) { for (m, w) in ofBone[Int(model.skinBones[i])] { share[Int(m)] += model.skinWeights[i] * w } } }
            var best = share.indices.max { share[$0] < share[$1] }!
            let c = (skin[Int(q[0])] + skin[Int(q[1])] + skin[Int(q[2])] + skin[Int(q[3])]) / 4
            // Skull and face share one bone: the face hangs below the brow, in front of the ears.
            if names[best] == "cranium" || names[best] == "jaw" { best = names.firstIndex(of: c.y < brow.y && c.z > chin.z - 0.1 ? "jaw" : "cranium")! }
            massOf.append(Int32(best))
            let n = cross(skin[Int(q[2])] - skin[Int(q[0])], skin[Int(q[3])] - skin[Int(q[1])]).double
            var local = figure.posed.axes[bone[best]].inverse.act(length(n) > 0 ? normalize(n) : .yAxis)
            if names[best].hasSuffix(".R") { local.x = -local.x }
            if !names[best].contains(".") { local.x = abs(local.x) }
            let planes = anatomy.mass(names[best])?.planes ?? []
            planeOf.append(Int32(planes.indices.max { dot(normalize(planes[$0].faces), local) < dot(normalize(planes[$1].faces), local) } ?? -1))
        }
        massOfQuad = massOf
        planeOfQuad = planeOf
    }

    /// A smooth line through the points, with a sample every four millimetres or closer.
    static func smooth(_ p: [V2]) -> [V2] {
        guard p.count > 2 else { return p.count == 2 ? (0...8).map { p[0] + (p[1] - p[0]) * Double($0) / 8 } : p }
        let closed = distance(p[0], p[p.count - 1]) < 1e-9, n = p.count
        func at(_ i: Int) -> V2 {
            if closed { return p[((i % (n - 1)) + n - 1) % (n - 1)] }
            return i < 0 ? p[0] * 2 - p[1] : i >= n ? p[n - 1] * 2 - p[n - 2] : p[i]
        }
        var out: [V2] = []
        for i in 0..<(n - 1) {
            let a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2)
            // Centripetal Catmull-Rom.
            let t1 = max(distance(a, b).squareRoot(), 1e-6), t2 = t1 + max(distance(b, c).squareRoot(), 1e-6), t3 = t2 + max(distance(c, d).squareRoot(), 1e-6)
            let steps = max(4, Int((distance(b, c) / 0.004).rounded(.up)))
            for k in (i == 0 ? 0 : 1)...steps {
                let t = t1 + (t2 - t1) * Double(k) / Double(steps)
                let ab = a * ((t1 - t) / t1) + b * (t / t1), bc = b * ((t2 - t) / (t2 - t1)) + c * ((t - t1) / (t2 - t1)), cd = c * ((t3 - t) / (t3 - t2)) + d * ((t - t2) / (t3 - t2))
                let abc = ab * ((t2 - t) / t2) + bc * (t / t2), bcd = bc * ((t3 - t) / (t3 - t1)) + cd * ((t - t1) / (t3 - t1))
                out.append(abc * ((t2 - t) / (t2 - t1)) + bcd * ((t - t1) / (t2 - t1)))
            }
        }
        return out
    }
}
