import MetalKit
import Geometry
import SceneCore
import StageEngine
import SwiftUI

/// Shows marks in a drawing medium. Draws only when something changes. Give it the plate's aspect ratio.
public struct DrawingView {
    let layers: [DrawingLayer]
    let medium: Medium
    let aspect: Double
    let showsPaper: Bool
    /// The part of the plate that the view shows, in plate heights. All of it when nil.
    let window: CGRect?
    var onError: (any Error) -> Void

    public init(_ layers: [DrawingLayer], medium: Medium, aspect: Double, showsPaper: Bool = true, window: CGRect? = nil, onError: @escaping (any Error) -> Void = { _ in }) {
        self.layers = layers
        self.medium = medium
        self.aspect = aspect
        self.showsPaper = showsPaper
        self.window = window
        self.onError = onError
    }

    @MainActor public final class Coordinator: NSObject, MTKViewDelegate {
        var renderer: MediaRenderer?
        var shown: DrawingView?

        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        public func draw(in view: MTKView) {
            guard let renderer, let shown, view.drawableSize.height >= 8, let commands = renderer.queue.makeCommandBuffer(),
                  let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let e = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            do {
                try renderer.encode(shown.layers, medium: shown.medium, aspect: shown.aspect, window: shown.window, pixelHeight: view.drawableSize.height, showsPaper: shown.showsPaper, into: e)
            } catch { shown.onError(error) }
            e.endEncoding()
            commands.present(drawable)
            commands.commit()
        }
    }
    @MainActor public func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor private func make(_ c: Coordinator) -> MTKView {
        let v = MTKView()
        do {
            let renderer = try MediaRenderer()
            c.renderer = renderer
            v.device = renderer.device
        } catch { Task { onError(error) } }
        v.colorPixelFormat = SceneRenderer.pixelFormat
        v.sampleCount = MediaRenderer.sampleCount
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        v.isPaused = true
        v.enableSetNeedsDisplay = true
        v.delegate = c
        #if os(macOS)
        v.layer?.isOpaque = false
        #else
        v.isOpaque = false
        v.backgroundColor = .clear
        #endif
        return v
    }

    private func isSame(as o: DrawingView?) -> Bool {
        o.map { $0.layers == layers && $0.medium == medium && $0.aspect == aspect && $0.showsPaper == showsPaper && $0.window == window } ?? false
    }
}

#if os(macOS)
extension DrawingView: NSViewRepresentable {
    public func makeNSView(context: Context) -> MTKView { make(context.coordinator) }
    public func updateNSView(_ view: MTKView, context: Context) {
        guard !isSame(as: context.coordinator.shown) else { return }
        context.coordinator.shown = self
        view.needsDisplay = true
        // AppKit can drop a display request made while it lays out, so draw at once as well.
        view.draw()
    }
}
#else
extension DrawingView: UIViewRepresentable {
    public func makeUIView(context: Context) -> MTKView { make(context.coordinator) }
    public func updateUIView(_ view: MTKView, context: Context) {
        guard !isSame(as: context.coordinator.shown) else { return }
        context.coordinator.shown = self
        view.setNeedsDisplay()
    }
}
#endif
