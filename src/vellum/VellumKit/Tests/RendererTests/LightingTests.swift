import Foundation
import Metal
import Renderer
import Geometry
import SceneCore
import Testing
import simd

private let black = MaterialSpec(name: "Black", albedo: .zero)
private let grey = MaterialSpec(name: "Grey", albedo: V3(0.5, 0.5, 0.5))

/// Looks straight down at the ground so that picture positions map simply to places.
private func table(_ forms: [FormSpec] = [], light: LightSpec, ground: MaterialSpec = grey, ambient: Double = 0) -> SceneSpec {
    var c = CameraSpec(position: V3(0, 6, 0.0001), target: .zero, focalLength: 50, frame: FrameSpec(aspect: 1))
    c.projection = .orthographic
    return SceneSpec(seed: 9, camera: c, forms: forms, lights: [light], environment: EnvironmentSpec(ground: ground, ambientLux: ambient, ambientKelvin: 6500))
}

private func lamp(_ p: V3, radius: Double, lumens: Double = 1000) -> LightSpec {
    LightSpec(id: 1, name: "Lamp", kind: .lamp(position: p, radius: radius, lumens: lumens), kelvin: 6500)
}

@MainActor @Suite(.serialized) struct LightingTests {
    let size = 160

    private func luminance(_ spec: SceneSpec, samples: Int = 48, software: Bool = false) async throws -> [Double] {
        let r = try SceneRenderer(forceSoftware: software)
        return try await r.radiance(of: spec, width: size, height: size, samples: samples).map { Colour.luminance($0.double) }
    }
    private func pixel(_ spec: SceneSpec, _ p: V3) -> Int {
        let q = Projector(spec.camera).project(p)!
        return Int(q.y * Double(size)) * size + Int(q.x * Double(size))
    }
    private func mean(_ l: [Double], around i: Int, _ r: Int = 2) -> Double {
        var s = 0.0
        for y in -r...r { for x in -r...r { s += l[i + y * size + x] } }
        return s / Double((2 * r + 1) * (2 * r + 1))
    }

    @Test(arguments: [false, true]) func lampFallsOffWithTheInverseSquare(software: Bool) async throws {
        let spec = table(light: lamp(V3(0, 1.5, 0), radius: 0.05))
        let l = try await luminance(spec, software: software)
        for x in [0.4, 0.8, 1.2] {
            // Illuminance = intensity · cos / d², intensity = lumens / 4π; luminance = albedo · E / π.
            let d2 = 1.5 * 1.5 + x * x, e = 1000 / (4 * .pi) * (1.5 / d2.squareRoot()) / d2
            #expect(abs(mean(l, around: pixel(spec, V3(x, 0, 0))) / (0.5 * e / .pi) - 1) < 0.02)
        }
    }

    @Test func shadowFallsOppositeTheLight() async throws {
        for angle in stride(from: 0.0, to: 360, by: 60) {
            let away = V3(cos(angle.radians), 0, sin(angle.radians))
            let post = FormSpec(id: 1, name: "Post", shape: .cylinder(radius: 0.08, height: 0.6), transform: Transform(position: V3(0, 0.3, 0)), material: black)
            let spec = table([post], light: lamp(away * -1.2 + V3(0, 1.8, 0), radius: 0.02), ground: black.with(albedo: 0.5))
            let l = try await luminance(spec, samples: 16)
            let shadow = mean(l, around: pixel(spec, away * 0.3)), lit = mean(l, around: pixel(spec, away * -0.3))
            #expect(shadow < lit * 0.05, "light from \(angle)°")
            // Similar triangles: the tip of the shadow is at 0.6 · 1.2 / (1.8 - 0.6) = 0.6 from the axis.
            #expect(mean(l, around: pixel(spec, away * 0.52)) < lit * 0.1)
            #expect(mean(l, around: pixel(spec, away * 0.75)) > lit * 0.2)
        }
    }

