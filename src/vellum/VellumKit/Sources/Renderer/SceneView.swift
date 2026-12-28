import MetalKit
import Geometry
import SceneCore
import SwiftUI

/// Decides how much work to do per frame. Moving pictures are coarse and filtered; still ones are refined to full quality.
@MainActor
final class RenderDriver: NSObject, MTKViewDelegate {
    let renderer: SceneRenderer
    weak var view: MTKView?
    var selection: Int? { didSet { if selection != oldValue { wake() } } }
    var accent = SIMD3<Float>(0.9, 0.3, 0.1)
    var values: ValueGroups? { didSet { if values != oldValue { wake() } } }
    var onError: ((any Error) -> Void)?

    private var pending: SceneSpec?
    private var lastChange = ContinuousClock.now
    /// Resolution while moving, as a fraction of the screen's. Follows the measured speed of the GPU.
    private var movingScale: Double
    private var wasMoving = false
    /// Frames that the GPU has not finished. More work behind a slow frame would only make the app wait.
    private var underWay = 0
    /// Leaves the GPU to others once the picture is presentable.
    var isResting = false { didSet { if isResting != oldValue { wake() } } }
    private var stillSamplesPerFrame = 1
    private let targetSeconds = 0.011
    private static let enough = 768
    /// For the App Store preview, which is acted out slowly and played faster: moving pictures get time to be good ones.
    #if DEBUG
    private let isFilmed = UserDefaults.standard.double(forKey: "demoPace") > 1
    #else
    private let isFilmed = false
    #endif

    init(renderer: SceneRenderer) {
        self.renderer = renderer
        movingScale = renderer.hasRayTracingHardware ? 0.7 : renderer.usesAccelerationStructures ? 0.55 : 0.3
    }

    func show(_ spec: SceneSpec) {
        guard spec != pending ?? renderer.spec else { return }
        pending = spec
        lastChange = .now
        wake()
    }

    private func wake() { view?.isPaused = false }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        lastChange = .now
        wake()
    }

    func draw(in view: MTKView) {
        let size = view.drawableSize
        guard size.width >= 8, size.height >= 8 else { return }
        do {
            let isMoving = ContinuousClock.now - lastChange < .milliseconds(140)
            guard underWay < (isMoving ? 2 : 1) else { return }
            // The first picture is a good one at once; later changes are followed coarsely and refined when they stop.
            if let pending { try renderer.update(pending, isDraft: isMoving && !isFilmed && renderer.spec != nil); self.pending = nil }
            else if !isMoving, renderer.isDraft, let spec = renderer.spec { try renderer.update(spec) }
            guard renderer.spec != nil else { return }
            if !isMoving && !wasMoving && renderer.samples >= (isResting ? 24 : Self.enough) {
                // Nothing left to improve. One last frame shows changes of selection.
                try present(view, pass: nil, isMoving: false)
                view.isPaused = true
                return
            }
            let scale = isMoving && !isFilmed ? movingScale : 1
            let pass = SceneRenderer.Pass(width: max(8, Int(size.width * scale)), height: max(8, Int(size.height * scale)), samples: isMoving ? isFilmed ? 2 : 1 : stillSamplesPerFrame, bounces: isMoving ? isFilmed ? 3 : 1 : 4)
            try present(view, pass: pass, isMoving: isMoving)
            wasMoving = isMoving
        } catch {
            view.isPaused = true
            onError?(error)
        }
    }

    private func present(_ view: MTKView, pass: SceneRenderer.Pass?, isMoving: Bool) throws {
        guard let commands = renderer.queue.makeCommandBuffer() else { return }
        if let pass {
            // A slow frame goes to the GPU in pieces, so that the rest of the screen stays smooth.
            let before = isMoving ? [] : (0..<bands).compactMap { _ in renderer.queue.makeCommandBuffer() }
            try renderer.encodeTrace(pass, into: commands, before: before)
            for c in before {
                c.addCompletedHandler { [weak self] c in let s = c.gpuEndTime - c.gpuStartTime; Task { @MainActor in self?.earlier += s } }
                c.commit()
            }
            underWay += 1
            commands.addCompletedHandler { [weak self] c in
                let seconds = c.gpuEndTime - c.gpuStartTime
                Task { @MainActor in self?.finished(seconds, isMoving: isMoving) }
            }
        }
        guard let d = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let e = commands.makeRenderCommandEncoder(descriptor: d) else {
            commands.commit()
            return
        }
        renderer.encodeDisplay(into: e, selection: selection, accent: accent, lineWidth: Double(view.drawableSize.height) / 400, values: values)
        e.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    /// Extra pieces for a still frame, and the time that its earlier pieces took.
    private var bands = 3
    private var earlier = 0.0

    private func finished(_ seconds: Double, isMoving: Bool) {
        underWay -= 1
        if !isMoving {
            // Pieces of about 8 milliseconds.
            bands = Int(((earlier + seconds) / 0.008).rounded()).clamped(0, 11)
        }
        adapt(earlier + seconds, isMoving: isMoving)
        earlier = 0
    }

    private func adapt(_ seconds: Double, isMoving: Bool) {
        guard seconds > 0 else { return }
        if isMoving {
            // Cost follows the number of pixels, so correct by the square root, gently.
            let ratio = (targetSeconds / seconds).squareRoot().clamped(0.8, 1.1)
            movingScale = (movingScale * ratio).clamped(0.2, 1)
        } else {
            stillSamplesPerFrame = seconds < 0.005 ? min(stillSamplesPerFrame + 1, 4) : seconds > 0.014 ? max(stillSamplesPerFrame - 1, 1) : stillSamplesPerFrame
        }
    }
}

