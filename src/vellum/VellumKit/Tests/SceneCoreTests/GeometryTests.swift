import Foundation
import Geometry
import SceneCore
import Testing
import simd

/// Signed volume and the number of edges that do not have exactly two neighbours (0 for a closed solid).
private func measure(_ m: Mesh) -> (volume: Double, openEdges: Int, badNormals: Int) {
    var volume = 0.0, bad = 0
    var ids: [SIMD3<Int32>: Int] = [:], edges: [SIMD2<Int>: Int] = [:]
    func id(_ p: F3) -> Int {
        let k = SIMD3<Int32>((p * 20_000).rounded(.toNearestOrAwayFromZero))
        if let i = ids[k] { return i }
        ids[k] = ids.count
        return ids.count - 1
    }
    for t in stride(from: 0, to: m.indices.count, by: 3) {
        let v = (0..<3).map { Int(m.indices[t + $0]) }
        let p = v.map { m.positions[$0].double }
        volume += dot(p[0], cross(p[1], p[2])) / 6
        let n = cross(p[1] - p[0], p[2] - p[0])
        if v.contains(where: { dot(m.normals[$0].double, n) < 0 }) { bad += 1 }
        let q = v.map { id(m.positions[$0]) }
        for k in 0..<3 where q[k] != q[(k + 1) % 3] {
            let a = q[k], b = q[(k + 1) % 3]
            edges[SIMD2(min(a, b), max(a, b)), default: 0] += a < b ? 1 : -1
        }
    }
    return (volume, edges.values.count { $0 != 0 }, bad)
}

@Suite struct GeometryTests {
    static let solids: [(FormShape, Double)] = [
        (.box(size: V3(1, 2, 3)), 6),
        (.sphere(radius: 1), 4 / 3 * .pi),
        (.ellipsoid(radii: V3(1, 0.5, 2)), 4 / 3 * .pi),
        (.cylinder(radius: 0.5, height: 2), .pi * 0.5),
        (.cone(radius: 1, topRadius: 0, height: 3), .pi),
        (.cone(radius: 1, topRadius: 0.5, height: 1), .pi * 1.75 / 3),
        (.wedge(size: V3(1, 1, 2)), 1),
        // Bending about the centre line keeps the volume (Pappus).
        (.bentBox(size: V3(0.4, 2, 0.4), degrees: 70), 0.32),
        (.bentCylinder(radius: 0.25, height: 2, degrees: 90), .pi * 0.125),
        (.torus(radius: 1, tube: 0.25, degrees: 360), 2 * .pi * .pi * 0.0625),
        (.torus(radius: 1, tube: 0.25, degrees: 180), .pi * .pi * 0.0625),
    ]

    @Test(arguments: solids) func solidsAreClosedAndHaveTheRightVolume(shape: FormShape, volume: Double) {
        let r = measure(shape.mesh(detail: 128))
        #expect(abs(r.volume / volume - 1) < 0.006, "\(r.volume) vs \(volume)")
        #expect(r.openEdges == 0)
        #expect(r.badNormals == 0)
    }

    @Test func bevelRemovesMaterialAndStaysClosed() {
        let r = measure(FormShape.bevelledBox(size: V3(1, 1, 1), bevel: 0.1).mesh())
        #expect(r.openEdges == 0)
        // Twelve triangular prisms of side 0.1 (0.06 in all), less the overlaps at the corners.
        #expect(r.volume < 0.95 && r.volume > 0.94)
    }

    @Test func cuttingASphereInHalfLeavesAHemisphere() {
        let f = FormSpec(id: 1, name: "S", shape: .sphere(radius: 1), cuts: [CutPlane(normal: V3(0.3, 1, 0.2), offset: 0)])
        let r = measure(f.localMesh(detail: 128))
        #expect(abs(r.volume / (2 / 3 * .pi) - 1) < 0.006)
        #expect(r.openEdges == 0)
    }

    @Test func raysHitWhatTheyShould() throws {
        let m = FormShape.sphere(radius: 1).mesh(detail: 128)
        let bvh = BVH(positions: m.positions, indices: m.indices)
        var rng = SeededRandom(seed: 3)
        for _ in 0..<2000 {
            let o = V3(rng.value(-3...3), rng.value(-3...3), 4), target = V3(rng.value(-1.5...1.5), rng.value(-1.5...1.5), 0)
            let d = normalize(target - o)
            // Closest approach decides analytically; skip the band where the facets matter.
            let miss = length(cross(d, o))
            if abs(miss - 1) < 0.01 { continue }
            let hit = bvh.closestHit(origin: o.float, direction: d.float)
            #expect((hit != nil) == (miss < 1))
            if let hit {
                let exact = -dot(o, d) - (1 - miss * miss).squareRoot()
                #expect(abs(Double(hit.distance) - exact) < 0.01)
                #expect(bvh.allHits(origin: o.float, direction: d.float).count == 2)
            }
        }
    }

    @Test func pickingFindsTheNearestForm() throws {
        let near = FormSpec(id: 5, name: "Near", shape: .sphere(radius: 0.2), transform: Transform(position: V3(0, 0.4, 1)))
        let far = FormSpec(id: 6, name: "Far", shape: .box(size: V3(1, 1, 1)), transform: Transform(position: V3(0, 0.5, -1)))
        let scene = ResolvedScene(SceneSpec(camera: CameraSpec(position: V3(0, 0.4, 5)), forms: [far, near]))
        #expect(scene.form(at: V2(2.0 / 3, 0.5)) == 5)
        #expect(scene.form(at: V2(0.01, 0.99)) == nil)
    }
}
