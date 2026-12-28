import Foundation
import Geometry
import SceneCore
import simd

/// The sky as a disc: overhead in the middle, the horizon at the rim, the far side of the scene at the top.
/// Positions on the pad run from -1 to 1, with y down.
public nonisolated enum LightDome {
    /// Level directions as the camera sees them: right, and away from the eye.
    private static func directions(_ camera: CameraSpec) -> (right: V3, away: V3) {
        let r = Projector(camera).right, right = normalize(V3(r.x, 0, r.z))
        return (right, cross(.yAxis, right))
    }

    public static func pad(_ direction: V3, _ camera: CameraSpec) -> V2 {
        let (right, away) = directions(camera), d = normalize(direction)
        let flat = V2(dot(d, right), -dot(d, away)), l = length(flat)
        return l < 1e-9 ? .zero : flat / l * (1 - asin(d.y.clamped(-1, 1)) / (.pi / 2))
    }

    public static func direction(_ pad: V2, _ camera: CameraSpec) -> V3 {
        let (right, away) = directions(camera), r = length(pad).clamped(0, 1)
        guard r > 1e-9 else { return .yAxis }
        let h = (1 - r) * .pi / 2, flat = pad / length(pad)
        return (right * flat.x - away * flat.y) * cos(h) + .yAxis * sin(h)
    }

    /// The hour of the day at which the sun comes closest to a place on the pad.
    public static func hour(nearest pad: V2, _ time: SunTime, _ camera: CameraSpec) -> Double {
        path(time, camera).min { distance_squared($0.pad, pad) < distance_squared($1.pad, pad) }?.hour ?? time.hour
    }

    /// The sun's path over the pad while it is up, in steps of three minutes.
    public static func path(_ time: SunTime, _ camera: CameraSpec) -> [(hour: Double, pad: V2)] {
        (0...480).compactMap { k in
            var t = time
            t.hour = Double(k) / 20
            let d = t.direction
            return d.y > 0 ? (t.hour, LightDome.pad(d, camera)) : nil
        }
    }
}
