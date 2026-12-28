import Foundation
import Geometry
import SceneCore
import StageEngine
import Testing
import simd

@Suite struct ToneTests {
    let scene = ResolvedScene(.basicForms)

    /// A ball on the ground lit by the sun, seen from above.
    private func ball(altitude hour: Double) -> ResolvedScene {
        var s = SceneSpec(camera: CameraSpec(position: V3(0.5, 5, 1), target: .zero, focalLength: 50), forms: [FormSpec(id: 1, name: "Ball", shape: .sphere(radius: 0.3), transform: Transform(position: V3(0, 0.3, 0)))])
        s.lights = [LightSpec(id: 1, name: "Sun", kind: .sun(time: SunTime(hour: hour), angularDiameter: 0.53, lux: 50_000), kelvin: 5500)]
        return ResolvedScene(s)
    }

    @Test(arguments: [9.0, 12, 16]) func plottedShadowOfABallIsTheExactEllipse(hour: Double) throws {
        let s = ball(altitude: hour), l = SunTime(hour: hour).direction
        let light = try #require(s.spec.keyLight)
        let edges = LineExtractor(s).shadowEdges(of: light).filter { $0.kind == .castShadow && $0.isVisible }
        try #require(!edges.isEmpty)
        for p in edges.flatMap(\.points) {
            // A point on the edge lies on a ray that grazes the ball.
            let r = s.projector.ray(through: p)
            let q: V3 = r.origin - r.direction * (r.origin.y / r.direction.y)
            let miss: Double = length(cross(l, V3(0, 0.3, 0) - q))
            #expect(abs(miss - 0.3) < 0.006)
        }
    }

    @Test func terminatorLiesWhereLightGrazes() throws {
        let s = ball(altitude: 9), l = SunTime(hour: 9).direction
        let light = try #require(s.spec.keyLight)
        let lines = LineExtractor(s).shadowEdges(of: light).filter { $0.kind == .terminator && $0.isVisible }
        try #require(!lines.isEmpty)
        for p in lines.flatMap(\.points) {
            let r = s.projector.ray(through: p)
            guard let h = s.bvh.closestHit(origin: r.origin.float, direction: r.direction.float) else { continue }
            let q: V3 = r.origin + r.direction * Double(h.distance)
            guard q.y > 0.01 else { continue }
            let cosine: Double = dot(normalize(q - V3(0, 0.3, 0)), l)
            #expect(abs(cosine) < 0.06)
        }
    }

    @Test(arguments: HatchStyle.allCases) func hatchingFollowsValue(_ style: HatchStyle) {
        let field = LightField(scene, .quick), strokes = Hatcher(scene, field).strokes(style)
        #expect(strokes.count > 100)
        // Ink per area must rise with darkness.
        var ink = [Double](repeating: 0, count: 4), area = ink
        func bin(_ i: Int) -> Int? {
            guard field.form[i] >= 0, field.form[i] < 4 else { return nil }
            return min(3, Int((100 - field.lightness[i]) / 20))
        }
        for i in field.form.indices { if let b = bin(i) { area[b] += 1 } }
        for s in strokes { for p in s.points { if let i = field.index(at: p.position), let b = bin(i) { ink[b] += p.pressure } } }
        let density = zip(ink, area).filter { $1 > 100 }.map { $0 / $1 }
        #expect(density.count > 2 && density == density.sorted(), "\(style): \(density)")
    }

