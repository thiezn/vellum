import Foundation
import Geometry
import simd
import Synchronization

/// The adjustable adult body: a quad mesh, its skeleton, and how both change with `BodyShape`.
/// The data comes from Anny and MakeHuman (see docs/ASSETS.md); this is our own implementation of the method.
public final class BodyModel: Sendable {
    public static let shared: BodyModel = {
        guard let url = Bundle.module.url(forResource: "body", withExtension: "vbody"), let m = try? BodyModel(url) else { fatalError("The body data is missing from the app.") }
        return m
    }()

    private struct Header: Decodable { var vertices: Int, bones: [String], parents: [Int], factors: [[String]], controls: [BodyControl], parts: [String] }

    public let vertexCount: Int
    public let boneNames: [String]
    /// Parents come before their children. The root's parent is -1.
    public let parents: [Int]
    /// Four corners for each face, counter-clockwise from outside.
    public let quads: [SIMD4<Int32>]
    /// Names for `partOfQuad`: "body", "head", "hand.L" and so on.
    public let partNames: [String]
    public let partOfQuad: [UInt8]
    /// Which bones move a vertex, and how much. Vertex `i` uses the entries from `skinStart[i]` to `skinStart[i + 1]`.
    public let skinStart: [Int32]
    public let skinBones: [UInt8]
    public let skinWeights: [Float]
    /// Numbers of the vertices in MakeHuman's base mesh.
    public let sourceVertices: [UInt16]

    /// Mesh vertices followed by joint heads: both follow the body shape in the same way.
    private let template: [Float]
    private let factors: [[String]]
    private let projection: [Float]
    private let basis: [Int16], basisScale: [Float]
    private let controlNames: [BodyControl]
    private let controls: [Int16], controlScale: [Float]

    init(_ url: URL) throws {
        let f = try BodyFile(url), h = try JSONDecoder().decode(Header.self, from: f.headerData)
        vertexCount = h.vertices
        boneNames = h.bones
        parents = h.parents
        factors = h.factors
        controlNames = h.controls
        partNames = h.parts
        template = try f.array("template", as: Float.self)
        let faces = try f.array("faces", as: UInt16.self)
        // The mirrored axes of the source were turned, not reflected, so the winding is unchanged.
        quads = stride(from: 0, to: faces.count, by: 4).map { SIMD4(Int32(faces[$0]), Int32(faces[$0 + 1]), Int32(faces[$0 + 2]), Int32(faces[$0 + 3])) }
        partOfQuad = try f.array("facePart", as: UInt8.self)
        projection = try f.array("projection", as: Float.self)
        basis = try f.array("basis", as: Int16.self)
        basisScale = try f.array("basisScale", as: Float.self)
        controls = try f.array("controls", as: Int16.self)
        controlScale = try f.array("controlsScale", as: Float.self)
        let counts = try f.array("weightCounts", as: UInt8.self)
        skinStart = counts.reduce(into: [0]) { $0.append($0[$0.count - 1] + Int32($1)) }
        skinBones = try f.array("weightBones", as: UInt8.self)
        let steps = try f.array("weightValues", as: UInt16.self)
        var weights = steps.map { Float($0) / 65535 }
        for v in 0..<h.vertices {
            let r = Int(skinStart[v])..<Int(skinStart[v + 1]), sum = weights[r].reduce(0, +)
            for i in r { weights[i] /= sum }
        }
        skinWeights = weights
        sourceVertices = try f.array("sourceVertices", as: UInt16.self)
    }

    /// The skin that some bones move for more than a share, with the mesh edges inside it. It does not depend on the body's shape.
    struct Patch { var vertices: [Int], edges: [SIMD2<Int>] }
    private struct PatchKey: Hashable { var bones: [String], side: String, share: Float }
    private let patches = Mutex<[PatchKey: Patch]>([:])

    func patch(_ bones: [String], side: String, share: Float) -> Patch {
        let key = PatchKey(bones: bones, side: side, share: share)
        if let p = patches.withLock({ $0[key] }) { return p }
        let isOurs = boneNames.map { n in n.hasSuffix(side) && bones.contains { n.hasPrefix($0) } }
        var place = [Int](repeating: -1, count: vertexCount), vertices: [Int] = [], edges: [SIMD2<Int>] = []
        for v in 0..<vertexCount {
            var w: Float = 0
            for i in Int(skinStart[v])..<Int(skinStart[v + 1]) where isOurs[Int(skinBones[i])] { w += skinWeights[i] }
            if w > share { place[v] = vertices.count; vertices.append(v) }
        }
        for q in quads { for k in 0..<4 {
            let a = Int(q[k]), b = Int(q[(k + 1) % 4])
            if a < b, place[a] >= 0, place[b] >= 0 { edges.append(SIMD2(place[a], place[b])) }
        } }
        let p = Patch(vertices: vertices, edges: edges)
        patches.withLock { $0[key] = p }
        return p
    }

