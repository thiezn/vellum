import Geometry
import Foundation
import simd

/// Colour of light, in linear Rec. 709 primaries.
public enum Colour {
    public static let luminanceWeights = V3(0.2126, 0.7152, 0.0722)
    public static func luminance(_ c: V3) -> Double { dot(c, luminanceWeights) }

    /// The colour of a black body at a temperature, scaled to luminance 1.
    public static func blackBody(kelvin: Double) -> V3 {
        // Chromaticity of the Planckian locus: Kim et al. (2002), valid from 1667 K to 25000 K.
        let t = kelvin.clamped(1667, 25_000), i = 1000 / t
        let x = t < 4000
            ? -0.2661239 * i * i * i - 0.2343589 * i * i + 0.8776956 * i + 0.179910
            : -3.0258469 * i * i * i + 2.1070379 * i * i + 0.2226347 * i + 0.240390
        let y: Double = if t < 2222 { -1.1063814 * x * x * x - 1.34811020 * x * x + 2.18555832 * x - 0.20219683 }
            else if t < 4000 { -0.9549476 * x * x * x - 1.37418593 * x * x + 2.09137015 * x - 0.16748867 }
            else { 3.0817580 * x * x * x - 5.87338670 * x * x + 3.75112997 * x - 0.37001483 }
        let rgb = linear(fromXYZ: V3(x / y, 1, (1 - x - y) / y))
        // Deep reds fall just outside Rec. 709; clip and restore the luminance.
        let c = simd_max(rgb, V3(repeating: 0))
        return c / luminance(c)
    }

    public static func linear(fromXYZ c: V3) -> V3 {
        V3(3.2404542 * c.x - 1.5371385 * c.y - 0.4985314 * c.z, -0.9692660 * c.x + 1.8760108 * c.y + 0.0415560 * c.z, 0.0556434 * c.x - 0.2040259 * c.y + 1.0572252 * c.z)
    }

    /// CIE lightness, 0 (black) to 100 (white), from relative luminance. Equal steps look equally far apart.
    public static func lightness(_ y: Double) -> Double { y > 216.0 / 24389 ? 116 * cbrt(y) - 16 : y * 24389 / 27 }

    public static func encode(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
    public static func decode(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
}

/// A light in physical units, ready for shading. Shared by the CPU solver and the GPU.
public struct ResolvedLight: Sendable, Hashable {
    /// Centre of a lamp, or the unit direction towards the sun.
    public var place: V3
    public var isSun: Bool
    /// Lamp radius in metres, or the sun's angular radius in radians.
    public var radius: Double
    /// Lamp: luminance of its surface in cd/m². Sun: illuminance on a surface facing it, in lux. Linear RGB.
    public var strength: V3

    public init(place: V3, isSun: Bool, radius: Double, strength: V3) {
        self.place = place
        self.isSun = isSun
        self.radius = radius
        self.strength = strength
    }

    /// Illuminance on a surface at `p` that faces the light, without shadow.
    public func illuminance(at p: V3) -> V3 {
        if isSun { return strength }
        let d2 = max(distance_squared(place, p), radius * radius)
        return strength * .pi * radius * radius / d2
    }
}

extension SceneSpec {
    public var resolvedLights: [ResolvedLight] {
        lights.filter(\.isOn).compactMap { l in
            let tint = Colour.blackBody(kelvin: l.kelvin)
            switch l.kind {
            case .lamp(let p, let r, let lumens):
                let r = max(r, 0.002)
                // A sphere glowing evenly: exitance = lumens / area, luminance = exitance / π.
                return ResolvedLight(place: p, isSun: false, radius: r, strength: tint * lumens / (4 * .pi * r * r * .pi))
            case .sun(let time, let diameter, let lux):
                let d = time.direction
                guard d.y > 0 else { return nil }
                return ResolvedLight(place: d, isSun: true, radius: max(diameter, 0.05).radians / 2, strength: tint * lux)
            }
        }
    }

    /// Luminance of the even surroundings, linear RGB.
    public var ambientLuminance: V3 { Colour.blackBody(kelvin: environment.ambientKelvin) * environment.ambientLux / .pi }

    /// Multiplies luminance so that a white surface facing the light lands just under paper white, with the eye's
    /// partial adaptation to the colour of the main light.
    public var exposureGain: V3 {
        let ambient = Colour.blackBody(kelvin: environment.ambientKelvin) * environment.ambientLux
        let falling = resolvedLights.map { $0.illuminance(at: camera.target) }
        let total = falling.reduce(ambient, +)
        let key = (falling + [ambient]).max { Colour.luminance($0) < Colour.luminance($1) } ?? ambient
        let gain = 0.88 * .pi / max(Colour.luminance(total), 1e-6) * pow(2, environment.exposure)
        let tint = simd_max((Colour.luminance(key) > 0 ? key : V3(1, 1, 1)) / max(Colour.luminance(key), 1e-9), V3(repeating: 0.05))
        let adaptation = 0.72
        let white = V3(pow(tint.x, adaptation), pow(tint.y, adaptation), pow(tint.z, adaptation))
        return gain / white * Colour.luminance(white)
    }
}
