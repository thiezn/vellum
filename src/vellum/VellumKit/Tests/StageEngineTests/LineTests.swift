import Foundation
import Geometry
import SceneCore
import StageEngine
import Testing
import simd

private func scene(_ shape: FormShape, at position: V3 = .zero, camera: CameraSpec = CameraSpec(position: V3(1.2, 1.1, 3), target: .zero)) -> ResolvedScene {
    ResolvedScene(SceneSpec(camera: camera, forms: [FormSpec(id: 1, name: "F", shape: shape, transform: Transform(position: position))], environment: EnvironmentSpec(hasGround: false)), detail: 128)
}

@Suite struct LineTests {
    @Test func sphereOutlineLiesOnTheTangentCone() throws {
        let s = scene(.sphere(radius: 0.5), at: V3(0.4, 0.1, 0))
        let lines = LineExtractor(s).outlines()
        #expect(lines.count == 1)
        let line = try #require(lines.first)
        #expect(line.isVisible)
        // Rays through the outline must graze the sphere.
        for p in line.points {
            let r = s.projector.ray(through: p)
            #expect(abs(length(cross(r.direction, V3(0.4, 0.1, 0) - r.origin)) - 0.5) < 0.002)
        }
        #expect(distance(line.points[0], line.points[line.points.count - 1]) < 0.01)
    }

    @Test func boxShowsNineEdgesAndHidesThree() {
        let lines = LineExtractor(scene(.box(size: V3(1, 0.8, 0.6)))).outlines()
        // Three faces are visible: six outline edges and three inner ones.
        func total(_ f: (TracedLine) -> Bool) -> Double { lines.filter(f).reduce(0) { $0 + $1.points.pathLength } }
        let p = Projector(CameraSpec(position: V3(1.2, 1.1, 3), target: .zero))
        var expected = (contour: 0.0, crease: 0.0, hidden: 0.0)
        for axis in 0..<3 { for i in [-1.0, 1] { for j in [-1.0, 1] {
            var a = V3.zero
            a[(axis + 1) % 3] = i; a[(axis + 2) % 3] = j
            var b = a
            a[axis] = -1; b[axis] = 1
            let half = V3(0.5, 0.4, 0.3)
            let l = distance(p.project(a * half)!, p.project(b * half)!)
            // The camera sees the +X, +Y and +Z faces.
            if i > 0 && j > 0 { expected.crease += l } else if i < 0 && j < 0 { expected.hidden += l } else { expected.contour += l }
        } } }
        #expect(abs(total { $0.kind == .contour } - expected.contour) < 0.03)
        #expect(abs(total { $0.kind == .crease && $0.isVisible } - expected.crease) < 0.03)
        #expect(abs(total { !$0.isVisible } - expected.hidden) < 0.03)
    }

    @Test func coneOutlineReachesTheTipOnBothSides() throws {
        let s = scene(.cone(radius: 0.4, topRadius: 0, height: 1))
        let tip = try #require(s.projector.project(V3(0, 0.5, 0)))
        let sides = LineExtractor(s).outlines().filter { l in l.isVisible && l.points.contains { distance($0, tip) < 0.01 } }
        #expect(sides.count == 2 || (sides.count == 1 && distance(sides[0].points[0], tip) > 0.1))
    }

    @Test(arguments: [FormShape.bevelledBox(size: V3(1, 1, 1), bevel: 0.1), .cylinder(radius: 0.4, height: 1), .wedge(size: V3(1, 0.6, 1)), .bentCylinder(radius: 0.2, height: 1.4, degrees: 70)])
    func outlineSurroundsTheForm(shape: FormShape) {
        // Walking in from outside, the first surface must be met at a drawn outline.
        let s = scene(shape)
        let outline = LineExtractor(s).outlines().filter { $0.kind == .contour && $0.isVisible }.flatMap(\.points)
        for k in 0..<90 {
            let d = V2(cos(Double(k) * .pi / 45), sin(Double(k) * .pi / 45)), centre = V2(s.projector.aspect / 2, 0.5)
            var r = 0.9
            while r > 0 && s.form(at: centre + d * r) == nil { r -= 0.002 }
            guard r > 0.02 else { continue }
            let nearest = outline.map { distance($0, centre + d * r) }.min() ?? 1
            #expect(nearest < 0.012, "\(shape.displayName) at \(k * 4)°: \(nearest)")
        }
    }

    @Test func sliceOfABoxRunsAcrossWholeFaces() throws {
        let s = scene(.box(size: V3(1, 1, 1)))
        let seen = LineExtractor(s).slice(formID: 1, normal: .yAxis, through: .zero).filter(\.isVisible)
        let want = [(V3(-0.5, 0, 0.5), V3(0.5, 0, 0.5)), (V3(0.5, 0, 0.5), V3(0.5, 0, -0.5))].reduce(0) { $0 + distance(s.projector.project($1.0)!, s.projector.project($1.1)!) }
        #expect(abs(seen.reduce(0) { $0 + $1.points.pathLength } - want) < 0.02)
    }

    @Test func nearFormsHideFarOnes() {
        let camera = CameraSpec(position: V3(0, 0, 5), target: .zero)
        let spec = SceneSpec(camera: camera, forms: [
            FormSpec(id: 1, name: "Near", shape: .box(size: V3(2, 2, 0.1)), transform: Transform(position: V3(0, 0, 1))),
            FormSpec(id: 2, name: "Far", shape: .sphere(radius: 0.4)),
        ], environment: EnvironmentSpec(hasGround: false))
        #expect(LineExtractor(ResolvedScene(spec)).outlines().filter { $0.formID == 2 }.allSatisfy { !$0.isVisible })
    }

    @Test func intersectionLiesOnBothSurfaces() throws {
        let spec = SceneSpec(camera: CameraSpec(position: V3(1, 1.5, 3), target: .zero), forms: [
            FormSpec(id: 1, name: "Box", shape: .box(size: V3(1, 0.4, 1))),
            FormSpec(id: 2, name: "Post", shape: .cylinder(radius: 0.2, height: 1.2)),
        ], environment: EnvironmentSpec(hasGround: false))
        let s = ResolvedScene(spec)
        let ring = LineExtractor(s).intersections().filter(\.isVisible)
        #expect(!ring.isEmpty)
        for p in ring.flatMap(\.points) {
            let r = s.projector.ray(through: p), t = (0.2 - r.origin.y) / r.direction.y, q = r.origin + r.direction * t
            #expect(abs(hypot(q.x, q.z) - 0.2) < 0.01)
        }
    }

    @Test func extractionIsRepeatable() {
        let a = LineExtractor(ResolvedScene(.basicForms)).outlines(), b = LineExtractor(ResolvedScene(.basicForms)).outlines()
        #expect(a.map(\.points) == b.map(\.points))
    }

    @Test func guideLinesPointAtTheVanishingPoint() {
        let g = PerspectiveGuide(.basicForms, forms: [1])
        #expect(g.families.count == 3)
        for f in g.families { for (e, x) in zip(f.edges, f.extensions) {
            #expect(abs(cross2(normalize(e.1 - e.0), normalize(x.1 - x.0))) < 1e-6)
        } }
    }
}