    /// Width of the soft edge under a straight edge at `height`, from 5% to 95% of full light.
    private func penumbra(radius: Double, height: Double) async throws -> Double {
        // A wide plate covers x < 0; the lamp hangs 2 m above the ground over its edge.
        let plate = FormSpec(id: 1, name: "Plate", shape: .box(size: V3(4, 0.002, 4)), transform: Transform(position: V3(-2, height, 0)), material: black)
        var spec = table([plate], light: lamp(V3(0, 2, 0), radius: radius), ground: black.with(albedo: 0.5))
        // Look from below the plate, or it would hide its own shadow.
        spec.camera.position = V3(0.6, height * 0.8, 0.0001)
        spec.camera.target = V3(0, 0, 0)
        spec.camera.projection = .perspective
        spec.camera.focalLength = 24
        let l = try await luminance(spec, samples: 256)
        let p = Projector(spec.camera)
        func light(_ x: Double) -> Double {
            let q = p.project(V3(x, 0, 0))!
            let i = Int(q.y * Double(size)) * size + Int(q.x * Double(size)), d = (x * x + 4).squareRoot()
            // Undo the fall-off so that only the shadow remains.
            return mean(l, around: i, 1) * d * d * d
        }
        let full = light(0.3)
        let xs = stride(from: -0.3, through: 0.3, by: 0.002).map { $0 }
        let a = xs.first { light($0) > 0.05 * full }!, b = xs.first { light($0) > 0.95 * full }!
        return b - a
    }

    @Test func penumbraGrowsWithLampSizeAndDistance() async throws {
        // Full width is 2r · h / (2 - h). For a disc, 5%–95% of the light covers 0.805 of that.
        for (r, h) in [(0.1, 0.6), (0.2, 0.6), (0.1, 1.0), (0.2, 1.0)] {
            let want = 2 * r * h / (2 - h) * 0.805, got = try await penumbra(radius: r, height: h)
            #expect(abs(got - want) < max(0.2 * want, 0.012), "r \(r) h \(h): \(got) vs \(want)")
        }
    }

    @Test func colourBleedsFromAWallOntoTheGround() async throws {
        let red = MaterialSpec(name: "Red", albedo: V3(0.8, 0.05, 0.05)), white = MaterialSpec(name: "White", albedo: V3(0.8, 0.8, 0.8))
        let wall = FormSpec(id: 1, name: "Wall", shape: .box(size: V3(0.1, 1, 2)), transform: Transform(position: V3(-0.5, 0.5, 0)), material: red)
        let spec = table([wall], light: lamp(V3(1, 1.5, 0), radius: 0.1), ground: white)
        let c = try await SceneRenderer().radiance(of: spec, width: size, height: size, samples: 128)
        func redness(_ x: Double) -> Float { let v = c[pixel(spec, V3(x, 0, 0))]; return v.x / v.y }
        #expect(redness(-0.42) > redness(1.2) * 1.08)
    }

    @Test func bothIntersectorsAgree() async throws {
        let r = try SceneRenderer()
        try #require(r.usesAccelerationStructures)
        var spec = SceneSpec.basicForms
        spec.forms[1].material = .glazed
        let a = try await luminance(spec, samples: 32), b = try await luminance(spec, samples: 32, software: true)
        let error = zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / a.reduce(0, +)
        #expect(error < 0.01)
    }

    @Test(arguments: [V2.zero, V2(0.25, 0), V2(-0.1, 0.2)]) func fieldAgreesWithThePathTracer(shift: V2) async throws {
        // The drawing engine and the renderer must see the same values.
        var spec = SceneSpec.basicForms
        spec.camera.frame.aspect = 1
        spec.camera.frame.offset = shift
        spec.forms[0].material = .terracotta
        let f = LightField(ResolvedScene(spec), .init(height: size, shadowSamples: 16, bounceSamples: 16))
        let gpu = try await SceneRenderer().radiance(of: spec, width: size, height: size, samples: 128)
        let gain = spec.exposureGain
        var error = 0.0, count = 0.0
        for i in gpu.indices where f.form[i] >= 0 && f.form[i] < 4 {
            error += abs(Colour.lightness(min(Colour.luminance(gpu[i].double * gain), 1)) - Double(f.lightness[i]))
            count += 1
        }
        #expect(error / count < 2.5, "mean difference \(error / count) of 100")
    }

    @Test func furnaceNeitherGainsNorLosesLight() async throws {
        // In even light from all sides, a white matte ball disappears.
        let ball = FormSpec(id: 1, name: "Ball", shape: .sphere(radius: 0.6), material: MaterialSpec(name: "White", albedo: V3(1, 1, 1)))
        var spec = SceneSpec(camera: CameraSpec(position: V3(0, 0, 4), target: .zero, frame: FrameSpec(aspect: 1)), forms: [ball])
        spec.environment = EnvironmentSpec(hasGround: false, ambientLux: 100, ambientKelvin: 6500)
        let l = try await luminance(spec, samples: 64)
        #expect(abs(mean(l, around: size * size / 2 + size / 2, 6) / (100 / .pi) - 1) < 0.01)
    }
}

extension MaterialSpec {
    fileprivate func with(albedo: Double) -> MaterialSpec { MaterialSpec(name: name, albedo: V3(albedo, albedo, albedo)) }
}
