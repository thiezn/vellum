import Geometry
import Foundation
import simd

/// A form turned into world-space triangles.
public struct ResolvedForm: Sendable {
    public var id: Int
    public var name: String
    public var mesh: Mesh
    public var material: MaterialSpec
    /// Nil for geometry that did not come from a `FormSpec`, such as a figure.
    public var spec: FormSpec?
    public init(id: Int, name: String, mesh: Mesh, material: MaterialSpec, spec: FormSpec? = nil) {
        self.id = id
        self.name = name
        self.mesh = mesh
        self.material = material
        self.spec = spec
    }
}

/// Everything needed to look at a scene: world-space geometry, a ray structure and the camera.
public struct ResolvedScene: Sendable {
    public static let groundID = -1
    public static let groundHalfSize: Float = 40

    public let spec: SceneSpec
    public let projector: Projector
    /// The scene's forms, followed by the ground if there is one.
    public let forms: [ResolvedForm]
    public let positions: [F3]
    public let normals: [F3]
    public let indices: [UInt32]
    /// Index into `forms` for each triangle.
    public let formOfTriangle: [Int32]
    public let bvh: BVH
    /// Largest side of the box around all forms, without the ground.
    public let extent: Double
    /// How far to lift a ray off a surface, so that it does not hit where it starts. Follows the size of the scene, from a mug to a room.
    public var lift: Double { 0.0015 * (extent / 2).clamped(0.02, 1) }

    public init(_ spec: SceneSpec, extra: [ResolvedForm] = [], detail: Int = 96) {
        self.spec = spec
        projector = Projector(spec.camera)
        var forms = spec.forms.map { f in
            ResolvedForm(id: f.id, name: f.name, mesh: f.localMesh(detail: detail).transformed(by: f.transform), material: f.material, spec: f)
        }
        forms += extra
        if spec.environment.hasGround {
            var g = Mesh()
            let s = Double(Self.groundHalfSize)
            g.addPolygon([V3(-s, 0, s), V3(s, 0, s), V3(s, 0, -s), V3(-s, 0, -s)], normal: .yAxis)
            forms.append(ResolvedForm(id: Self.groundID, name: "Ground", mesh: g, material: spec.environment.ground))
        }
        self.forms = forms
        let boxes = forms.filter { $0.id != Self.groundID && !$0.mesh.positions.isEmpty }.map(\.mesh.bounds)
        extent = boxes.isEmpty ? 2 : Double((boxes.map(\.max).reduce(boxes[0].max, simd_max) - boxes.map(\.min).reduce(boxes[0].min, simd_min)).max())
        var all = Mesh(), owner: [Int32] = []
        for (i, f) in forms.enumerated() {
            all.append(f.mesh)
            owner += [Int32](repeating: Int32(i), count: f.mesh.triangleCount)
        }
        positions = all.positions
        normals = all.normals
        indices = all.indices
        formOfTriangle = owner
        bvh = BVH(positions: all.positions, indices: all.indices)
    }

    /// Smooth surface normal at a hit.
    public func normal(at h: Hit) -> F3 {
        let i = h.triangle * 3
        let a = normals[Int(indices[i])], b = normals[Int(indices[i + 1])], c = normals[Int(indices[i + 2])]
        return normalize(a * (1 - h.u - h.v) + b * h.u + c * h.v)
    }

    /// Geometric normal of a triangle.
    public func faceNormal(_ triangle: Int) -> F3 {
        let i = triangle * 3
        let a = positions[Int(indices[i])], b = positions[Int(indices[i + 1])], c = positions[Int(indices[i + 2])]
        return normalize(cross(b - a, c - a))
    }

    /// The form under a picture position, ignoring the ground.
    public func form(at plate: V2) -> Int? {
        let r = projector.ray(through: plate)
        guard let h = bvh.closestHit(origin: r.origin.float, direction: r.direction.float) else { return nil }
        let id = forms[Int(formOfTriangle[h.triangle])].id
        return id == Self.groundID ? nil : id
    }
}
