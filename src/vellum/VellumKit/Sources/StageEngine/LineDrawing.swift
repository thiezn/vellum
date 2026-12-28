import Foundation
import SceneCore
import simd

/// Turns traced lines into weighted marks.
public struct LineDrawing: Sendable {
    public let scene: ResolvedScene
    public let extractor: LineExtractor

    public init(_ scene: ResolvedScene) {
        self.scene = scene
        extractor = LineExtractor(scene)
    }

    /// Line weight for a visible line: heavier when near, and heavier on the side away from the light.
    private func weight(_ line: TracedLine) -> Double {
        let depths = scene.forms.filter { $0.id != ResolvedScene.groundID }.map { form -> Double in
            let b = form.mesh.bounds
            return scene.projector.depth(((b.min + b.max) / 2).double)
        }
        let middle = depths.isEmpty ? line.depth : depths.reduce(0, +) / Double(depths.count)
        let near = (middle / max(line.depth, 0.1)).clamped(0.72, 1.3)
        guard let light = scene.spec.keyLightDirection else { return near }
        return near * (1 - 0.28 * dot(line.normal, light))
    }

    public func visible(_ lines: [TracedLine]) -> [Stroke] {
        lines.filter(\.isVisible).map { l in
            let role: StrokeRole = switch l.kind {
            case .contour: .contour
            case .crease: .crease
            case .slice: .crossContour
            case .intersection: .intersection
            }
            return Stroke(line: l.points, role: role, weight: weight(l), taper: l.kind == .slice ? 0.6 : 0.3, formID: l.formID)
        }
    }

    public func hidden(_ lines: [TracedLine]) -> [Stroke] {
        lines.filter { !$0.isVisible }.map { Stroke(line: $0.points, role: .hidden, taper: 0.4, formID: $0.formID) }
    }
}

extension SceneSpec {
    /// Direction towards the strongest light, as seen from the middle of the scene.
    public var keyLightDirection: V3? {
        var best: (V3, Double)?
        for l in lights where l.isOn {
            let (d, e): (V3, Double) = switch l.kind {
            case .lamp(let p, _, let lumens): (normalize(p - camera.target), lumens / (4 * .pi * max(distance_squared(p, camera.target), 0.01)))
            case .sun(let time, _, let lux): (time.direction, time.altitudeDegrees > 0 ? lux : 0)
            }
            if e > best?.1 ?? 0 { best = (d, e) }
        }
        return best?.0
    }
}
