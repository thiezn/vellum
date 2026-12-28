import CoreGraphics
import Foundation
import Interaction
import ImageIO
import Geometry
import SceneCore
import StageEngine
import SwiftUI
import UniformTypeIdentifiers

/// Small line drawings of scenes, for browsing.
enum PlateThumbnail {
    nonisolated static func strokes(_ scene: SceneSpec, showsGuide: Bool = true) -> [Stroke] {
        let drawing = LineDrawing(ResolvedScene(scene, detail: 64))
        let lines = drawing.extractor.outlines() + drawing.extractor.intersections()
        let guided = Set(scene.forms.filter { if case .box = $0.shape { true } else { false } }.prefix(1).map(\.id))
        let guide = showsGuide ? PerspectiveGuide(scene, forms: guided).strokes(aspect: scene.camera.frame.aspect) : []
        return guide + drawing.hidden(lines) + drawing.visible(lines)
    }

    nonisolated static func image(_ scene: SceneSpec, height: Int, showsGuide: Bool = true) -> CGImage? {
        PlateRenderer.image(strokes(scene, showsGuide: showsGuide), aspect: scene.camera.frame.aspect, height: height)
    }

    nonisolated static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }

    nonisolated static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}

/// A line drawing of a scene that appears when it is ready.
struct ScenePreview: View {
    let scene: SceneSpec
    var showsGuide = true
    @State private var strokes: [Stroke] = []

    var body: some View {
        GeometryReader { g in
            let aspect = scene.camera.frame.aspect, height = min(g.size.height, g.size.width / aspect)
            StrokeCanvas(strokes: strokes, frame: PlateFrame(rect: CGRect(x: (g.size.width - height * aspect) / 2, y: (g.size.height - height) / 2, width: height * aspect, height: height)))
        }
        .task(id: scene) { strokes = await Self.make(scene, showsGuide) }
        .accessibilityHidden(true)
    }

    @concurrent private static func make(_ s: SceneSpec, _ guide: Bool) async -> [Stroke] { PlateThumbnail.strokes(s, showsGuide: guide) }
}
