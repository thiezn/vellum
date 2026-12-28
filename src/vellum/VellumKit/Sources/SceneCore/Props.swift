import Geometry
import Foundation
import simd

/// Everyday objects at their real size, standing on their base and centred on the origin like every other shape.
public enum PropKind: String, Codable, Hashable, Sendable, CaseIterable {
    case jug, vase, bowl, chair, clock, books, mug, bottle

    public var title: String { self == .books ? "Books" : rawValue.capitalized }

    /// Name of the prepared mesh, or nil for objects that are built here.
    public var assetName: String? {
        switch self {
        case .jug: "ceramic_jug"
        case .vase: "ceramic_vase"
        case .chair: "wooden_chair"
        case .clock: "alarm_clock"
        case .books: "book_set"
        case .mug, .bottle, .bowl: nil
        }
    }

    public var mesh: Mesh { Self.meshes[self] ?? Mesh() }

    private static let meshes: [PropKind: Mesh] = Dictionary(uniqueKeysWithValues: allCases.map { k in
        if let name = k.assetName {
            guard let url = Bundle.module.url(forResource: name, withExtension: "vmesh", subdirectory: "Props"), let data = try? Data(contentsOf: url), let m = Mesh(packed: data) else {
                assertionFailure("missing mesh \(name)")
                return (k, Mesh())
            }
            return (k, m)
        }
        return (k, k.built().centred)
    })

    /// Simple objects made from turned profiles.
    private func built() -> Mesh {
        var m = Mesh()
        switch self {
        case .mug:
            m.append(FormShape.lathe(profile: [ProfilePoint(0, 0), ProfilePoint(0.037, 0, corner: true), ProfilePoint(0.041, 0.005), ProfilePoint(0.041, 0.092), ProfilePoint(0.0395, 0.095), ProfilePoint(0.037, 0.092), ProfilePoint(0.036, 0.008), ProfilePoint(0.033, 0.005), ProfilePoint(0, 0.005)]).mesh(detail: 96))
            // Half a ring, stretched upwards, with its ends inside the wall.
            let handle = FormShape.torus(radius: 0.024, tube: 0.0055, degrees: 184).mesh(detail: 64)
            let t = Transform(position: V3(0.0385, 0.048, 0), rotation: simd_quatd(angle: -.pi / 2, axis: .xAxis), scale: V3(1.15, 1, 1.3))
            m.append(handle.transformed(by: t))
        case .bowl:
            m = FormShape.lathe(profile: [ProfilePoint(0, 0), ProfilePoint(0.032, 0, corner: true), ProfilePoint(0.034, 0.006, corner: true), ProfilePoint(0.054, 0.017), ProfilePoint(0.072, 0.039), ProfilePoint(0.08, 0.068), ProfilePoint(0.0785, 0.07), ProfilePoint(0.076, 0.067), ProfilePoint(0.067, 0.04), ProfilePoint(0.05, 0.021), ProfilePoint(0.025, 0.012), ProfilePoint(0, 0.01)]).mesh(detail: 96)
        case .bottle:
            let outline: [(Double, Double)] = [(0.034, 0), (0.0375, 0.004), (0.0375, 0.17), (0.0365, 0.185), (0.032, 0.2), (0.024, 0.214), (0.0175, 0.227), (0.0145, 0.242), (0.0138, 0.285)]
            m = FormShape.lathe(profile: [ProfilePoint(0, 0)] + outline.map { ProfilePoint($0.0, $0.1, corner: $0.1 == 0) } + [ProfilePoint(0.0165, 0.2855, corner: true), ProfilePoint(0.0165, 0.297, corner: true), ProfilePoint(0.0105, 0.297, corner: true), ProfilePoint(0.0105, 0.28), ProfilePoint(0, 0.28)]).mesh(detail: 96)
        default: break
        }
        return m
    }

