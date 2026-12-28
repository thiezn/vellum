import Foundation
import Geometry
import SceneCore
import Testing
import simd

/// Least-squares meeting point of a bundle of picture lines.
private func meetingPoint(_ lines: [(V2, V2)]) -> V2 {
    var a = 0.0, b = 0.0, c = 0.0, r = V2.zero
    for (p, q) in lines {
        let d = normalize(q - p), n = V2(-d.y, d.x), k = dot(n, p)
        a += n.x * n.x; b += n.x * n.y; c += n.y * n.y
        r += n * k
    }
    let det = a * c - b * b
    return V2(c * r.x - b * r.y, a * r.y - b * r.x) / det
}

private let boxCorners: [V3] = [-1.0, 1].flatMap { x in [-1.0, 1].flatMap { y in [-1.0, 1].map { z in V3(x, y, z) } } }

/// The four projected edges of a box along one of its axes.
private func edges(of size: V3, _ t: Transform, axis: Int, _ p: Projector) -> [(V2, V2)] {
    boxCorners.filter { $0[axis] < 0 }.compactMap { a in
        var b = a
        b[axis] = 1
        return p.project(t.point(a * size / 2), t.point(b * size / 2))
    }
}

@Suite struct PerspectiveTests {
    @Test(arguments: [18.0, 35, 50, 85, 135], [CameraSpec.PicturePlane.free, .vertical])
    func vanishingPointsMatchProjectedEdges(focal: Double, plane: CameraSpec.PicturePlane) throws {
        var rng = SeededRandom(seed: UInt64(focal))
        for _ in 0..<40 {
            var camera = CameraSpec(position: V3(rng.value(-3...3), rng.value(0.6...3), rng.value(2.5...5)), target: V3(0, 0.5, 0), focalLength: focal, picturePlane: plane)
            camera.frame.aspect = rng.value(0.6...1.9)
            let p = Projector(camera)
            let t = Transform(position: V3(rng.value(-0.3...0.3), 0.5, 0), rotation: Transform.yaw(rng.value(10...80)))
            for axis in 0..<3 {
                let lines = edges(of: V3(0.8, 1, 0.6), t, axis: axis, p)
                try #require(lines.count == 4)
                switch p.vanishingPoint(of: t.axes[axis]) {
                case .finite(let v):
                    // Far away points are ill-conditioned, so compare the direction in which they lie.
                    let met = meetingPoint(lines), centre = V2(p.aspect / 2, 0.5)
                    let error = distance(met, v) / max(1, distance(v, centre))
                    #expect(error < 1e-6, "axis \(axis): \(met) vs \(v)")
                case .parallel(let d):
                    for (a, b) in lines { #expect(abs(cross2(normalize(b - a), d)) < 1e-9) }
                }
            }
        }
    }

    @Test func picturePlaneSetsTheNumberOfVanishingPoints() {
        func count(_ plane: CameraSpec.PicturePlane, yaw: Double) -> Int {
            var c = CameraSpec(position: V3(1, 2, 4), target: V3(0, 0.4, 0))
            c.constrain(to: plane)
            let p = Projector(c)
            return Transform(rotation: Transform.yaw(yaw)).axes.count { p.vanishingPoint(of: $0).point != nil }
        }
        #expect(count(.frontal, yaw: 0) == 1)
        #expect(count(.vertical, yaw: 30) == 2)
        #expect(count(.free, yaw: 30) == 3)
    }

    @Test func horizonHoldsTheVanishingPointsOfLevelLines() throws {
        let p = Projector(CameraSpec(position: V3(2, 1.7, 3), target: V3(0, 0.2, 0), roll: 0.1))
        let line = try #require(p.vanishingLine(ofPlanesWithNormal: .yAxis))
        let d = normalize(line[1] - line[0])
        for a in stride(from: 5.0, to: 175, by: 10) {
            guard case .finite(let v) = p.vanishingPoint(of: V3(cos(a.radians), 0, sin(a.radians))) else { continue }
            #expect(abs(cross2(v - line[0], d)) < 1e-6 * max(1, distance(v, line[0])))
        }
    }

    @Test func pointsAtEyeHeightSitOnTheHorizon() throws {
        let p = Projector(CameraSpec(position: V3(2, 1.7, 3), target: V3(0, 0.2, 0), picturePlane: .vertical))
        let y = try #require(p.vanishingLine(ofPlanesWithNormal: .yAxis))[0].y
        for x in [-1.0, 0, 1] { #expect(abs(try #require(p.project(V3(x, 1.7, -2))).y - y) < 1e-9) }
    }

    @Test func focalLengthMagnifiesWithoutChangingPerspective() throws {
        var c = CameraSpec()
        let points = boxCorners.map { $0 * 0.3 }
        let centre = V2(c.frame.aspect / 2, 0.5)
        let wide = Projector(c)
        c.focalLength = 100
        let long = Projector(c)
        for q in points {
            let a = try #require(wide.project(q)) - centre, b = try #require(long.project(q)) - centre
            #expect(distance(a * 2, b) < 1e-9)
        }
    }

    @Test func dollyZoomKeepsTheTargetSize() {
        var c = CameraSpec(focalLength: 35)
        let before = Projector(c).worldHeight(atDepth: c.distance)
        c.dollyZoom(to: 105)
        #expect(abs(Projector(c).worldHeight(atDepth: c.distance) - before) < 1e-9)
        #expect(c.focalLength == 105)
    }

    @Test(arguments: [0.0, -0.15, 0.1], CameraSpec.PicturePlane.allCases)
    func raysReverseProjection(distortion: Double, plane: CameraSpec.PicturePlane) throws {
        for projection in CameraSpec.Projection.allCases {
            var c = CameraSpec(projection: projection, distortion: distortion, frame: FrameSpec(aspect: 1.5, offset: V2(0.1, -0.05), scale: 0.8))
            c.constrain(to: plane)
            let p = Projector(c)
            for x in stride(from: 0.05, to: 1.5, by: 0.2) {
                for y in stride(from: 0.05, to: 1, by: 0.2) {
                    let r = p.ray(through: V2(x, y))
                    let back = try #require(p.project(r.origin + r.direction * 60))
                    #expect(distance(back, V2(x, y)) < 1e-6)
                }
            }
        }
    }

    @Test func orthographicKeepsParallelsAndTargetSize() throws {
        var c = CameraSpec()
        let h = Projector(c).worldHeight(atDepth: c.distance)
        c.projection = .orthographic
        let p = Projector(c)
        #expect(abs(p.worldHeight(atDepth: 1) - h) < 1e-9)
        for a in Transform(rotation: Transform.yaw(30)).axes { #expect(p.vanishingPoint(of: a).point == nil) }
        #expect(p.vanishingLine(ofPlanesWithNormal: .yAxis) == nil)
    }

    @Test func specSurvivesCoding() throws {
        let s = SceneSpec(seed: 7, forms: [FormSpec(id: 1, name: "A", shape: .bentBox(size: V3(1, 2, 1), degrees: 40), cuts: [CutPlane(normal: V3(0, 1, 1), offset: 0.2)])], lights: [LightSpec(id: 1, name: "Sun", kind: .sun(time: SunTime(hour: 9), angularDiameter: 0.53, lux: 80_000), kelvin: 5500)])
        #expect(try JSONDecoder().decode(SceneSpec.self, from: JSONEncoder().encode(s)) == s)
    }
}