    /// White chalk and dark hatching never fight over the same place.
    @Test func whiteChalkStaysInTheLight() {
        let field = LightField(scene, .quick), lights = Hatcher(scene, field).lights()
        #expect(lights.count > 20)
        for p in lights.flatMap(\.points) { if let i = field.index(at: p.position) { #expect(field.lightness[i] > 40 && !field.isShaded(i)) } }
    }

    /// What builds a figure is its gesture and masses, not a box around it.
    @Test func buildingLinesFitTheSubject() {
        let solids = StageBuilder(.basicForms, quality: .quick).buildingLines()
        #expect(solids.contains { $0.role == .primitive || $0.role == .crossContour } && !solids.contains { $0.role == .convergence })
        for p in solids.flatMap(\.points) { #expect(p.position.x > -0.1 && p.position.x < 1.5 && p.position.y > -0.1 && p.position.y < 1.1) }
    }

    @Test func hatchLinesStayOnTheirForm() {
        let field = LightField(scene, .quick)
        for s in Hatcher(scene, field).strokes() {
            let ids = Set(s.points.compactMap { field.index(at: $0.position).map { field.form[$0] } })
            #expect(ids.count == 1)
        }
    }

    @Test func zonesOfASphereAreInOrder() throws {
        let field = LightField(scene, .quick), marks = LightAnalysis(scene, field, formID: 2).marks
        #expect(Set(marks.map(\.zone)) == Set(LightAnalysis.Zone.allCases))
        func lightness(_ z: LightAnalysis.Zone) throws -> Float {
            let mark = try #require(marks.first { $0.zone == z })
            let i = try #require(field.index(at: mark.anchor))
            return field.lightness[i]
        }
        let highlight = try lightness(.highlight), halftone = try lightness(.halftone)
        let reflected = try lightness(.reflectedLight), core = try lightness(.coreShadow)
        #expect(highlight > halftone)
        #expect(halftone > reflected)
        #expect(reflected > core)
    }

    @Test func smallFormsKeepAllTheirNames() {
        // The same sphere as seen on a phone held upright.
        var s = SceneSpec.basicForms
        s.camera.frame.aspect = 0.46
        s.camera.dolly(1.9)
        for q in [LightField.Quality.quick, .fine] {
            let r = ResolvedScene(s), f = LightField(r, q)
            #expect(Set(LightAnalysis(r, f, formID: 2).marks.map(\.zone)) == Set(LightAnalysis.Zone.allCases))
        }
    }

    @Test func edgesAreSharpOnCornersAndSoftOnTurns() throws {
        let field = LightField(scene, .fine), d = LineDrawing(scene)
        func kinds(_ l: [[V2]]) -> [EdgeQuality: Double] {
            Dictionary(grouping: EdgeAnalysis(field, lines: l).runs, by: \.quality).mapValues { $0.reduce(0) { $0 + $1.points.pathLength } }
        }
        let outlines = kinds(d.extractor.outlines().filter { $0.isVisible && $0.kind == .contour }.map(\.points))
        let hard = outlines[.hard, default: 0], soft = outlines[.soft, default: 0]
        #expect(hard > soft * 4)
        let light = try #require(scene.spec.keyLight)
        let terminator = d.extractor.shadowEdges(of: light).filter { $0.isVisible && $0.kind == .terminator && $0.formID == 2 }
        let turns = kinds(terminator.map(\.points))
        let total = turns.values.reduce(0, +), sharp = turns[.hard, default: 0]
        #expect(total > 0)
        #expect(sharp < total / 2)
    }

    @Test func lightRaysLandOnTheShadowEdge() throws {
        let light = try #require(scene.spec.keyLight)
        for id in 1...4 {
            let g = LightGuide(scene, light: light, formID: id)
            try #require(!g.rays.isEmpty)
            for r in g.rays {
                // Light, grazing point and landing point are on one line.
                let a = normalize(r.grazing - light.place), b = normalize(r.landing - light.place)
                #expect(dot(a, b) > 0.99999)
                #expect(r.landing.y > -0.01)
            }
        }
    }

    @Test func labelsKeepClearOfEachOther() {
        let anchors = [V2(200, 200), V2(210, 220), V2(260, 210), V2(230, 300), V2(300, 320)], sizes = anchors.map { _ in V2(96, 26) }
        let c = LabelLayout.place(anchors, sizes: sizes, around: V2(230, 240), in: .zero, V2(390, 600), reach: 26)
        for i in c.indices {
            #expect(c[i].x >= 48 && c[i].x <= 342)
            for j in 0..<i { #expect(abs(c[i].x - c[j].x) >= 96 || abs(c[i].y - c[j].y) >= 26) }
        }
    }
}
