import Geometry
import Foundation
import simd

/// Daylight on a clear day, from the height of the sun.
public struct ClearSky: Sendable, Hashable {
    /// Illuminance on a surface facing the sun, in lux.
    public var sunLux: Double
    public var sunKelvin: Double
    /// Illuminance of level ground by the sky alone, in lux.
    public var skyLux: Double
    public var skyKelvin: Double

    public init(altitudeDegrees h: Double) {
        guard h > -1 else {
            // Dusk: only the sky is left, fading by about a factor ten for every 4 degrees.
            (sunLux, sunKelvin) = (0, 2000)
            skyLux = max(400 * pow(10, (h + 1) / 4), 0.5)
            skyKelvin = 11_000
            return
        }
        let a = max(h, 0)
        // Air mass: Kasten and Young (1989). It is 1 overhead and about 38 at the horizon.
        let mass = 1 / (sin(a.radians) + 0.50572 * pow(a + 6.07995, -1.6364))
        // Extinction in the visual band on a clear day, about 0.21 per air mass (IES handbook), 128 klx outside the atmosphere.
        sunLux = 128_000 * exp(-0.21 * mass)
        // Blue scatters out of the direct beam, so the sun reddens along a longer path. Fitted to 5600 K high up and 2000 K at the horizon.
        sunKelvin = 2000 + 3700 * exp(-0.075 * (mass - 1)) * (1 - exp(-(a + 1.2) / 5))
        // Clear sky illuminance: IES handbook, 0.8 + 15.5 √sin(h) klx.
        skyLux = 800 + 15_500 * max(sin(a.radians), 0).squareRoot()
        skyKelvin = 9000 + 2500 * exp(-a / 12)
    }
}

extension SceneSpec {
    /// Sets the sun and the sky together for a time of day.
    public mutating func setSun(_ time: SunTime, id: Int) {
        let sky = ClearSky(altitudeDegrees: time.altitudeDegrees)
        guard var l = self[light: id], case .sun(_, let diameter, _) = l.kind else { return }
        l.kind = .sun(time: time, angularDiameter: diameter, lux: sky.sunLux)
        l.kelvin = sky.sunKelvin
        self[light: id] = l
        environment.ambientLux = sky.skyLux
        environment.ambientKelvin = sky.skyKelvin
    }

    /// Turns the lamps off and the sun on, or back again, with the surroundings that belong to each.
    public mutating func setDaylight(_ isDay: Bool) {
        var sun: Int?
        for i in lights.indices {
            if case .sun = lights[i].kind { lights[i].isOn = isDay; sun = sun ?? lights[i].id } else { lights[i].isOn = !isDay }
        }
        if isDay {
            let id = sun ?? nextLightID
            if sun == nil { lights.append(LightSpec(id: id, name: "Sun", kind: .sun(time: SunTime(hour: 10), angularDiameter: 0.53, lux: 1), kelvin: 5500)) }
            if case .sun(let time, _, _) = self[light: id]?.kind { setSun(time, id: id) }
        } else {
            let room = EnvironmentSpec()
            environment.ambientLux = room.ambientLux
            environment.ambientKelvin = room.ambientKelvin
        }
    }

    public var hasDaylight: Bool { lights.contains { if case .sun = $0.kind { $0.isOn } else { false } } }
}