    /// The basic forms inside the object, largest first: what to draw before the object itself. Fitted by hand to the meshes.
    public var primitives: [FormSpec] {
        let h = Double(mesh.bounds.max.y - mesh.bounds.min.y)
        let lying = simd_quatd(angle: -.pi / 2, axis: .xAxis)
        var parts: [FormSpec] = []
        /// `at` is the middle of the part, measured from the middle of the base.
        func add(_ name: String, _ shape: FormShape, _ at: V3, _ turn: simd_quatd = Transform.yaw(0), cut: CutPlane? = nil) {
            parts.append(FormSpec(id: parts.count + 1, name: name, shape: shape, transform: Transform(position: at - V3(0, h / 2, 0), rotation: turn), cuts: cut.map { [$0] } ?? []))
        }
        switch self {
        case .mug:
            // The handle moves the middle of the box off the body's axis.
            defer { let b = built().bounds; for i in parts.indices { parts[i].transform.position.x -= Double(b.min.x + b.max.x) / 2 } }
            add("Body: a cylinder", .cylinder(radius: 0.041, height: 0.095), V3(0, 0.0475, 0))
            add("Handle: half a ring", .torus(radius: 0.027, tube: 0.0055, degrees: 180), V3(0.04, 0.048, 0), lying)
        case .bottle:
            add("Body: a cylinder", .cylinder(radius: 0.0375, height: 0.18), V3(0, 0.09, 0))
            add("Shoulder: a cut cone", .cone(radius: 0.0375, topRadius: 0.0145, height: 0.06), V3(0, 0.21, 0))
            add("Neck: a cylinder", .cylinder(radius: 0.0145, height: 0.057), V3(0, 0.2685, 0))
        case .jug:
            add("Body: an egg", .ellipsoid(radii: V3(0.085, 0.105, 0.085)), V3(0.012, 0.1, 0), cut: CutPlane(normal: V3(0, -1, 0), offset: 0.098))
            add("Collar: a cut cone", .cone(radius: 0.07, topRadius: 0.078, height: 0.046), V3(0.012, 0.188, 0))
            add("Spout: a small cone on its side", .cone(radius: 0.036, topRadius: 0.004, height: 0.075), V3(0.098, 0.186, 0), simd_quatd(angle: -62.0.radians, axis: .zAxis))
            add("Handle: half a ring", .torus(radius: 0.058, tube: 0.012, degrees: 180), V3(-0.066, 0.105, 0), Transform.yaw(180) * lying)
        case .vase:
            add("Body: an egg", .ellipsoid(radii: V3(0.103, 0.116, 0.103)), V3(0, 0.104, 0), cut: CutPlane(normal: V3(0, -1, 0), offset: 0.103))
            add("Neck: a cylinder", .cylinder(radius: 0.028, height: 0.16), V3(0, 0.275, 0))
            add("Lip: a cone that opens upwards", .cone(radius: 0.027, topRadius: 0.055, height: 0.048), V3(0, 0.376, 0))
        case .bowl:
            add("Bowl: half a ball", .ellipsoid(radii: V3(0.08, 0.064, 0.08)), V3(0, 0.07, 0), cut: CutPlane(normal: .yAxis, offset: 0))
            add("Foot: a flat cylinder", .cylinder(radius: 0.034, height: 0.01), V3(0, 0.005, 0))
        case .chair:
            add("Seat: a flat box", .box(size: V3(0.43, 0.045, 0.46)), V3(0, 0.445, 0.035))
            add("Back: a thin box, leaning", .box(size: V3(0.37, 0.5, 0.035)), V3(0, 0.71, -0.222), simd_quatd(angle: -6.5.radians, axis: .xAxis))
            for (x, z, name) in [(-0.178, 0.22, "Front leg"), (0.178, 0.22, "Front leg"), (-0.178, -0.19, "Back leg"), (0.178, -0.19, "Back leg")] {
                add("\(name): a post", .box(size: V3(0.036, 0.425, 0.036)), V3(x, 0.2125, z))
            }
        case .clock:
            add("Case: a cylinder on its side", .cylinder(radius: 0.066, height: 0.062), V3(0, 0.07, 0), lying)
            for x in [-0.037, 0.037] {
                add("Bell: half a ball", .sphere(radius: 0.027), V3(x, 0.123, -0.003), simd_quatd(angle: (x < 0 ? 36.0 : -36).radians, axis: .zAxis), cut: CutPlane(normal: V3(0, -1, 0), offset: 0))
            }
            add("Handle: half a ring", .torus(radius: 0.026, tube: 0.003, degrees: 180), V3(0, 0.145, -0.003), simd_quatd(angle: .pi / 2, axis: .zAxis) * lying)
        case .books:
            add("Tall book: a thin box", .box(size: V3(0.0225, 0.285, 0.322)), V3(-0.0077, 0.1427, 0))
            for (x, w, height) in [(-0.081, 0.041, 0.2257), (-0.0397, 0.042, 0.2287), (0.0207, 0.036, 0.227), (0.0492, 0.0215, 0.225), (0.0804, 0.0415, 0.2278)] {
                add("Book: a box", .box(size: V3(w, height, 0.153)), V3(x, height / 2, -0.061))
            }
        }
        return parts
    }
}

