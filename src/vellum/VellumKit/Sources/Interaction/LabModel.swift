import Figure
import Foundation
import Observation
import Geometry
import SceneCore
import StageEngine
import simd

/// State of a lab: the scene, what is selected, and which guides and studies are shown.
@Observable public final class LabModel {
    public enum Look: String, CaseIterable, Identifiable {
        case shaded, both, lines
        public var id: Self { self }
        public var title: String { switch self { case .shaded: "Rendered"; case .both: "Both"; case .lines: "Drawn" } }
    }
    public enum Tool: String, CaseIterable, Identifiable {
        case move, turn, size, pose
        public var id: Self { self }
        public var title: String { rawValue.capitalized }
        public var symbol: String { switch self { case .move: "arrow.up.and.down.and.arrow.left.and.right"; case .turn: "rotate.3d"; case .size: "arrow.up.left.and.arrow.down.right"; case .pose: "figure.arms.open" } }
        /// What makes sense for a kind of form. A body changes its size with the body controls, not by stretching.
        public static func fitting(_ shape: FormShape?) -> [Tool] {
            guard case .figure(let f) = shape else { return [.move, .turn, .size] }
            return f.part == .body ? [.pose, .move, .turn] : [.turn, .move]
        }
    }

    public private(set) var spec: SceneSpec
    public var selection: Int? { didSet { if selection != oldValue { fitTool(); refreshStudy() } } }
    /// The light that the light panel changes.
    public var selectedLight: Int?
    public var tool = Tool.move
    public var look = Look.shaded { didSet { refreshStudy() } }
    public var medium = Medium.pencil { didSet { refreshStudy() } }
    public var hatch = HatchStyle.form { didSet { refreshStudy() } }
    /// Build values with hatching in the drawing.
    public var drawsTone = true { didSet { refreshStudy() } }
    public var showsHorizon = true
    /// Points of figures that stay where they are while others are pulled, for each figure's form.
    private var locks: [Int: Set<PoseHandle>] = [:]
    public var locked: Set<PoseHandle> {
        get { selection.flatMap { locks[$0] } ?? [] }
        set { if let s = selection { locks[s] = newValue } }
    }
    /// The centre of mass over what carries the figure.
    public var showsBalance = true
    /// The part of a figure that was tapped last, and where.
    public private(set) var inspected: (answer: FigureProbe.Answer, place: V2)?
    public func inspect(at plate: V2?) { inspected = plate.flatMap { p in FigureProbe(spec).answer(at: p).map { ($0, p) } } }
    public var showsConvergence = true
    public var showsHiddenEdges = false { didSet { refreshStudy() } }
    public var showsCrossContours = false { didSet { refreshStudy() } }
    public var showsEdges = false { didSet { refreshStudy() } }
    public var showsLightRays = false { didSet { refreshStudy() } }
    public var showsZones = false { didSet { refreshStudy() } }
    /// Group the picture into this many values, 2 to 5. Zero shows it as it is.
    public var valueSteps = 0 { didSet { refreshStudy() } }
    /// Shrinks the picture so that far vanishing points come into view.
    public var stepsBack = false
    /// Change the lens and walk at the same time, so that the subject keeps its size.
    public var keepsSubjectSize = false
    /// Lines, tone and analysis of the current view, one step behind while things move.
    public private(set) var study = Study()

    /// A movable frame for composing. Nil while the whole canvas is the picture.
    public var viewfinder: Viewfinder?
    /// Guides drawn inside the viewfinder.
    public var showsThirds = false
    public var showsDiagonals = false
    /// Where the picture's crop rests when no panel pushes it aside.
    private let restingOffset: V2
    private let restingScale: Double

    private var undoStack: [SceneSpec] = []
    private var redoStack: [SceneSpec] = []
    private var gestureStart: SceneSpec?
    private var studyTask: Task<Void, Never>?

    public init(_ spec: SceneSpec, selection: Int? = nil) {
        self.spec = spec
        restingOffset = spec.camera.frame.offset
        restingScale = spec.camera.frame.scale
        self.selection = selection ?? spec.forms.first?.id
        selectedLight = (spec.lights.first(where: \.isOn) ?? spec.lights.first)?.id
        fitTool()
    }

    private func fitTool() {
        let fitting = Tool.fitting(selectedForm?.shape)
        if !fitting.contains(tool) || selectedForm?.shape.isFigure == true { tool = fitting[0] }
    }

    public var selectedForm: FormSpec? { selection.flatMap { spec[form: $0] } }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    // MARK: Editing

