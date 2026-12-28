import Foundation
import Observation
import SceneCore
import StageEngine
import simd

/// State of the perspective lab: the scene, what is selected and which guides are shown.
@Observable public final class LabModel {
    public enum Look: String, CaseIterable, Identifiable {
        case shaded, both, lines
        public var id: Self { self }
        public var title: String { switch self { case .shaded: "Shaded"; case .both: "Both"; case .lines: "Lines" } }
    }
    public enum Tool: String, CaseIterable, Identifiable {
        case move, turn, size
        public var id: Self { self }
        public var title: String { rawValue.capitalized }
        public var symbol: String { switch self { case .move: "arrow.up.and.down.and.arrow.left.and.right"; case .turn: "rotate.3d"; case .size: "arrow.up.left.and.arrow.down.right" } }
    }

    public private(set) var spec: SceneSpec
    public var selection: Int?
    public var tool = Tool.move
    public var look = Look.shaded { didSet { refreshLines() } }
    public var showsHorizon = true
    public var showsConvergence = true
    public var showsHiddenEdges = false { didSet { refreshLines() } }
    /// Shrinks the picture so that far vanishing points come into view.
    public var stepsBack = false
    /// Change the lens and walk at the same time, so that the subject keeps its size.
    public var keepsSubjectSize = false
    /// Line drawing of the current view, one step behind while things move.
    public private(set) var lines: [Stroke] = []

    private var undoStack: [SceneSpec] = []
    private var redoStack: [SceneSpec] = []
    private var gestureStart: SceneSpec?
    private var lineTask: Task<Void, Never>?

    public init(_ spec: SceneSpec, selection: Int? = nil) {
        self.spec = spec
        self.selection = selection ?? spec.forms.first?.id
    }

    public var selectedForm: FormSpec? { selection.flatMap { spec[form: $0] } }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    // MARK: Editing

    /// Changes made between `beginEditing` and `endEditing` undo as one step.
    public func beginEditing() { if gestureStart == nil { gestureStart = spec } }
    public func endEditing() {
        if let start = gestureStart, start != spec { undoStack.append(start); redoStack = [] }
        gestureStart = nil
        if undoStack.count > 100 { undoStack.removeFirst() }
    }

    public func edit(_ change: (inout SceneSpec) -> Void) {
        let isSingle = gestureStart == nil
        if isSingle { beginEditing() }
        change(&spec)
        if isSingle { endEditing() }
        refreshLines()
    }

    /// The picture's shape follows the window. Not an edit, so it cannot be undone.
    public func setAspect(_ aspect: Double) {
        guard aspect.isFinite, aspect > 0.1, abs(aspect - spec.camera.frame.aspect) > 1e-4 else { return }
        spec.camera.frame.aspect = aspect
        refreshLines()
    }

    private func restore(_ s: SceneSpec) {
        let aspect = spec.camera.frame.aspect
        spec = s
        spec.camera.frame.aspect = aspect
        if let id = selection, spec[form: id] == nil { selection = nil }
        refreshLines()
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
        let p = Projector(spec.camera)
        let isCropped = spec.forms.contains { f in
            Self.corners(f).contains { c in p.project(c).map { $0.x < 0.03 || $0.x > p.aspect - 0.03 || $0.y < 0.03 || $0.y > 0.97 } ?? true }
        }
        if isCropped { frameAll(); undoStack = [] }
    }

    private static func corners(_ f: FormSpec) -> [V3] {
        [-0.5, 0.5].flatMap { x in [-0.5, 0.5].flatMap { y in [-0.5, 0.5].map { z in f.transform.point(V3(x, y, z) * f.shape.size) } } }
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
                let p = Projector(s.camera)
                let reach = corners.compactMap { p.project($0) }.map { max(abs($0.x / p.aspect - 0.5), abs($0.y - 0.5)) * 2 }.max() ?? 2
                if abs(reach - 0.72) < 0.01 { break }
                s.camera.dolly((reach / 0.72).clamped(0.7, 1.5))
            }
        }
    }

    // MARK: Line drawing

    private func refreshLines() {
        guard look != .shaded || showsHiddenEdges else { lineTask?.cancel(); lines = []; return }
        let spec = spec, wantsVisible = look != .shaded, wantsHidden = showsHiddenEdges
        let previous = lineTask
        lineTask = Task {
            // One extraction at a time; only the latest request runs.
            await previous?.value
            guard !Task.isCancelled, spec == self.spec else { return }
            lines = await Self.draw(spec, visible: wantsVisible, hidden: wantsHidden)
        }
    }

    @concurrent private static func draw(_ spec: SceneSpec, visible: Bool, hidden: Bool) async -> [Stroke] {
        let drawing = LineDrawing(ResolvedScene(spec, detail: 64))
        let found = drawing.extractor.outlines() + drawing.extractor.intersections()
        return (hidden ? drawing.hidden(found) : []) + (visible ? drawing.visible(found) : [])
    }
}
