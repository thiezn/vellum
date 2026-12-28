import Foundation
import Geometry
import simd

/// A posed adult body, or a part of one.
public struct FigureSpec: Codable, Hashable, Sendable {
    public enum Part: Codable, Hashable, Sendable {
        case body
        /// Hand and wrist, cut off halfway along the forearm.
        case hand(Side)
        /// Head, neck and the top of the chest, like a plaster bust.
        case bust
    }
    public var shape: BodyShape
    public var pose: Pose
    public var part: Part

    /// Where a hand or a bust ends, without working out its skin.
    public var cuts: [CutPlane] {
        guard part != .body else { return [] }
        let rest = RestBody.of(shape, .shared)
        return ResolvedFigure.cuts(part, rest.skeleton, rest.skeleton.posed(pose))
    }

    public init(shape: BodyShape = BodyShape(), pose: Pose = Pose(), part: Part = .body) {
        self.shape = shape
        self.pose = pose
        self.part = part
    }
}

/// A figure worked out from its spec: skin and skeleton in the figure's own space, with the pelvis joint at the origin.
public struct ResolvedFigure: Sendable {
    public let spec: FigureSpec
    public let skeleton: Skeleton
    public let posed: Skeleton.Posed
    public let volumes: BodyVolumes
    /// Mesh vertices in the pose, before smoothing.
    public let vertices: [F3]
    let rest: RestBody
    var construction: SolidSet { rest.construction }

    public init(_ spec: FigureSpec, model: BodyModel = .shared) {
        self.init(spec, rest: RestBody.of(spec.shape, model))
    }

    init(_ spec: FigureSpec, rest: RestBody) {
        self.spec = spec
        self.rest = rest
        skeleton = rest.skeleton
        volumes = rest.volumes
        posed = rest.skeleton.posed(spec.pose)
        vertices = rest.relaxation.relaxed(rest.skeleton.model.skin(rest.vertices, posed.moves))
    }

    public var model: BodyModel { skeleton.model }

    public func segment(_ bone: String) -> Segment { skeleton.segment(bone, in: posed) }

    /// The skin as triangles. One round of smoothing turns the facets of the outline into curves.
    public func mesh(smoothing: Int = 1) -> Mesh {
        var surface = QuadSurface(points: vertices, quads: model.quads)
        switch spec.part {
        case .body: break
        case .hand(let side): surface = surface.keeping(bones(["lowerarm01", "lowerarm02", "wrist", "finger", "metacarpal"], side), of: model)
        case .bust: surface = surface.keeping(bones(["head", "neck", "eye", "spine", "clavicle", "shoulder", "upperarm01"], nil), of: model)
        }
        for _ in 0..<smoothing { surface = surface.smoothed() }
        let mesh = surface.mesh
        return cuts.reduce(mesh) { $0.cut(by: $1) }
    }

    /// Places and normals of the model's own vertices on the smoothed skin, for lines that lie on it.
    public func surface() -> (positions: [F3], normals: [F3]) {
        let smooth = QuadSurface(points: vertices, quads: model.quads).smoothed(), n = vertices.count
        let mesh = QuadSurface(points: Array(smooth.points.prefix(n)), quads: model.quads).mesh
        return (mesh.positions, mesh.normals)
    }

    private func bones(_ starts: [String], _ side: Side?) -> Set<Int> {
        Set(model.boneNames.indices.filter { i in
            let n = model.boneNames[i]
            return starts.contains { n.hasPrefix($0) } && (side == nil || n.hasSuffix("." + side!.rawValue))
        })
    }

    /// Where a hand or a bust ends.
    public var cuts: [CutPlane] { Self.cuts(spec.part, skeleton, posed) }

    static func cuts(_ part: FigureSpec.Part, _ skeleton: Skeleton, _ posed: Skeleton.Posed) -> [CutPlane] {
        func segment(_ bone: String) -> Segment { skeleton.segment(bone, in: posed) }
        switch part {
        case .body: return []
        case .hand(let side):
            let elbow = segment("lowerarm01." + side.rawValue), wrist = segment("wrist." + side.rawValue)
            let along = normalize(elbow.origin - wrist.origin)
            return [CutPlane(normal: along, offset: dot(along, simd_mix(wrist.origin, elbow.origin, V3(repeating: 0.45))))]
        case .bust:
            let chest = segment("spine01"), down = chest.axes.act(V3(0, -1, 0))
            var out = [CutPlane(normal: down, offset: dot(down, chest.point(V3(0, -0.02, 0))))]
            for side in Side.allCases {
                // Just inside the shoulder joint, leaning in like a classical bust.
                let out1 = chest.axes.act(normalize(V3(side.sign, -0.55, 0))), at = segment("upperarm01." + side.rawValue).origin
                out.append(CutPlane(normal: out1, offset: dot(out1, at) - 0.035))
            }
            return out
        }
    }
}

/// The body at rest depends on its shape only. The last few are kept, because a pose changes far more often than a shape.
final class RestBody: Sendable {
    let vertices: [F3]
    let skeleton: Skeleton
    let volumes: BodyVolumes
    let relaxation: SkinRelaxation
    /// Measured on first use: the reference body that the anatomy is written on needs a body without it.
    var construction: SolidSet {
        lock.lock()
        defer { lock.unlock() }
        if let made = store.made { return made }
        let new = SolidSet(skeleton, vertices: vertices)
        store.made = new
        return new
    }
    private final class Made: @unchecked Sendable { var made: SolidSet? }
    private let store = Made(), lock = NSLock()

    init(_ shape: BodyShape, _ model: BodyModel) {
        let r = model.rest(shape.modelled)
        vertices = r.vertices
        skeleton = Skeleton(model, joints: r.joints, vertices: r.vertices)
        volumes = BodyVolumes(skeleton, vertices: r.vertices, sex: shape.sex)
        relaxation = SkinRelaxation(model, rest: r.vertices)
    }

    private static let kept = Store()
    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var bodies: [(BodyShape, RestBody)] = []
        func body(_ shape: BodyShape, _ make: () -> RestBody) -> RestBody {
            lock.lock()
            defer { lock.unlock() }
            if let i = bodies.firstIndex(where: { $0.0 == shape }) {
                let hit = bodies.remove(at: i)
                bodies.append(hit)
                return hit.1
            }
            let new = make()
            bodies.append((shape, new))
            if bodies.count > 6 { bodies.removeFirst() }
            return new
        }
    }

    static func of(_ shape: BodyShape, _ model: BodyModel) -> RestBody { kept.body(shape) { RestBody(shape, model) } }
}
