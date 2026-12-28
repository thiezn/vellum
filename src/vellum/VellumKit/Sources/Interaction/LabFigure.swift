import Figure
import Foundation
import Geometry
import SceneCore
import simd
import StageEngine

/// Posing and shaping the selected figure.
///
/// A figure's form stands with its pelvis joint at the form's position, turned about the vertical. The pose solver works
/// in the figure's own upright space, with the ground at zero.
extension LabModel {
    public var selectedFigure: FigureSpec? { if case .figure(let f) = selectedForm?.shape { f } else { nil } }

    /// Lets the hands and feet be dragged. Only for whole bodies that stand upright in the scene.
    public var isPosing: Bool { tool == .pose && selectedFigure?.part == .body }

    private nonisolated static func ground(_ f: FormSpec) -> Transform { var t = f.transform; t.position.y = 0; t.scale = V3(repeating: 1); return t }

    /// The box under the pelvis, if the figure sits on one.
    private func seat(under f: FormSpec) -> Double? {
        spec.forms.filter { o in
            guard o.id != f.id, case .box(let size) = o.shape else { return false }
            let p = o.transform.inversePoint(V3(f.transform.position.x, o.transform.position.y, f.transform.position.z))
            return abs(p.x) < size.x / 2 + 0.1 && abs(p.z) < size.z / 2 + 0.2
        }.map { $0.transform.position.y + $0.shape.size.y * $0.transform.scale.y / 2 }.max()
    }

    /// The selected figure's pose on the ground, in its own upright space.
    public var stance: Stance? {
        guard let f = selectedForm, let s = selectedFigure else { return nil }
        return Stance(pose: s.pose, pelvis: Self.ground(f).inversePoint(f.transform.position))
    }

    public var contacts: [Contact] {
        guard let f = selectedForm, let s = selectedFigure, let stance, s.part == .body else { return [] }
        return Poser(s.shape).contacts(in: stance, seat: seat(under: f))
    }

    public var balance: Poser.Balance? {
        guard let s = selectedFigure, s.part == .body, let stance else { return nil }
        return Poser(s.shape).balance(stance, contacts: contacts)
    }

    /// Where the handles are, in world space.
    public var poseHandles: [(handle: PoseHandle, place: V3)] {
        guard isPosing, let f = selectedForm, let s = selectedFigure, let stance else { return [] }
        let poser = Poser(s.shape), t = Self.ground(f)
        return PoseHandle.allCases.map { ($0, t.point(poser.place($0, in: stance))) }
    }

    func put(_ stance: Stance, in f: inout FormSpec, _ s: FigureSpec) {
        let t = Self.ground(f)
        var s = s
        s.pose = stance.pose
        f.shape = .figure(s)
        f.transform.position = t.point(stance.pelvis)
    }

    /// Where the locked handles are now, all but the one that is being pulled.
    func holds(but handle: PoseHandle) -> Poser.Locks {
        guard let s = selectedFigure, let stance else { return Poser.Locks() }
        return Poser(s.shape).locks(locked.subtracting([handle]), in: stance)
    }

    /// One step of dragging a handle towards a place in the scene.
    func pull(_ handle: PoseHandle, to world: V3, contacts: [Contact], locks: Poser.Locks) {
        guard var f = selectedForm, let s = selectedFigure, let stance else { return }
        let next = Poser(s.shape).dragged(handle, to: Self.ground(f).inversePoint(world), from: stance, contacts: contacts, locks: locks, steps: 3)
        put(next, in: &f, s)
        edit { $0[form: f.id] = f }
    }

    /// A ready pose. Body poses bring their own seat, or take away the one that was there.
    public func setPose(_ preset: PosePreset) {
        guard var f = selectedForm, var s = selectedFigure else { return }
        guard s.part == .body else {
            s.pose = preset.pose
            f.shape = .figure(s)
            edit { $0[form: f.id] = f }
            return
        }
        let id = f.id
        put(preset.stance(s.shape), in: &f, s)
        edit { scene in
            scene.forms.removeAll { $0.name == Self.seatName }
            scene[form: id] = f
            if let seat = preset.seat {
                let t = Self.ground(f), size = V3(0.46, seat, 0.42)
                var box = FormSpec(id: scene.nextFormID, name: Self.seatName, shape: .box(size: size), transform: t)
                box.transform.position = t.point(t.inversePoint(f.transform.position) * V3(1, 0, 1) + V3(0, seat / 2, -0.1))
                scene.forms.append(box)
            }
        }
    }
    private static let seatName = "Seat"

    /// Another body in the same pose, standing on the same ground.
    public func setShape(_ shape: BodyShape) {
        guard var f = selectedForm, let s = selectedFigure, shape != s.shape else { return }
        var next = s
        next.shape = shape
        if s.part == .body, let stance {
            let held = contacts
            var settled = held.isEmpty ? stance : Poser(shape).settled(s.pose, on: held)
            if !held.isEmpty { settled.pelvis += stance.pelvis * V3(1, 0, 1) }
            put(settled, in: &f, next)
        } else {
            f.shape = .figure(next)
        }
        edit { $0[form: f.id] = f }
    }

    /// Turns single joints, for hands and heads. The limits hold.
    public func setPose(_ change: (inout Pose) -> Void) {
        guard var f = selectedForm, var s = selectedFigure else { return }
        change(&s.pose)
        f.shape = .figure(s)
        edit { $0[form: f.id] = f }
    }

    public func mirrorPose() {
        guard var f = selectedForm, let s = selectedFigure else { return }
        if s.part == .body, let stance { put(Stance(pose: s.pose.mirrored, pelvis: stance.pelvis), in: &f, s) } else {
            var m = s
            m.pose = s.pose.mirrored
            if case .hand(let side) = s.part { m.part = .hand(side == .left ? .right : .left) }
            f.shape = .figure(m)
        }
        edit { $0[form: f.id] = f }
    }

    /// Height and head units of the figure, standing upright.
    public var measures: BodyMeasures? { selectedFigure.map { BodyMeasures.of($0.shape) } }

    /// A point of a figure's own upright space, in the scene.
    public nonisolated static func floor(_ f: FormSpec, _ p: V3) -> V3 { Self.ground(f).point(p) }
}
