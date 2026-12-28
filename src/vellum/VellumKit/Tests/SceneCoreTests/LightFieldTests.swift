import Foundation
import Geometry
import SceneCore
import Testing
import simd

@Suite struct LightFieldTests {
    @Test func sunStandsWhereAstronomyPutsIt() {
        // At the equinox the noon sun stands at 90° less the latitude, due south, and rises due east.
        let noon = SunTime(hour: 12, dayOfYear: 81, latitude: 52)
        #expect(abs(noon.altitudeDegrees - 38) < 0.6)
        #expect(noon.direction.z > 0 && abs(noon.direction.x) < 1e-9)
        let dawn = SunTime(hour: 6, dayOfYear: 81, latitude: 52)
        #expect(abs(dawn.altitudeDegrees) < 0.6 && dawn.direction.x > 0.99)
        // Midsummer adds the tilt of the Earth.
        #expect(abs(SunTime(hour: 12, dayOfYear: 172, latitude: 52).altitudeDegrees - 61.44) < 0.1)
        #expect(SunTime(hour: 0, dayOfYear: 172, latitude: 52).altitudeDegrees < 0)
    }

    @Test func skyDimsAndReddensTowardsTheHorizon() {
        let high = ClearSky(altitudeDegrees: 60), low = ClearSky(altitudeDegrees: 5), set = ClearSky(altitudeDegrees: 0)
        #expect((90_000...115_000).contains(high.sunLux))
        #expect(high.sunLux > 3 * low.sunLux && low.sunLux > set.sunLux)
        #expect(high.sunKelvin > 5300 && set.sunKelvin < 2300)
        #expect(high.skyLux > low.skyLux && high.skyKelvin > high.sunKelvin)
        #expect(ClearSky(altitudeDegrees: -8).sunLux == 0)
    }

    @Test func blackBodyColoursAreInOrder() {
        let warm = Colour.blackBody(kelvin: 2700), white = Colour.blackBody(kelvin: 6504), cool = Colour.blackBody(kelvin: 12_000)
        for c in [warm, white, cool] { #expect(abs(Colour.luminance(c) - 1) < 1e-9) }
        #expect(warm.x > warm.y && warm.y > warm.z)
        #expect(cool.z > cool.x)
        // The Planckian point at 6504 K lies close to the white of the display.
        #expect(abs(white.x - 1) < 0.08 && abs(white.z - 1) < 0.08)
    }

    @Test func shadowsAreNamedByCause() throws {
        let scene = ResolvedScene(.basicForms), f = LightField(scene, .quick)
        let light = scene.spec.keyLightPlace!
        var cast = 0, turned = 0
        for i in f.form.indices where f.form[i] >= 0 {
            // The cosine is measured towards the lamp's centre.
            let want = dot(f.normal[i].double, normalize(light - f.position[i].double))
            #expect(abs(Double(f.facing[i]) - want) < 1e-4)
            if f.isShaded(i) { if f.facing[i] > 0.1 { cast += 1; #expect(f.blocker[i] >= 0) } else { turned += 1 } }
        }
        #expect(cast > 200 && turned > 200)
    }

    @Test func fieldIsRepeatable() {
        let s = ResolvedScene(.basicForms)
        #expect(LightField(s, .quick).lightness == LightField(s, .quick).lightness)
    }
}

extension SceneSpec {
    fileprivate var keyLightPlace: V3? { if case .lamp(let p, _, _) = lights.first?.kind { p } else { nil } }
}

@Suite struct ValueGroupTests {
    @Test func findsTheNaturalGroups() {
        let l = [Float](repeating: 20, count: 30) + [Float](repeating: 24, count: 30) + [Float](repeating: 60, count: 100) + [Float](repeating: 90, count: 20)
        let g = ValueGroups(l, count: 3)
        #expect(g.values == [22, 60, 90])
        #expect(g.value(of: 24) == 22 && g.value(of: 58) == 60 && g.value(of: 100) == 90)
        // No more groups than there are values.
        #expect(ValueGroups([50, 50], count: 4).values == [50])
        #expect(ValueGroups(l, count: 2).limits.count == 1)
    }

    @Test func threeValuesSeparateLightFromShadow() {
        let scene = ResolvedScene(.basicForms), f = LightField(scene, .quick), g = ValueGroups(f.lightness, count: 3)
        #expect(g.values.count == 3 && g.values == g.values.sorted())
        // On the sphere, the fully lit side and the shadow side fall into different groups.
        let sphere = f.form.indices.filter { f.form[$0] == 1 }
        let lit = sphere.filter { f.facing[$0] > 0.8 }.map { g.value(of: Double(f.lightness[$0])) }, dark = sphere.filter { f.facing[$0] < -0.1 }.map { g.value(of: Double(f.lightness[$0])) }
        #expect((lit.min() ?? 0) > (dark.max() ?? 100))
    }
}
