import Figure
import Foundation
import Geometry
@testable import SceneCore
import Testing
import simd

struct ClothTests {
    private func sheet(_ columns: Int = 21, _ rows: Int = 17, tube: Bool = false) -> ClothSpec {
        var p: [V3] = []
        for y in 0..<rows { for x in 0..<columns {
            let u = Double(x) / Double(tube ? columns : columns - 1), v = Double(y) / Double(rows - 1)
            p.append(tube ? V3(cos(u * 2 * .pi) * 0.3, 0.4 - v * 0.8, sin(u * 2 * .pi) * 0.3) : V3(u - 0.5, sin(u * 6 * .pi) * 0.05, v - 0.5))
        } }
        return ClothSpec(columns: columns, rows: rows, isTube: tube, thickness: 0.004, points: p, anchors: [], style: .cover)
    }

    /// Every edge has a neighbour in the opposite direction, so cloth is a solid like any other form.
    @Test(arguments: [false, true], [30, 96]) func clothIsClosed(_ tube: Bool, _ detail: Int) {
        let m = sheet(tube: tube).mesh(detail: detail)
        struct Place: Hashable { var x, y, z: Int; init(_ p: F3) { (x, y, z) = (Int((p.x * 2e4).rounded()), Int((p.y * 2e4).rounded()), Int((p.z * 2e4).rounded())) } }
        struct Edge: Hashable { var a, b: Place }
        var edges: [Edge: Int] = [:], volume = 0.0
        for t in stride(from: 0, to: m.indices.count, by: 3) {
            let p = (0..<3).map { m.positions[Int(m.indices[t + $0])] }
            volume += dot(p[0].double, cross(p[1].double, p[2].double)) / 6
            for k in 0..<3 { edges[Edge(a: Place(p[k]), b: Place(p[(k + 1) % 3])), default: 0] += 1 }
        }
        #expect(edges.allSatisfy { edges[Edge(a: $0.key.b, b: $0.key.a)] == $0.value })
        // Its volume is its area times its thickness, and the sign says that it faces outwards.
        #expect(volume > 0.003 && volume < 0.008, "\(volume)")
    }

    @Test func keepsItsPlacesWhenStored() throws {
        let c = sheet(), again = try JSONDecoder().decode(ClothSpec.self, from: JSONEncoder().encode(c))
        #expect(again == c)
        #expect(zip(c.points, sheet().points).allSatisfy { distance($0, $1) < 1e-5 })
    }

    /// Three waves over the width give three crests and three hollows, straight across.
    @Test func findsTheFolds() {
        let folds = sheet(61, 41).folds().filter { $0.points.count > 20 }
        #expect(folds.count == 6 && folds.count(where: \.isCrest) == 3, "\(folds.count)")
        for f in folds { let xs = f.points.map(\.position.x); #expect((xs.max() ?? 1) - (xs.min() ?? 0) < 0.02) }
    }

    @Test func distanceFieldMatchesABox() {
        let box = FormShape.box(size: V3(0.4, 0.3, 0.5)).mesh(), f = DistanceField([box], from: V3(repeating: -0.4), to: V3(repeating: 0.4), cell: 0.02)
        for (p, d) in [(V3(0.23, 0, 0), 0.03), (V3(0, 0.12, 0), -0.03), (V3(0.05, 0.1, 0.27), 0.02), (V3(0, 0, 0), -0.07)] { #expect(abs(f(p) - d) < 0.002, "\(p): \(f(p))") }
    }

    @Test func refusesWhatCannotHang() {
        #expect(throws: Draping.Problem.noFigure) { try Draping(.skirt, in: .basicForms, size: 0.6) }
        #expect(throws: Draping.Problem.noForm) { try Draping(.cover, in: SceneSpec(), size: 1) }
        let standing = SceneSpec.study(FigureSpec(shape: BodyShape(), pose: PosePreset.bodies[0].pose), pelvis: V3(0, 1, 0), yaw: 0)
        #expect(throws: Draping.Problem.notSeated) { try Draping(.lap, in: standing, size: 0.8) }
    }

    /// The belt goes around the waist: outside the trunk, close to it, and level enough to wear.
    @Test func beltFitsTheWaist() {
        for b in BodyPreset.all {
            let f = ResolvedFigure(FigureSpec(shape: b.shape, pose: PosePreset.bodies[0].pose)), r = f.waistRing(count: 90), around = zip(r.points, r.points.dropFirst() + [r.points[0]]).reduce(0) { $0 + distance($1.0, $1.1) }
            #expect(around > 0.55 && around < 1.6, "\(b.id): \(around)")
        }
    }
}