    /// Changes made between `beginEditing` and `endEditing` undo as one step.
    public func beginEditing() { if gestureStart == nil { gestureStart = spec } }
    public func endEditing() {
        if let start = gestureStart, start.isDifferentEdit(from: spec) { undoStack.append(start); redoStack = [] }
        gestureStart = nil
        // Finish what was only sketched while moving.
        refreshStudy()
        if undoStack.count > 100 { undoStack.removeFirst() }
    }

    public func edit(_ change: (inout SceneSpec) -> Void) {
        let isSingle = gestureStart == nil
        if isSingle { beginEditing() }
        inspected = nil
        change(&spec)
        if isSingle { endEditing() } else { refreshStudy() }
    }

    /// The picture's shape follows the window, and its middle the part of the window that no control covers.
    /// The shift slides the crop and leaves the perspective alone. Not an edit, so it cannot be undone.
    public func setView(aspect: Double, shift: V2 = .zero, zoom: Double = 1) {
        let offset = restingOffset + shift, scale = restingScale * zoom
        guard aspect.isFinite, aspect > 0.1, abs(aspect - spec.camera.frame.aspect) > 1e-4 || distance(offset, spec.camera.frame.offset) > 1e-4 || abs(scale - spec.camera.frame.scale) > 1e-4 else { return }
        // The viewfinder keeps to its subject while the picture slides.
        viewfinder?.centre -= (offset - spec.camera.frame.offset) / spec.camera.frame.scale
        spec.camera.frame.aspect = aspect
        spec.camera.frame.offset = offset
        spec.camera.frame.scale = scale
        viewfinder = viewfinder?.inside(aspect)
        refreshStudy()
    }

    /// How much wider the crop is now than at rest.
    public var zoom: Double { spec.camera.frame.scale / restingScale }

    /// The shift and zoom that bring a whole figure into the part of the canvas that no control covers, given by its
    /// corners on the plate. A figure is posed by its hands and feet, so all of it must be in sight.
    public func fitting(from lo: V2, to hi: V2, shift: V2) -> (shift: V2, zoom: Double) {
        guard spec.forms.contains(where: { $0.shape.isFigure }) else { return (reachable(shift), 1) }
        var camera = spec.camera
        camera.frame.offset = .zero
        camera.frame.scale = 1
        let p = Projector(camera), middle = V2(p.aspect, 1) / 2, box = spec.forms.flatMap(Self.corners).compactMap { p.project($0) }.map { $0 - middle }
        guard let first = box.first, hi.x - lo.x > 0.05, hi.y - lo.y > 0.05 else { return (shift, 1) }
        let a = box.reduce(first) { simd_min($0, $1) }, b = box.reduce(first) { simd_max($0, $1) }
        let scale = max(restingScale, ((b - a) / ((hi - lo) * 0.92)).max()).clamped(restingScale, restingScale * 4)
        func place(_ i: Int) -> Double {
            let most = a[i] - (lo[i] - middle[i]) * scale, least = b[i] - (hi[i] - middle[i]) * scale
            return least > most ? (least + most) / 2 : (restingOffset[i] + shift[i]).clamped(least, most)
        }
        return (V2(place(0), place(1)) - restingOffset, scale / restingScale)
    }

    /// How far the picture is pushed aside now.
    public var shift: V2 { spec.camera.frame.offset - restingOffset }

    /// As much of a shift as leaves the forms in the picture.
    public func reachable(_ shift: V2) -> V2 {
        var camera = spec.camera
        camera.frame.offset = restingOffset
        let p = Projector(camera), places = spec.forms.flatMap(Self.corners).compactMap { p.project($0) }
        guard let first = places.first else { return shift }
        let lo = places.reduce(first) { simd_min($0, $1) }, hi = places.reduce(first) { simd_max($0, $1) }
        // A positive shift moves the picture to the left and up.
        func limit(_ s: Double, _ lo: Double, _ hi: Double, _ size: Double) -> Double {
            s > 0 ? min(s, max(lo - 0.04, 0)) : max(s, min(hi - size + 0.04, 0))
        }
        return V2(limit(shift.x, lo.x, hi.x, p.aspect), limit(shift.y, lo.y, hi.y, 1))
    }

    /// Puts a viewfinder around the forms, as the picture stands now.
    public func placeViewfinder() {
        let p = Projector(spec.camera), places = spec.forms.flatMap(Self.corners).compactMap { p.project($0) }
        let lo = places.reduce(places.first ?? V2(0, 0)) { simd_min($0, $1) }, hi = places.reduce(places.first ?? V2(p.aspect, 1)) { simd_max($0, $1) }
        let shape = p.aspect < 1 ? 1 : 4.0 / 3, height = max((hi - lo).y / 0.7, (hi - lo).x / shape / 0.8).clamped(0.2, 0.8 * min(1, p.aspect / shape))
        viewfinder = Viewfinder(centre: (lo + hi) / 2, height: height, aspect: shape).inside(p.aspect)
    }

