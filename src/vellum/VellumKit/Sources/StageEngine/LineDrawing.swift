import Foundation
import Geometry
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
            case .terminator, .castShadow: .shadowEdge
            }
            return Stroke(line: l.points, role: role, weight: weight(l), taper: l.kind == .slice ? 0.6 : 0.3, formID: l.formID)
        }
    }

    /// Outlines of the shadows of the main light. A terminator is a gradual turn, so it is drawn lighter than a cast edge.
    public func shadowEdges() -> [Stroke] {
        guard let light = scene.spec.keyLight else { return [] }
        return extractor.shadowEdges(of: light).filter { $0.isVisible && $0.points.pathLength > 0.02 }.map { l in
            Stroke(line: l.points, role: .shadowEdge, weight: l.kind == .castShadow ? 1.1 : 0.9, strength: l.kind == .castShadow ? 1.1 : 0.75, formID: l.formID)
        }
    }

    public func hidden(_ lines: [TracedLine]) -> [Stroke] {
        lines.filter { !$0.isVisible }.map { Stroke(line: $0.points, role: .hidden, taper: 0.4, formID: $0.formID) }
    }
}

extension SceneSpec {
    /// The light that falls strongest on the middle of the scene.
    public var keyLight: ResolvedLight? {
        resolvedLights.max { Colour.luminance($0.illuminance(at: camera.target)) < Colour.luminance($1.illuminance(at: camera.target)) }
    }

    /// Direction towards the strongest light, as seen from the middle of the scene.
    public var keyLightDirection: V3? { keyLight.map { $0.isSun ? $0.place : normalize($0.place - camera.target) } }
}
