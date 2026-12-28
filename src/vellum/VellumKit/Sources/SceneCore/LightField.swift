import Geometry
import Dispatch
import Foundation
import simd

/// What the eye meets at each place in the picture, and how light falls there. Computed on the CPU, repeatably,
/// at the modest resolution that labels, shadow shapes and hatching need.
public struct LightField: Sendable {
    public struct Quality: Sendable {
        public var height: Int
        public var shadowSamples: Int
        public var bounceSamples: Int
        public init(height: Int, shadowSamples: Int, bounceSamples: Int) {
            self.height = height
            self.shadowSamples = shadowSamples
            self.bounceSamples = bounceSamples
        }
        /// For labels that follow a moving scene.
        public static let quick = Quality(height: 150, shadowSamples: 8, bounceSamples: 8)
        /// For drawings.
        public static let fine = Quality(height: 360, shadowSamples: 16, bounceSamples: 16)
    }

    public let width: Int
    public let height: Int
    public let aspect: Double
    /// Index into the scene's forms, or -1 for the backdrop.
    public private(set) var form: [Int32]
    public private(set) var depth: [Float]
    public private(set) var normal: [F3]
    public private(set) var position: [F3]
    /// Cosine of the angle between the surface and the key light; negative when turned away.
    public private(set) var facing: [Float]
    /// Part of the key light that is not blocked by something else, 0 to 1. Meaningful where `facing` is positive.
    public private(set) var visibility: [Float]
    /// The form that blocks most of the key light, or -1.
    public private(set) var blocker: [Int32]
    /// Light arriving from everything but the lights themselves, relative to white in full light.
    public private(set) var indirect: [Float]
    /// Lightness as displayed, 0 (black) to 100 (paper white). Includes the surface's own colour.
    public private(set) var lightness: [Float]