extension Mesh {
    /// Moved so that the middle of the bounding box is at the origin.
    public var centred: Mesh {
        let b = bounds, c = (b.min + b.max) / 2
        var m = self
        for i in m.positions.indices { m.positions[i] -= c }
        return m
    }

    // MARK: Packed form: "VMSH", counts, then positions as Float32, normals as two Int16 (octahedral) and indices as UInt32.

    public var packed: Data {
        var d = Data("VMSH".utf8)
        func put<T: BitwiseCopyable>(_ v: T) { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        put(UInt32(positions.count).littleEndian)
        put(UInt32(indices.count).littleEndian)
        for p in positions { put(p.x); put(p.y); put(p.z) }
        for n in normals {
            var o = SIMD2(n.x, n.y) / (abs(n.x) + abs(n.y) + abs(n.z))
            if n.z < 0 { o = SIMD2((1 - abs(o.y)) * (o.x < 0 ? -1 : 1), (1 - abs(o.x)) * (o.y < 0 ? -1 : 1)) }
            put(Int16((o.x * 32767).rounded())); put(Int16((o.y * 32767).rounded()))
        }
        for i in indices { put(i.littleEndian) }
        return d
    }

    /// Nil when the data is not a complete packed mesh.
    public init?(packed d: Data) {
        self.init()
        guard d.count >= 12, d.prefix(4) == Data("VMSH".utf8) else { return nil }
        let ok = d.withUnsafeBytes { raw -> Bool in
            func get<T: BitwiseCopyable>(_ at: Int, _: T.Type) -> T { raw.loadUnaligned(fromByteOffset: at, as: T.self) }
            let n = Int(UInt32(littleEndian: get(4, UInt32.self))), k = Int(UInt32(littleEndian: get(8, UInt32.self)))
            guard d.count == 12 + n * 16 + k * 4 else { return false }
            positions = (0..<n).map { i in F3(get(12 + i * 12, Float.self), get(16 + i * 12, Float.self), get(20 + i * 12, Float.self)) }
            normals = (0..<n).map { i in
                let at = 12 + n * 12 + i * 4
                var v = F3(Float(get(at, Int16.self)) / 32767, Float(get(at + 2, Int16.self)) / 32767, 0)
                v.z = 1 - abs(v.x) - abs(v.y)
                if v.z < 0 { (v.x, v.y) = ((1 - abs(v.y)) * (v.x < 0 ? -1 : 1), (1 - abs(v.x)) * (v.y < 0 ? -1 : 1)) }
                return normalize(v)
            }
            indices = (0..<k).map { UInt32(littleEndian: get(12 + n * 16 + $0 * 4, UInt32.self)) }
            return indices.allSatisfy { $0 < n }
        }
        guard ok else { return nil }
    }
}