    /// The scene as it goes on paper: cut to the viewfinder, or trimmed to a sheet around the forms.
    public var framed: SceneSpec {
        var s = spec
        if let viewfinder {
            s.camera = s.camera.cropped(to: viewfinder)
            return s
        }
        s.camera.frame.offset = restingOffset
        s.camera.frame.scale = restingScale
        let p = Projector(s.camera), places = s.forms.compactMap { p.project($0.transform.position) }
        if !places.isEmpty { s.camera = s.camera.trimmedToPaper(around: places.reduce(.zero, +) / Double(places.count)) }
        return s
    }

    private func restore(_ s: SceneSpec) {
        let frame = spec.camera.frame
        spec = s
        spec.camera.frame = frame
        if let id = selection, spec[form: id] == nil { selection = nil }
        if selectedLight.flatMap({ spec[light: $0] }) == nil { selectedLight = spec.lights.first?.id }
        refreshStudy()
    }
    public func undo() { if let s = undoStack.popLast() { redoStack.append(spec); restore(s) } }
    public func redo() { if let s = redoStack.popLast() { undoStack.append(spec); restore(s) } }

    public func add(_ shape: FormShape) {
        let id = spec.nextFormID
        edit { s in
            var f = FormSpec(id: id, name: shape.displayName, shape: shape, transform: Transform(position: V3(s.camera.target.x, 0, s.camera.target.z)))
            // Look outwards from the middle for a free spot.
            let reach = max(shape.size.x, shape.size.z) / 2
            search: for ring in 0..<12 {
                for k in 0..<max(1, ring * 6) {
                    let a = 2 * .pi * Double(k) / Double(max(1, ring * 6))
                    let p = V3(s.camera.target.x + cos(a) * Double(ring) * 0.2, 0, s.camera.target.z + sin(a) * Double(ring) * 0.2)
                    let isFree = s.forms.allSatisfy { o in
                        let size = o.shape.size * o.transform.scale
                        return distance(V2(o.transform.position.x, o.transform.position.z), V2(p.x, p.z)) > reach + max(size.x, size.z) / 2 + 0.05
                    }
                    if isFree { f.transform.position = p; break search }
                }
            }
            f.restOnGround()
            s.forms.append(f)
        }
        selection = id
    }

    public func duplicateSelection() {
        guard var f = selectedForm else { return }
        f.id = spec.nextFormID
        f.transform.position += V3(max(f.shape.size.x * f.transform.scale.x, 0.2) * 1.15, 0, 0)
        edit { $0.forms.append(f) }
        selection = f.id
    }

    public func deleteSelection() {
        guard let id = selection else { return }
        edit { $0[form: id] = nil }
        selection = nil
    }

    public func setPicturePlane(_ plane: CameraSpec.PicturePlane) { edit { $0.camera.constrain(to: plane) } }
    public func toggleProjection() { edit { $0.camera.projection = $0.camera.projection == .perspective ? .orthographic : .perspective } }
    public func setFocalLength(_ mm: Double) {
        edit { if keepsSubjectSize { $0.camera.dollyZoom(to: mm) } else { $0.camera.focalLength = mm } }
    }
    /// Step back until everything is in the picture. Used once, when a scene opens in a window of a different shape.
    public func frameIfCropped() {
        var camera = spec.camera
        camera.frame.offset = .zero
        let p = Projector(camera)
        let isCropped = spec.forms.contains { f in
            Self.corners(f).contains { c in p.project(c).map { $0.x < 0.03 || $0.x > p.aspect - 0.03 || $0.y < 0.03 || $0.y > 0.97 } ?? true }
        }
        if isCropped { frameAll(); undoStack = [] }
    }

    private static func corners(_ f: FormSpec) -> [V3] {
        let (lo, hi) = f.shape.bounds
        return [0.0, 1].flatMap { x in [0.0, 1].flatMap { y in [0.0, 1].map { z in f.transform.point(lo + (hi - lo) * V3(x, y, z)) } } }
    }