    public func bone(_ name: String) -> Int? { boneNames.firstIndex(of: name) }

    // MARK: Shape

    /// The weight of each stored shape: a product of straight-line blends between the steps of each control.
    private func coefficients(_ s: BodyShape) -> [Float] {
        var w: [String: Double] = [:]
        func blend(_ value: Double, _ names: [String]) {
            let x = value.clamped(0, 1) * Double(names.count - 1)
            for (i, n) in names.enumerated() { w[n] = max(0, 1 - abs(x - Double(i))) }
        }
        blend(s.sex, ["male", "female"])
        blend(s.age, ["young", "old"])
        blend(s.muscle, ["minmuscle", "averagemuscle", "maxmuscle"])
        blend(s.build, ["minweight", "averageweight", "maxweight"])
        blend(s.height, ["minheight", "maxheight"])
        blend(s.proportions, ["idealproportions", "uncommonproportions"])
        return factors.map { k in Float(k.reduce(1) { $0 * (w[$1] ?? 0) }) }
    }

    /// Mesh vertices and joint heads of a body at rest: standing with the arms held away from the sides.
    public func rest(_ shape: BodyShape) -> (vertices: [F3], joints: [F3]) {
        var out = template
        let c = coefficients(shape), rank = basisScale.count, n = template.count
        out.withUnsafeMutableBufferPointer { out in
            func add(_ shapes: [Int16], _ index: Int, _ k: Float) {
                guard abs(k) > 1e-9 else { return }
                shapes.withUnsafeBufferPointer { s in
                    let from = s.baseAddress! + index * n
                    for i in 0..<n { out[i] += k * Float(from[i]) }
                }
            }
            for r in 0..<rank {
                var k: Float = 0
                for i in c.indices where c[i] != 0 { k += c[i] * projection[i * rank + r] }
                add(basis, r, k * basisScale[r])
            }
            for (i, name) in controlNames.enumerated() {
                let x = Float((shape.controls[name] ?? 0).clamped(-1, 1)), side = x < 0 ? 2 * i + 1 : 2 * i
                add(controls, side, abs(x) * controlScale[side])
            }
        }
        func points(_ range: Range<Int>) -> [F3] { range.map { F3(out[$0 * 3], out[$0 * 3 + 1], out[$0 * 3 + 2]) } }
        return (points(0..<vertexCount), points(vertexCount..<(n / 3)))
    }

    /// The same sum as `rest`, laid out for the GPU: points = template + shapes × weights. Points are x, y, z in a row.
    public struct BlendTable: Sendable {
        public var template: [Float]
        /// All shapes one after another, each as long as the template.
        public var shapes: [Int16]
        public var count: Int
    }
    public var blendTable: BlendTable { BlendTable(template: template, shapes: basis + controls, count: basisScale.count + 2 * controlNames.count) }

    /// How much of each shape in `blendTable` a body needs.
    public func blendWeights(_ shape: BodyShape) -> [Float] {
        let c = coefficients(shape), rank = basisScale.count
        var out = (0..<rank).map { r in c.indices.reduce(Float(0)) { $0 + c[$1] * projection[$1 * rank + r] } * basisScale[r] }
        for (i, name) in controlNames.enumerated() {
            let x = Float((shape.controls[name] ?? 0).clamped(-1, 1))
            out.append(max(x, 0) * controlScale[2 * i])
            out.append(max(-x, 0) * controlScale[2 * i + 1])
        }
        return out
    }

    // MARK: Skinning

    /// Moves of all bones for world rotations `turns`, each about its own head, which hangs on its parent.
    public func boneMoves(joints: [F3], turns: [simd_quatd], origin: V3) -> [simd_double4x4] {
        var out: [simd_double4x4] = []
        out.reserveCapacity(joints.count)
        for b in joints.indices {
            let h = joints[b].double, p = parents[b]
            let place = p < 0 ? origin : { let q = out[p] * SIMD4(h, 1); return V3(q.x, q.y, q.z) }()
            var m = simd_double4x4(turns[b])
            m.columns.3 = SIMD4(place - turns[b].act(h), 1)
            out.append(m)
        }
        return out
    }

    /// Linear blend skinning.
    public func skin(_ vertices: [F3], _ moves: [simd_double4x4]) -> [F3] {
        let m = moves.map { simd_float4x4(SIMD4<Float>($0.columns.0), SIMD4<Float>($0.columns.1), SIMD4<Float>($0.columns.2), SIMD4<Float>($0.columns.3)) }
        return vertices.indices.map { v in
            let p = SIMD4<Float>(vertices[v], 1)
            var q = SIMD4<Float>.zero
            for i in Int(skinStart[v])..<Int(skinStart[v + 1]) { q += skinWeights[i] * (m[Int(skinBones[i])] * p) }
            return F3(q.x, q.y, q.z)
        }
    }
}
