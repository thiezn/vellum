import Geometry
import SceneCore
import simd

// Mirrors of the structs in Shared.h.

struct GPUFrame {
    var origin: SIMD4<Float>
    var right: SIMD4<Float>
    var up: SIMD4<Float>
    var forward: SIMD4<Float>
    var lens: SIMD4<Float>
    var window: SIMD4<Float>
    var target: SIMD4<Float>
    var ambient: SIMD4<Float>
    var backdrop: SIMD4<Float>
    var size: SIMD4<UInt32>
    var options: SIMD4<UInt32>
}

struct GPUMaterial {
    var albedo: SIMD4<Float>
    var coat: SIMD4<Float>
    init(_ m: MaterialSpec) {
        albedo = SIMD4(m.albedo.float, Float(m.roughness))
        coat = SIMD4(Float(m.gloss), 0, 0, 0)
    }
}

struct GPULight {
    var place: SIMD4<Float>
    var strength: SIMD4<Float>
    init(_ l: ResolvedLight) {
        place = SIMD4(l.place.float, l.isSun ? 1 : 0)
        strength = SIMD4(l.strength.float, Float(l.radius))
    }
}

struct GPUFilterStep {
    var step: SIMD4<Int32>
    var strength: SIMD4<Float>
}

struct GPUDisplay {
    var gain: SIMD4<Float>
    var used: SIMD4<Float>
    var accent: SIMD4<Float>
    var limits = SIMD4<Float>()
    var values = SIMD4<Float>()
    var lastValue = SIMD4<Float>()
}