/// A live view of a scene. It fills its frame with the whole plate, so give it the plate's aspect ratio.
public struct SceneView {
    let spec: SceneSpec
    var selection: Int?
    var accent: Color
    var values: ValueGroups?
    var isResting: Bool
    var onError: (any Error) -> Void

    public init(_ spec: SceneSpec, selection: Int? = nil, accent: Color = .accentColor, values: ValueGroups? = nil, isResting: Bool = false, onError: @escaping (any Error) -> Void = { _ in }) {
        self.spec = spec
        self.selection = selection
        self.accent = accent
        self.values = values
        self.isResting = isResting
        self.onError = onError
    }

    @MainActor public final class Coordinator {
        var driver: RenderDriver?
    }
    public func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor private func make(_ context: Coordinator) -> MTKView {
        let v = MTKView()
        do {
            let driver = RenderDriver(renderer: try SceneRenderer())
            v.device = driver.renderer.device
            v.colorPixelFormat = SceneRenderer.pixelFormat
            v.preferredFramesPerSecond = 60
            v.framebufferOnly = true
            v.delegate = driver
            driver.view = v
            driver.onError = onError
            context.driver = driver
        } catch {
            v.isPaused = true
            // Report after this update of the view tree has finished.
            Task { onError(error) }
        }
        return v
    }

    @MainActor private func refresh(_ context: Coordinator, _ environment: EnvironmentValues) {
        let c = accent.resolve(in: environment)
        context.driver?.accent = SIMD3(c.linearRed, c.linearGreen, c.linearBlue)
        context.driver?.show(spec)
        context.driver?.selection = selection
        context.driver?.values = values
        context.driver?.isResting = isResting
    }
}

#if os(macOS)
extension SceneView: NSViewRepresentable {
    public func makeNSView(context: Context) -> MTKView { make(context.coordinator) }
    public func updateNSView(_ view: MTKView, context: Context) { refresh(context.coordinator, context.environment) }
}
#else
extension SceneView: UIViewRepresentable {
    public func makeUIView(context: Context) -> MTKView { make(context.coordinator) }
    public func updateUIView(_ view: MTKView, context: Context) { refresh(context.coordinator, context.environment) }
}
#endif
