#if os(iOS)
import ARKit
import Analysis
import Combine
import CoreImage
import Geometry
import Journal
import RealityKit
import SwiftUI
import simd

/// Camera picture, room tracking and the sheet that carries the drawing.
final class OverlayStage: UIView {
    static var isSupported: Bool {
        #if DEBUG
        if photoFeed != nil { return true }
        #endif
        return ARWorldTrackingConfiguration.isSupported
    }

    private let model: OverlayModel
    private let view: ARView
    private let sheet = ModelEntity(mesh: .generatePlane(width: 1, depth: 1))
    private let anchor = AnchorEntity(world: .zero)
    private var updates: (any Cancellable)?
    private var isLooking = false
    private var lastLook = Date.distantPast, lastSeen = Date.distantPast
    private var shown: PagePose?
    private var shownPicture: CGImage?
    private var usesSegmentation = true
    private var texture: Task<Void, Never>?
    /// The corners that the learner sets, in the room and on the screen.
    private(set) var hand: [V3] = []
    var moved: ([CGPoint]) -> Void = { _ in }

    init(_ model: OverlayModel) {
        self.model = model
        #if DEBUG
        view = ARView(frame: .zero, cameraMode: Self.photoFeed == nil ? .ar : .nonAR, automaticallyConfigureSession: false)
        #else
        view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        #endif
        super.init(frame: .zero)
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableGroundingShadows, .disableCameraGrain, .disableHDR]
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #if DEBUG
        if let feed = Self.photoFeed { showPhoto(feed) }
        #endif
        addSubview(view)
        sheet.isEnabled = false
        anchor.addChild(sheet)
        view.scene.addAnchor(anchor)
        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in self?.tick(e.deltaTime) }
        if view.cameraMode == .ar { run() }
    }
    required init?(coder: NSCoder) { nil }

    private func run() {
        guard ARWorldTrackingConfiguration.isSupported else { model.condition = .failed("This device cannot follow the page"); return }
        let c = ARWorldTrackingConfiguration()
        c.planeDetection = [.horizontal]
        c.isAutoFocusEnabled = true
        usesSegmentation = model.hidesUnderHand
        if usesSegmentation, ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) { c.frameSemantics = .personSegmentationWithDepth }
        view.session.run(c)
    }

    func stop() {
        updates?.cancel()
        texture?.cancel()
        if view.cameraMode == .ar { view.session.pause() }
    }

    // MARK: Every frame

    private struct Eye { var fromCamera: simd_double4x4, lens: Lens }

    private func eye() -> Eye? {
        #if DEBUG
        if let f = Self.photoFeed { return Eye(fromCamera: matrix_identity_double4x4, lens: f.lens) }
        #endif
        guard let c = view.session.currentFrame?.camera else { return nil }
        let m = c.transform, k = c.intrinsics
        func d(_ v: SIMD4<Float>) -> SIMD4<Double> { SIMD4(Double(v.x), Double(v.y), Double(v.z), Double(v.w)) }
        return Eye(fromCamera: simd_double4x4(d(m.columns.0), d(m.columns.1), d(m.columns.2), d(m.columns.3)), lens: Lens(focal: V2(Double(k[0][0]), Double(k[1][1])), centre: V2(Double(k[2][0]), Double(k[2][1]))))
    }

    /// Up on the screen, in the room. The camera's own picture lies on its side when the device stands upright.
    private func viewerUp(_ e: Eye) -> V3 {
        let own: V3 = if view.cameraMode == .nonAR { V3(0, 1, 0) } else {
            switch window?.windowScene?.effectiveGeometry.interfaceOrientation { case .landscapeRight: V3(0, 1, 0); case .landscapeLeft: V3(0, -1, 0); case .portraitUpsideDown: V3(1, 0, 0); default: V3(-1, 0, 0) }
        }
        return turned(own, by: e.fromCamera)
    }
    private func turned(_ v: V3, by m: simd_double4x4) -> V3 { let p = m * SIMD4(v, 0); return V3(p.x, p.y, p.z) }
    private func place(_ v: V3, by m: simd_double4x4) -> V3 { let p = m * SIMD4(v, 1); return V3(p.x, p.y, p.z) }

    private func tick(_ seconds: TimeInterval) {
        if usesSegmentation != model.hidesUnderHand, view.cameraMode == .ar { run() }
        judge()
        look()
        if model.finder == .hand { if hand.isEmpty { beginByHand() } } else if !hand.isEmpty { hand = []; moved([]) }
        // The sheet glides to a better place instead of jumping; far away it goes there at once.
        if let goal = model.pose {
            if let s = shown, distance(s.centre, goal.centre) < 0.05, dot(s.down, goal.down) > 0.9 {
                let t = 1 - exp(-seconds * 9)
                shown = PagePose(centre: mix(s.centre, goal.centre, t: t), rotation: simd_slerp(s.rotation, goal.rotation, t), size: mix(s.size, goal.size, t: t))
            } else { shown = goal }
        } else { shown = nil }
        lay()
        if !hand.isEmpty { moved(hand.compactMap { view.project(SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z))) }) }
    }

    /// How well the device knows where it is.
    private func judge() {
        guard view.cameraMode == .ar else { return }
        if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) { model.condition = .denied; return }
        guard let camera = view.session.currentFrame?.camera else { return }
        let old = model.condition
        let new: OverlayModel.Condition = switch camera.trackingState {
        case .notAvailable, .limited(.initializing), .limited(.relocalizing): .starting
        case .limited(.excessiveMotion): .moving
        case .limited: .dark
        case .normal: model.isLocked || model.finder == .hand ? .found : lastSeen.timeIntervalSinceNow > -1.5 ? .found : model.pose == nil ? .searching : .lost
        }
        if old != new { model.condition = new }
    }

    private func lay() {
        sheet.isEnabled = shown != nil && shownPicture != nil && model.stage != nil
        if let p = shown {
            let s = model.size(on: p), c = p.centre + p.right * model.shift.x + p.down * model.shift.y + p.normal * 0.0006
            let q = p.rotation.vector
            sheet.transform = Transform(scale: SIMD3(Float(s.x), 1, Float(s.y)), rotation: simd_quatf(vector: SIMD4(Float(q.x), Float(q.y), Float(q.z), Float(q.w))), translation: SIMD3(Float(c.x), Float(c.y), Float(c.z)))
        }
        if let picture = model.picture, picture !== shownPicture, texture == nil {
            texture = Task { [weak self] in
                let t = try? await TextureResource(image: picture, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll))
                guard let self else { return }
                texture = nil
                shownPicture = picture
                guard let t else { return }
                var m = UnlitMaterial(applyPostProcessToneMap: false)
                m.color = .init(tint: .white, texture: .init(t))
                m.blending = .transparent(opacity: 1.0)
                m.faceCulling = .none
                sheet.model?.materials = [m]
            }
        }
        // A material that is replaced in every frame may never be drawn, so only this part follows the slider.
        let strength = Float(model.opacity)
        if sheet.components[OpacityComponent.self]?.opacity != strength { sheet.components.set(OpacityComponent(opacity: strength)) }
    }

    // MARK: Looking for the page

    private func look() {
        guard !isLooking, !model.isLocked, model.finder != .hand, lastLook.timeIntervalSinceNow < -0.12, let e = eye() else { return }
        let marks = model.finder == .marks
        #if DEBUG
        if let f = Self.photoFeed {
            isLooking = true
            Task { let q = marks ? await Marks.find(in: f.photo.image) : await PageFinder.find(in: f.photo.image); saw(q, V2(Double(f.photo.image.width), Double(f.photo.image.height)), e, marks) }
            return
        }
        #endif
        guard let frame = view.session.currentFrame, case .normal = frame.camera.trackingState else { return }
        isLooking = true
        let size = V2(frame.camera.imageResolution.width, frame.camera.imageResolution.height)
        // The buffer is only read, and the session makes a new one for every frame.
        nonisolated(unsafe) let buffer = frame.capturedImage
        Task { saw(await Self.search(buffer, marks: marks), size, e, marks) }
    }

    @concurrent private static func search(_ buffer: CVPixelBuffer, marks: Bool) async -> Quad? {
        let image = CIImage(cvPixelBuffer: buffer), k = 1100 / max(image.extent.width, image.extent.height), small = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let c = context.createCGImage(small, from: small.extent) else { return nil }
        return marks ? await Marks.find(in: c) : await PageFinder.find(in: c)
    }
    private nonisolated static let context = CIContext(options: [.cacheIntermediates: false])

    private func saw(_ q: Quad?, _ size: V2, _ e: Eye, _ marks: Bool) {
        isLooking = false
        lastLook = .now
        guard let q, marks == (model.finder == .marks), let p = locate(q.scaled(by: size), e) else { return }
        lastSeen = .now
        model.saw(p, viewerUp: viewerUp(e))
    }

    private func locate(_ corners: Quad, _ e: Eye) -> PagePose? {
        let back = e.fromCamera.inverse, origin = V3(e.fromCamera.columns.3.x, e.fromCamera.columns.3.y, e.fromCamera.columns.3.z)
        return model.locate(corners, lens: e.lens, up: turned(.yAxis, by: back)) { d in ground(origin, turned(normalize(d), by: e.fromCamera)) }?.moved(by: e.fromCamera)
    }

    /// Metres to a level surface.
    private func ground(_ origin: V3, _ direction: V3) -> Double? {
        guard view.cameraMode == .ar else { return nil }
        func f(_ v: V3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        let hit = view.session.raycast(ARRaycastQuery(origin: f(origin), direction: f(direction), allowing: .existingPlaneInfinite, alignment: .horizontal)).first ?? view.session.raycast(ARRaycastQuery(origin: f(origin), direction: f(direction), allowing: .estimatedPlane, alignment: .horizontal)).first
        guard let t = hit?.worldTransform.columns.3 else { return nil }
        return distance(V3(Double(t.x), Double(t.y), Double(t.z)), origin)
    }

    // MARK: Corners by hand

    private func beginByHand() {
        if let p = model.tracker.pose { hand = p.corners } else if let e = eye() {
            // A sheet of A4 in the middle of the screen, flat on the table when there is one.
            let origin = place(.zero, by: e.fromCamera), ahead = turned(V3(0, 0, -1), by: e.fromCamera), d = ground(origin, ahead) ?? 0.45
            let normal = view.cameraMode == .ar ? V3.yAxis : normalize(V3(0, 0.5, 1)), up = viewerUp(e), flatUp = normalize(up - normal * dot(up, normal)), right = normalize(cross(flatUp, normal))
            let p = PagePose(centre: origin + ahead * d, rotation: simd_quatd(simd_double3x3(right, normal, -flatUp)), size: (model.paper ?? .a4).size)
            model.put(p)
            hand = p.corners
        }
        model.condition = .found
    }

    /// Corner `i` follows a finger on the screen.
    func drag(corner i: Int, to at: CGPoint) {
        guard hand.indices.contains(i), let p = model.tracker.pose, let e = eye(), let ray = view.ray(through: at) else { return }
        let o = V3(Double(ray.origin.x), Double(ray.origin.y), Double(ray.origin.z)), d = V3(Double(ray.direction.x), Double(ray.direction.y), Double(ray.direction.z))
        guard let q = p.hit(origin: o, direction: d), abs(q.x) < 20, abs(q.y) < 20 else { return }
        hand[i] = p.point(q)
        // The four corners as the camera sees them now say where the sheet really lies.
        let back = e.fromCamera.inverse, seen = hand.compactMap { e.lens.pixel(place($0, by: back)) }
        if let quad = Quad(seen), quad.isConvex, let found = locate(quad, e) { model.put(found.turned(found.turnsToFace(-p.down))) }
    }
    func endDrag() { if let p = model.tracker.pose { hand = p.corners } }

    /// Moves the drawing over the page.
    func slide(from a: CGPoint, to b: CGPoint) {
        guard let p = shown, let r = view.ray(through: a), let s = view.ray(through: b) else { return }
        func at(_ r: (origin: SIMD3<Float>, direction: SIMD3<Float>)) -> V2? { p.hit(origin: V3(Double(r.origin.x), Double(r.origin.y), Double(r.origin.z)), direction: V3(Double(r.direction.x), Double(r.direction.y), Double(r.direction.z))) }
        if let u = at(r), let v = at(s) { model.shift = simd_clamp(model.shift + (v - u) * p.size, -p.size / 2, p.size / 2) }
    }

    #if DEBUG
    /// A photograph instead of the camera, so that the overlay can be seen in the simulator: `-overlayPhoto page` or `marks`.
    struct PhotoFeed { let photo: PagePhoto, lens: Lens }
    static let photoFeed: PhotoFeed? = {
        guard let kind = UserDefaults.standard.string(forKey: "overlayPhoto"), let s = SampleJournal.blank(marks: kind == "marks") else { return nil }
        let w = Double(s.image.width), h = Double(s.image.height), f = 26 / 43.2666 * hypot(w, h)
        return PhotoFeed(photo: s, lens: Lens(focal: V2(f, f), centre: V2(w, h) / 2))
    }()
    private let photoView = UIImageView()

    private func showPhoto(_ f: PhotoFeed) {
        photoView.image = UIImage(cgImage: f.photo.image)
        photoView.contentMode = .scaleAspectFill
        photoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(photoView)
        view.environment.background = .color(.clear)
        view.backgroundColor = .clear
        view.isOpaque = false
        let eye = PerspectiveCamera(), a = AnchorEntity(world: .zero)
        eye.camera.near = 0.01
        a.addChild(eye)
        view.scene.addAnchor(a)
        camera = eye
        model.condition = .searching
    }
    private var camera: PerspectiveCamera?

    override func layoutSubviews() {
        super.layoutSubviews()
        photoView.frame = bounds
        // The photograph fills the view and is cut on two sides, so the angle of view depends on both.
        if let f = Self.photoFeed, bounds.height > 0 {
            let w = Double(f.photo.image.width), h = Double(f.photo.image.height), k = max(bounds.width / w, bounds.height / h)
            camera?.camera.fieldOfViewOrientation = .vertical
            camera?.camera.fieldOfViewInDegrees = Float(2 * atan(bounds.height / k / 2 / f.lens.focal.y) * 180 / .pi)
        }
    }
    #endif
}
#endif
