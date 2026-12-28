import CoreGraphics
import Observation
import Figure
import Foundation
import Geometry
import SceneCore
import StageEngine
import simd

/// Where the plate sits inside the canvas.
public nonisolated struct PlateFrame: Equatable, Sendable {
    public var rect: CGRect
    public init(rect: CGRect) { self.rect = rect }
    public func plate(_ p: CGPoint) -> V2 { V2((p.x - rect.minX) / rect.height, (p.y - rect.minY) / rect.height) }
    public func view(_ p: V2) -> CGPoint { CGPoint(x: rect.minX + p.x * rect.height, y: rect.minY + p.y * rect.height) }

    /// Fills the canvas, or shrinks to make room for vanishing points outside the picture.
    /// `free` is the part of the canvas that no control covers.
    public static func fitting(_ canvas: CGSize, free: CGRect, aspect: Double, including points: [V2]) -> PlateFrame {
        let whole = CGRect(origin: .zero, size: canvas)
        guard !points.isEmpty, free.height > 40, free.width > 40 else { return PlateFrame(rect: whole) }
        var lo = V2(0, 0), hi = V2(aspect, 1)
        for p in points { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        let pad = 0.12 * max(hi.x - lo.x, hi.y - lo.y)
        lo -= V2(pad, pad); hi += V2(pad, pad)
        let height = min(free.width / (hi.x - lo.x), free.height / (hi.y - lo.y))
        let middle = (lo + hi) / 2
        return PlateFrame(rect: CGRect(x: free.midX - middle.x * height, y: free.midY - middle.y * height, width: aspect * height, height: height))
    }
}

/// Input on the canvas, in canvas points.
public enum CanvasEvent: Sendable {
    case tap(CGPoint)
    case dragBegan(CGPoint), dragMoved(CGPoint, CGSize), dragEnded
    case panBegan, panned(CGSize), panEnded
    case pinchBegan, pinched(Double), pinchEnded
}

/// Turns pointer and touch input into changes of the camera or the selected form.
@Observable public final class LabInteraction {
    private enum Drag { case orbit, form(offset: V3, plane: Double), turn, uniformSize, handle(axis: Int, grabbed: Double), lamp(id: Int, depth: Double), finder(offset: V2), finderCorner(opposite: V2), pose(PoseHandle, depth: Double, contacts: [Contact], locks: Poser.Locks) }
    private var drag: Drag?
    private let model: LabModel
    public var frame = PlateFrame(rect: .zero)
    /// Lamps in the picture can be picked up while they are shown.
    public var showsLamps = false
    /// The selected form's handles can be picked up while they are shown.
    public var showsHandles = true

    /// The part of the figure that is being dragged.
    public var pulled: PoseHandle? { if case .pose(let h, _, _, _) = drag { h } else { nil } }

    /// The viewfinder can be moved while it is shown for editing.
    public var showsFinder = false

    public init(_ model: LabModel) { self.model = model }

    /// Handles at the ends of the selected form's axes, in plate coordinates.
    public static func handles(_ spec: SceneSpec, _ id: Int?, tool: LabModel.Tool) -> [(axis: Int, base: V2, tip: V2)] {
        // Heads and hands lie at an angle in their boxes, so arrows on them would point at nothing. They are dragged directly.
        guard tool != .turn, tool != .pose, let f = id.flatMap({ spec[form: $0] }), !f.shape.isFigure else { return [] }
        let p = Projector(spec.camera), (lo, hi) = f.shape.bounds, middle = f.transform.point((lo + hi) / 2)
        let reach = p.worldHeight(atDepth: max(p.depth(f.transform.position), 0.1)) * 0.075
        return (0..<3).compactMap { i in
            let d = direction(f, i, tool), half = f.shape.size[i] * f.transform.scale[i] / 2
            guard let (a, b) = p.project(middle + d * half, middle + d * (half + reach)), distance(a, b) > 0.012 else { return nil }
            return (i, a, b)
        }
    }

    /// Lamps in front of the eye, in plate coordinates.
    public static func lamps(_ spec: SceneSpec) -> [(id: Int, place: V2, foot: V2?, isOn: Bool)] {
        let p = Projector(spec.camera)
        return spec.lights.compactMap { l in
            guard case .lamp(let at, _, _) = l.kind, p.depth(at) > 0.1, let q = p.project(at) else { return nil }
            return (l.id, q, p.project(V3(at.x, 0, at.z)), l.isOn)
        }
    }

    /// Forms move along the room's axes and grow along their own.
    private static func direction(_ f: FormSpec, _ axis: Int, _ tool: LabModel.Tool) -> V3 {
        let own = f.transform.axes[axis]
        guard tool == .move else { return own }
        return [V3.xAxis, .yAxis, .zAxis][axis]
    }

    private func position(alongAxis d: V3, through c: V3, at plate: V2) -> Double? {
        let r = Projector(model.spec.camera).ray(through: plate), w = c - r.origin
        let b = dot(d, r.direction), den = 1 - b * b
        guard den > 1e-4 else { return nil }
        return (b * dot(r.direction, w) - dot(d, w)) / den
    }

    private func ground(_ plate: V2, height: Double) -> V3? {
        let r = Projector(model.spec.camera).ray(through: plate)
        guard abs(r.direction.y) > 0.02 else { return nil }
        let t = (height - r.origin.y) / r.direction.y
        return t > 0 && t < 60 ? r.origin + r.direction * t : nil
    }

    public func handle(_ event: CanvasEvent) {
        switch event {
        case .tap(let p):
            if showsHandles, let h = handle(near: p, within: 16) {
                model.inspect(at: nil)
                if model.locked.contains(h.handle) { model.locked.remove(h.handle) } else { model.locked.insert(h.handle) }
                return
            }
            let id = ResolvedScene(model.spec, detail: 48).form(at: frame.plate(p))
            // A figure answers with the name of the part. Anything else is only selected.
            model.inspect(at: id.flatMap { model.spec[form: $0] }?.shape.isFigure == true ? frame.plate(p) : nil)
            model.selection = id
        case .dragBegan(let p):
            model.inspect(at: nil)
            begin(frame.plate(p), touch: p)
        case .dragMoved(let p, let delta): move(frame.plate(p), delta: V2(delta.width, delta.height) / frame.rect.height)
        case .dragEnded:
            drag = nil
            model.endEditing()
        case .panBegan, .pinchBegan: model.beginEditing()
        case .panned(let d): model.edit { $0.camera.pan(V2(d.width, d.height) / self.frame.rect.height) }
        case .pinched(let factor) where showsFinder && model.viewfinder != nil:
            model.viewfinder?.height *= factor
            model.viewfinder = model.viewfinder?.inside(model.spec.camera.frame.aspect)
        case .pinched(let factor): model.edit { $0.camera.dolly(1 / factor) }
        case .panEnded, .pinchEnded: model.endEditing()
        }
    }

    /// The point of a figure under a finger or pointer. Nothing while the figure is not being posed.
    private func handle(near touch: CGPoint, within reach: Double) -> (handle: PoseHandle, place: V3)? {
        let c = Projector(model.spec.camera)
        let near = model.poseHandles.compactMap { h in c.project(h.place).map { (h, hypot(frame.view($0).x - touch.x, frame.view($0).y - touch.y)) } }.min { $0.1 < $1.1 }
        return near.flatMap { $0.1 < reach ? $0.0 : nil }
    }

    private func begin(_ p: V2, touch: CGPoint) {
        model.beginEditing()
        if showsFinder, let v = model.viewfinder {
            for (x, y) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                let corner = v.centre + v.size / 2 * V2(x, y), at = frame.view(corner)
                if hypot(at.x - touch.x, at.y - touch.y) < 28 { drag = .finderCorner(opposite: v.centre - v.size / 2 * V2(x, y)); return }
            }
            if p.x > v.low.x, p.x < v.high.x, p.y > v.low.y, p.y < v.high.y { drag = .finder(offset: v.centre - p); return }
        }
        if showsLamps, let near = Self.lamps(model.spec).min(by: { distance($0.place, p) < distance($1.place, p) }),
           hypot(frame.view(near.place).x - touch.x, frame.view(near.place).y - touch.y) < 26,
           case .lamp(let at, _, _) = model.spec[light: near.id]?.kind {
            model.selectedLight = near.id
            drag = .lamp(id: near.id, depth: Projector(model.spec.camera).depth(at))
            return
        }
        if showsHandles, model.isPosing {
            if let near = handle(near: touch, within: 30) {
                drag = .pose(near.handle, depth: Projector(model.spec.camera).depth(near.place), contacts: model.contacts, locks: model.holds(but: near.handle))
                return
            }
            // Beside the handles the camera moves, so that a figure can be looked at from all sides while it is posed.
            drag = .orbit
            return
        }
        if showsHandles, let f = model.selectedForm {
            let near = Self.handles(model.spec, f.id, tool: model.tool).min { distance($0.tip, p) < distance($1.tip, p) }
            if let near, hypot(frame.view(near.tip).x - touch.x, frame.view(near.tip).y - touch.y) < 24,
               let t = position(alongAxis: Self.direction(f, near.axis, model.tool), through: f.transform.position, at: p) {
                drag = .handle(axis: near.axis, grabbed: t)
                return
            }
        }
        guard let id = ResolvedScene(model.spec, detail: 48).form(at: p), let f = model.spec[form: id] else { drag = .orbit; return }
        model.selection = id
        switch model.tool {
        case .turn: drag = .turn
        case .size: drag = .uniformSize
        case .pose: drag = .orbit
        case .move:
            // Slide on the level plane through the grabbed point; near eye level, use the form's own height instead.
            let r = Projector(model.spec.camera).ray(through: p)
            let hit = ResolvedScene(model.spec, detail: 48).bvh.closestHit(origin: r.origin.float, direction: r.direction.float)
            let y = hit.map { r.origin.y + r.direction.y * Double($0.distance) } ?? f.transform.position.y
            drag = ground(p, height: y).map { .form(offset: f.transform.position - $0, plane: y) } ?? .orbit
        }
    }

    private func move(_ p: V2, delta: V2) {
        guard let drag else { return }
        let picture = model.spec.camera.frame.aspect
        if case .finder(let offset) = drag {
            model.viewfinder?.centre = p + offset
            model.viewfinder = model.viewfinder?.inside(picture)
            return
        }
        if case .finderCorner(let fixed) = drag, let v = model.viewfinder {
            // Keeps its shape and the opposite corner, and stops at the edge of the picture.
            let d = p - fixed, sign = V2(d.x < 0 ? -1 : 1, d.y < 0 ? -1 : 1)
            let room = min((sign.x < 0 ? fixed.x : picture - fixed.x) / v.aspect, sign.y < 0 ? fixed.y : 1 - fixed.y)
            let h = max(abs(d.x) / v.aspect, abs(d.y)).clamped(0.12, max(room, 0.12))
            model.viewfinder = Viewfinder(centre: fixed + V2(v.aspect, 1) * h / 2 * sign, height: h, aspect: v.aspect)
            return
        }
        if case .orbit = drag {
            model.edit { $0.camera.orbit(yaw: -delta.x * 2.6, pitch: delta.y * 2.6) }
            return
        }
        if case .lamp(let id, let depth) = drag {
            // Across the picture at the same depth, and never below the ground.
            guard var l = model.spec[light: id], case .lamp(_, let radius, let lumens) = l.kind else { return }
            let c = Projector(model.spec.camera), r = c.ray(through: p), k = dot(r.direction, c.forward)
            guard k > 1e-3 else { return }
            var at = r.origin + r.direction * ((depth - c.depth(r.origin)) / k)
            at.y = max(at.y, radius + 0.02)
            l.kind = .lamp(position: at, radius: radius, lumens: lumens)
            model.edit { $0[light: id] = l }
            return
        }
        if case .pose(let handle, let depth, let contacts, let locks) = drag {
            // Across the picture at the depth of the joint.
            let c = Projector(model.spec.camera), r = c.ray(through: p), k = dot(r.direction, c.forward)
            guard k > 1e-3 else { return }
            model.pull(handle, to: r.origin + r.direction * ((depth - c.depth(r.origin)) / k), contacts: contacts, locks: locks)
            return
        }
        guard let id = model.selection, var f = model.selectedForm else { return }
        switch drag {
        case .pose, .orbit, .lamp, .finder, .finderCorner: return
        case .form(let offset, let plane):
            guard let g = ground(p, height: plane) else { return }
            f.transform.position = g + offset
        case .turn:
            let c = Projector(model.spec.camera)
            let about = simd_quatd(angle: delta.x * 4, axis: .yAxis)
            // A standing body turns on the spot; it is tipped over by posing it.
            f.transform.quaternion = (model.selectedFigure?.part == .body ? about : about * simd_quatd(angle: delta.y * 4, axis: c.right)) * f.transform.quaternion
        case .uniformSize:
            let k = exp((delta.x - delta.y) * 1.6)
            f.transform.scale = simd_clamp(f.transform.scale * k, V3(repeating: 0.1), V3(repeating: 8))
        case .handle(let axis, let grabbed):
            let d = Self.direction(f, axis, model.tool)
            guard let t = position(alongAxis: d, through: f.transform.position, at: p) else { return }
            if model.tool == .move {
                f.transform.position += d * (t - grabbed)
            } else {
                guard abs(grabbed) > 1e-3 else { return }
                f.transform.scale[axis] = (f.transform.scale[axis] * t / grabbed).clamped(0.1, 8)
                self.drag = .handle(axis: axis, grabbed: t)
            }
        }
        model.edit { $0[form: id] = f }
    }
}