    public func frameAll() {
        edit { s in
            guard !s.forms.isEmpty else { return }
            let corners = s.forms.flatMap(Self.corners)
            let lo = corners.reduce(corners[0]) { simd_min($0, $1) }, hi = corners.reduce(corners[0]) { simd_max($0, $1) }
            let shift = (lo + hi) / 2 - s.camera.target
            s.camera.target += shift
            s.camera.position += shift
            // Walk until everything fits with a margin.
            for _ in 0..<24 {
                var camera = s.camera
                camera.frame.offset = .zero
                let p = Projector(camera)
                let reach = corners.compactMap { p.project($0) }.map { max(abs($0.x / p.aspect - 0.5), abs($0.y - 0.5)) * 2 }.max() ?? 2
                if abs(reach - 0.72) < 0.01 { break }
                s.camera.dolly((reach / 0.72).clamped(0.7, 1.5))
            }
        }
    }

    // MARK: Lights and materials

    public var light: LightSpec? { selectedLight.flatMap { spec[light: $0] } }

    public func addLamp() {
        let id = spec.nextLightID, n = spec.lights.count { if case .lamp = $0.kind { true } else { false } } + 1
        edit { s in
            // Opposite the first lamp, weaker and cooler, as a second light in a studio would be.
            var place = LightDome.direction(V2(0.55, 0.2), s.camera) * 3
            if case .lamp(let p, _, _) = s.lights.first?.kind { place = V3(2 * s.camera.target.x - p.x, p.y * 0.7, p.z) - s.camera.target }
            place.y = max(place.y, 0.4)
            s.lights.append(LightSpec(id: id, name: "Lamp \(n)", kind: .lamp(position: s.camera.target + place, radius: 0.12, lumens: 1500), kelvin: 6000))
        }
        selectedLight = id
    }

    public func deleteLight() {
        guard let id = selectedLight else { return }
        edit { $0[light: id] = nil }
        selectedLight = spec.lights.first?.id
    }

    public func setDaylight(_ isDay: Bool) {
        edit { $0.setDaylight(isDay) }
        selectedLight = (spec.lights.first(where: \.isOn) ?? spec.lights.first)?.id
    }

    /// Moves the selected light to a place on the pad of `LightDome`. A lamp keeps its distance; the sun keeps to its path.
    public func moveLight(to pad: V2) {
        guard let id = selectedLight else { return }
        edit { s in
            guard var l = s[light: id] else { return }
            switch l.kind {
            case .lamp(let p, let r, let lumens):
                // Stay a little above the horizon, so that shadows end somewhere.
                let limited = pad * min(1, 0.97 / max(length(pad), 1e-9))
                l.kind = .lamp(position: s.camera.target + LightDome.direction(limited, s.camera) * distance(p, s.camera.target), radius: r, lumens: lumens)
                s[light: id] = l
            case .sun(var time, _, _):
                time.hour = LightDome.hour(nearest: pad, time, s.camera)
                s.setSun(time, id: id)
            }
        }
    }

    /// Paints the selected form, or the ground when nothing is selected.
    public func setMaterial(_ m: MaterialSpec) {
        edit { s in if let id = selection { s[form: id]?.material = m } else { s.environment.ground = m } }
    }

    // MARK: Study

    private var options: StudyOptions {
        var l: Set<StudyOptions.Layer> = []
        if look != .shaded { l.formUnion([.lines, .shadowEdges]); if drawsTone && look == .lines { l.insert(.tone) }; if drawsTone, medium.lights != nil { l.insert(.lights) } }
        if showsHiddenEdges { l.insert(.hidden) }
        if showsCrossContours { l.insert(.crossContours) }
        if showsEdges { l.insert(.edges) }
        if showsLightRays { l.insert(.light) }
        if showsZones { l.insert(.zones) }
        var o = StudyOptions(l, formID: selection, isQuick: gestureStart != nil, valueSteps: look == .lines ? 0 : valueSteps)
        o.hatch = hatch
        return o
    }

    private func refreshStudy() {
        let options = options
        guard !options.layers.isEmpty || options.valueSteps > 1 else { studyTask?.cancel(); study = Study(); return }
        let spec = spec, previous = studyTask
        studyTask = Task {
            // One study at a time; only the latest request runs.
            await previous?.value
            guard !Task.isCancelled, spec == self.spec, options == self.options else { return }
            let new = await Self.make(spec, options)
            if !Task.isCancelled { study = new }
        }
    }

    /// Waits until the study matches the scene.
    public func settle() async { await studyTask?.value }

    @concurrent private static func make(_ spec: SceneSpec, _ options: StudyOptions) async -> Study { Study(spec, options) }
}

extension SceneSpec {
    /// Ignores the window, which is not part of what a person edits.
    fileprivate func isDifferentEdit(from other: SceneSpec) -> Bool {
        var a = self
        a.camera.frame = other.camera.frame
        return a != other
    }
}