    public init(_ scene: ResolvedScene, _ quality: Quality = .fine) {
        // Tall pictures get as many pixels across as square ones.
        let a = scene.projector.aspect, h = Int(Double(quality.height) / FrameSpec.markScale(aspect: a).clamped(0.4, 1)), w = max(8, Int((Double(h) * a).rounded())), count = w * h
        width = w
        height = h
        aspect = a
        let lights = scene.spec.resolvedLights, target = scene.spec.camera.target
        let key = lights.indices.max { Colour.luminance(lights[$0].illuminance(at: target)) < Colour.luminance(lights[$1].illuminance(at: target)) }
        let ambient = scene.spec.ambientLuminance.float, gain = scene.spec.exposureGain.float
        let albedo = scene.forms.map { $0.material.albedo.float }
        let coats = scene.forms.map { (gloss: Float($0.material.gloss), blur: Float($0.material.roughness * $0.material.roughness)) }
        let weights = Colour.luminanceWeights.float, lift = Float(scene.lift / 2)
        // Even directions over the unit square (R2 sequence).
        let even = (0..<256).map { SIMD2<Float>(Float((0.5 + 0.7548776662 * Double($0)).truncatingRemainder(dividingBy: 1)), Float((0.5 + 0.5698402910 * Double($0)).truncatingRemainder(dividingBy: 1))) }

        var form = [Int32](repeating: -1, count: count), depth = [Float](repeating: .infinity, count: count)
        var normal = [F3](repeating: .zero, count: count), position = normal
        // Without a key light nothing is in its shadow.
        var facing = [Float](repeating: key == nil ? 1 : 0, count: count), visibility = facing
        var blocker = [Int32](repeating: -1, count: count)
        var direct = [F3](repeating: .zero, count: count), indirect = direct, mirrored = direct

        struct Out: @unchecked Sendable {
            var form, blocker: UnsafeMutablePointer<Int32>
            var depth, facing, visibility: UnsafeMutablePointer<Float>
            var normal, position, direct, indirect, mirrored: UnsafeMutablePointer<F3>
        }

        /// Light arriving at a surface from all lamps and the sun: illuminance / π.
        @Sendable func arriving(_ p: F3, _ n: F3, _ samples: Int, _ shift: SIMD2<Float>, record: ((Int, Float, Float, Int32) -> Void)?) -> F3 {
            var sum = F3.zero
            for (i, l) in lights.enumerated() {
                let axis: F3, spread: Float, reach: Float, strength: F3
                if l.isSun {
                    axis = l.place.float
                    spread = Float(tan(l.radius))
                    reach = 1000
                    strength = l.strength.float / .pi
                } else {
                    let d = l.place.float - p, dist = simd_length(d)
                    axis = d / dist
                    spread = Float(l.radius) / dist
                    reach = dist - Float(l.radius)
                    strength = l.strength.float * Float(l.radius * l.radius) / (dist * dist)
                }
                let c = dot(n, axis)
                let u = normalize(abs(axis.y) < 0.9 ? cross(F3(0, 1, 0), axis) : cross(F3(1, 0, 0), axis)), v = cross(axis, u)
                var open: Float = 0, received: Float = 0, blockedBy: Int32 = -1
                if c > -spread {
                    for s in 0..<samples {
                        var r = even[s & 255] + shift
                        r -= r.rounded(.down)
                        // A disc facing the surface stands in for the lamp's sphere.
                        let radius = spread * r.x.squareRoot(), angle = 2 * Float.pi * r.y
                        let dir = normalize(axis + u * (cos(angle) * radius) + v * (sin(angle) * radius))
                        let cosine = dot(n, dir)
                        let start = p + n * lift
                        if let hit = scene.bvh.closestHit(origin: start, direction: dir, minDistance: 1e-5, maxDistance: reach) {
                            blockedBy = scene.formOfTriangle[hit.triangle]
                        } else {
                            open += 1
                            received += max(cosine, 0)
                        }
                    }
                }
                sum += strength * (received / Float(samples))
                if i == key { record?(i, c, open / Float(samples), open < Float(samples) * 0.5 ? blockedBy : -1) }
            }
            return sum
        }

        form.withUnsafeMutableBufferPointer { form in depth.withUnsafeMutableBufferPointer { depth in
        normal.withUnsafeMutableBufferPointer { normal in position.withUnsafeMutableBufferPointer { position in
        facing.withUnsafeMutableBufferPointer { facing in visibility.withUnsafeMutableBufferPointer { visibility in
        blocker.withUnsafeMutableBufferPointer { blocker in direct.withUnsafeMutableBufferPointer { direct in
        indirect.withUnsafeMutableBufferPointer { indirect in mirrored.withUnsafeMutableBufferPointer { mirrored in
            let out = Out(form: form.baseAddress!, blocker: blocker.baseAddress!, depth: depth.baseAddress!, facing: facing.baseAddress!, visibility: visibility.baseAddress!, normal: normal.baseAddress!, position: position.baseAddress!, direct: direct.baseAddress!, indirect: indirect.baseAddress!, mirrored: mirrored.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: h) { y in
                for x in 0..<w {
                    let i = y * w + x
                    let ray = scene.projector.ray(through: V2((Double(x) + 0.5) / Double(h), (Double(y) + 0.5) / Double(h)))
                    let d = ray.direction.float
                    guard let hit = scene.bvh.closestHit(origin: ray.origin.float, direction: d, minDistance: 0.001) else { continue }
                    let f = scene.formOfTriangle[hit.triangle], p = ray.origin.float + d * hit.distance
                    var n = scene.normal(at: hit)
                    if dot(scene.faceNormal(hit.triangle), d) > 0 { n = -n }
                    out.form[i] = f
                    out.depth[i] = Float(scene.projector.depth(p.double))
                    out.normal[i] = n
                    out.position[i] = p
                    // Interleaved noise: neighbouring pixels complement each other, which the filter then averages.
                    let noise = (52.9829189 * (0.06711056 * Float(x) + 0.00583715 * Float(y)).truncatingRemainder(dividingBy: 1)).truncatingRemainder(dividingBy: 1)
                    let shift = SIMD2(noise, (noise * 7.13 + 0.37).truncatingRemainder(dividingBy: 1))
                    out.direct[i] = arriving(p, n, quality.shadowSamples, shift) { _, c, open, by in
                        out.facing[i] = c
                        out.visibility[i] = open
                        out.blocker[i] = by
                    }
                    // A glossy coat mirrors the lamps. It is kept apart, because the coat has no colour of its own.
                    let coat = coats[Int(f)]
                    if coat.gloss > 0 {
                        let m = d - n * (2 * dot(d, n)), fresnel = 0.04 + 0.96 * pow(1 - max(-dot(d, n), 0), 5)
                        for l in lights {
                            let to = l.isSun ? l.place.float : l.place.float - p, dist = simd_length(to), axis = to / dist
                            let spread = l.isSun ? Float(l.radius) : Float(l.radius) / dist, angle = acos(min(dot(m, axis), 1))
                            // Roughness widens the image and thins it out by as much.
                            let width = spread + 1.4 * coat.blur
                            guard angle < width, dot(n, axis) > 0, !scene.bvh.isBlocked(origin: p + n * lift, direction: axis, maxDistance: l.isSun ? 1000 : dist - Float(l.radius)) else { continue }
                            let luminance = l.isSun ? l.strength.float / (.pi * spread * spread) : l.strength.float
                            out.mirrored[i] += luminance * (fresnel * coat.gloss * (spread / width) * (spread / width))
                        }
                    }
                    // One gathered bounce, plus the even surroundings beyond it.
                    var gathered = F3.zero
                    let u = normalize(abs(n.y) < 0.9 ? cross(F3(0, 1, 0), n) : cross(F3(1, 0, 0), n)), v = cross(n, u)
                    for s in 0..<quality.bounceSamples {
                        var r = even[(s + 97) & 255] + shift
                        r -= r.rounded(.down)
                        let radius = r.x.squareRoot(), angle = 2 * Float.pi * r.y
                        let dir = u * (cos(angle) * radius) + v * (sin(angle) * radius) + n * (1 - r.x).squareRoot()
                        if let b = scene.bvh.closestHit(origin: p + n * lift, direction: dir) {
                            var bn = scene.normal(at: b)
                            if dot(bn, dir) > 0 { bn = -bn }
                            let q = p + dir * b.distance
                            // Beyond the second bounce, assume the average light of the room.
                            gathered += albedo[Int(scene.formOfTriangle[b.triangle])] * (arriving(q, bn, 1, shift, record: nil) + ambient * 0.6)
                        } else { gathered += ambient }
                    }
                    out.indirect[i] = gathered / Float(quality.bounceSamples)
                }
            }
        } } } } } } } } } }

        self.form = form
        self.depth = depth
        self.normal = normal
        self.position = position
        self.facing = facing
        self.visibility = visibility
        self.blocker = blocker
        self.indirect = []
        self.lightness = []
        let smoothIndirect = filtered(filtered(indirect, step: 1), step: 2), smoothDirect = filtered(direct, step: 1)

        // The backdrop shows as the renderer draws it.
        let wall = (lights.reduce(scene.spec.ambientLuminance * .pi) { $0 + $1.illuminance(at: target) * 0.3 } * scene.spec.environment.ground.albedo / .pi).float
        self.indirect = smoothIndirect.map { dot($0 * gain, weights) }
        self.lightness = (0..<count).map { i in
            let light = form[i] < 0 ? wall : (smoothDirect[i] + smoothIndirect[i]) * albedo[Int(form[i])] + mirrored[i]
            return Float(Colour.lightness(Double(min(dot(light * gain, weights), 1))))
        }
    }

