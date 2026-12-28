import Foundation
import Geometry
import SceneCore
import simd

/// How a shadow is plotted: rays from the light graze a form and land behind it, and on the ground they run straight
/// away from the point below the light.
public struct LightGuide: Sendable {
    public struct Ray: Sendable {
        /// Where the ray grazes the form and where it lands, in space.
        public var grazing: V3
        public var landing: V3
        /// The ray in the picture, from the light (or from its direction) to where it lands.
        public var line: (V2, V2)
        /// The same ray seen from straight above, drawn on the ground. Nil when it lands on something else.
        public var plan: (V2, V2)?
    }
    public private(set) var rays: [Ray] = []
    /// The middle of a lamp in the picture and the point on the ground below it. Nil for the sun and behind the eye.
    public private(set) var lamp: V2?
    public private(set) var foot: V2?

    public init(_ scene: ResolvedScene, light: ResolvedLight, formID: Int?) {
        let p = scene.projector
        if !light.isSun {
            lamp = p.project(light.place)
            foot = p.project(V3(light.place.x, 0, light.place.z))
        }
        guard let index = scene.forms.firstIndex(where: { $0.id == formID }) else { return }
        let mesh = scene.forms[index].mesh
        // Vertices on the outline that the light sees: lit, with the form itself out of the way behind them.
        var edge: [(grazing: V3, landing: V3)] = []
        for (position, normal) in zip(mesh.positions, mesh.normals) {
            let v = position.double, start = v + normal.double * scene.lift
            let toLight = light.isSun ? light.place : normalize(light.place - start)
            guard !scene.bvh.isBlocked(origin: start.float, direction: toLight.float, maxDistance: light.isSun ? 1000 : Float(max(distance(start, light.place) - light.radius, 1e-4))),
                  let hit = scene.bvh.closestHit(origin: start.float, direction: (-toLight).float, maxDistance: 60),
                  Int(scene.formOfTriangle[hit.triangle]) != index else { continue }
            let landing = start - toLight * Double(hit.distance)
            // Where form and shadow touch there is nothing to plot.
            if distance(landing, v) > 0.03 * scene.extent { edge.append((v, landing)) }
        }
        guard !edge.isEmpty else { return }
        let middle = ((mesh.bounds.min + mesh.bounds.max) / 2).double
        let away = light.isSun ? -light.place : normalize(middle - light.place)
        let level = V3(away.x, 0, away.z), side = length(level) > 1e-6 ? normalize(cross(level, .yAxis)) : V3.xAxis
        // The tip of the shadow and both of its sides tell the whole story.
        let scores: [(V3, V3) -> Double] = [{ g, l in g.y * 4 + dot(l, away) }, { _, l in dot(l, side) }, { _, l in -dot(l, side) }]
        for score in scores {
            guard let best = edge.max(by: { score($0.grazing, $0.landing) < score($1.grazing, $1.landing) }),
                  !rays.contains(where: { distance($0.landing, best.landing) < 0.02 * scene.extent }) else { continue }
            let back = normalize(best.grazing - best.landing)
            let from = light.isSun ? best.grazing + back * max(0.4 * scene.extent, 0.8 * distance(best.grazing, best.landing)) : light.place
            guard let line = p.project(from, best.landing) else { continue }
            var plan: (V2, V2)?
            if best.landing.y < 0.005 { plan = p.project(V3(light.isSun ? best.grazing.x : from.x, 0, light.isSun ? best.grazing.z : from.z), V3(best.landing.x, 0, best.landing.z)) }
            rays.append(Ray(grazing: best.grazing, landing: best.landing, line: line, plan: plan))
        }
    }
}