    /// Averages over neighbours on the same, similarly turned surface.
    private func filtered(_ v: [F3], step: Int) -> [F3] {
        var out = v
        out.withUnsafeMutableBufferPointer { o in
            struct Box: @unchecked Sendable { var p: UnsafeMutablePointer<F3> }
            let box = Box(p: o.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for x in 0..<width {
                    let i = y * width + x
                    guard form[i] >= 0 else { continue }
                    var sum = F3.zero, total: Float = 0
                    for dy in -2...2 {
                        for dx in -2...2 {
                            let xx = x + dx * step, yy = y + dy * step
                            guard xx >= 0, yy >= 0, xx < width, yy < height else { continue }
                            let j = yy * width + xx
                            guard form[j] == form[i], dot(normal[i], normal[j]) > 0.9, abs(visibility[i] - visibility[j]) < 0.35 else { continue }
                            let k: Float = (dx == 0 ? 1.5 : abs(dx) == 1 ? 1 : 0.5) * (dy == 0 ? 1.5 : abs(dy) == 1 ? 1 : 0.5)
                            sum += v[j] * k
                            total += k
                        }
                    }
                    box.p[i] = sum / total
                }
            }
        }
        return out
    }

    // MARK: Reading

    public func index(_ x: Int, _ y: Int) -> Int { y * width + x }
    public func index(at plate: V2) -> Int? {
        let x = Int(plate.x * Double(height)), y = Int(plate.y * Double(height))
        return plate.x >= 0 && plate.y >= 0 && x < width && y < height ? index(x, y) : nil
    }
    public func plate(_ i: Int) -> V2 { V2(Double(i % width) + 0.5, Double(i / width) + 0.5) / Double(height) }

    /// Key light received, 0 to 1: how squarely the surface faces it, times how much gets through.
    public func received(_ i: Int) -> Float { max(facing[i], 0) * visibility[i] }

    /// In the shadow of the key light, by turning away (form shadow) or by being blocked (cast shadow).
    public func isShaded(_ i: Int) -> Bool { form[i] >= 0 && (facing[i] <= 0 || visibility[i] < 0.5) }
}
