import Exercises
import Figure
import Geometry
import SceneCore

private extension SceneSpec {
    static func study(cloth forms: [FormSpec]) -> SceneSpec {
        var s = SceneSpec(camera: CameraSpec(position: V3(0.9, 0.95, 3), target: V3(0, 0.6, 0), focalLength: 60), lights: SceneSpec.basicForms.lights)
        // The cloth first, so that it is what is selected.
        s.forms = forms.reversed()
        for i in s.forms.indices { s.forms[i].id = i + 1 }
        return s
    }
}

/// Scenes to begin from in the perspective lab.
struct LabStarter: Identifiable, Hashable {
    let id: String
    let title: String
    let idea: String
    let scene: SceneSpec
    var overlays: [Overlay] = [.horizon, .convergence]
    /// The drill this scene comes from, if any. Its steps go with it when the scene is saved as an own drill.
    var drillID: String?

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    private static func box(_ id: Int, _ size: V3, _ x: Double, _ z: Double, yaw: Double = 0) -> FormSpec {
        FormSpec(id: id, name: "Box", shape: .box(size: size), transform: Transform(position: V3(x, size.y / 2, z), rotation: Transform.yaw(yaw)))
    }
    private static func make(_ camera: CameraSpec, _ forms: [FormSpec]) -> SceneSpec {
        var s = SceneSpec.basicForms
        s.forms = forms
        s.camera = camera
        return s
    }

    private static func body(_ id: String) -> BodyShape { BodyPreset.all.first { $0.id == id }?.shape ?? BodyShape() }
    private static func figure(_ who: String, _ pose: String) -> SceneSpec {
        let shape = body(who), preset = PosePreset.bodies.first { $0.id == pose } ?? PosePreset.bodies[0], s = preset.stance(shape)
        return .study(FigureSpec(shape: shape, pose: s.pose), pelvis: s.pelvis, yaw: 25, seat: preset.seat)
    }

    static let all: [LabStarter] = [
        LabStarter(id: "one", title: "Square on", idea: "A box with one vanishing point. Only depth converges.", scene: make(
            CameraSpec(position: V3(0.9, 1.35, 3.6), target: V3(0, 0.35, 0), focalLength: 45, picturePlane: .frontal), [box(1, V3(0.9, 0.7, 0.8), 0, 0)])),
        LabStarter(id: "two", title: "On its corner", idea: "A box with two vanishing points on the horizon. Uprights stay upright.", scene: make(
            CameraSpec(position: V3(0, 1.3, 3.2), target: V3(0, 0.4, 0), focalLength: 40, picturePlane: .vertical), [box(1, V3(0.9, 0.8, 0.7), 0, 0, yaw: 38)])),
        LabStarter(id: "three", title: "Looking down", idea: "Tilt your gaze and the uprights converge too.", scene: make(
            CameraSpec(position: V3(1.4, 3.4, 2.4), target: V3(0, 0.7, 0), focalLength: 30), [box(1, V3(0.7, 1.7, 0.6), 0, 0, yaw: 20)])),
        LabStarter(id: "row", title: "Turned boxes", idea: "Each box has its own pair of points, all on one horizon.", scene: make(
            CameraSpec(position: V3(0, 1.5, 4.4), target: V3(0, 0.25, 0), focalLength: 40, picturePlane: .vertical),
            [box(1, V3(0.55, 0.5, 0.55), -1.15, 0.1, yaw: 12), box(2, V3(0.55, 0.5, 0.55), 0, -0.2, yaw: 40), box(3, V3(0.55, 0.5, 0.55), 1.15, 0.1, yaw: 66)])),
        LabStarter(id: "solids", title: "Four solids", idea: "Box, sphere, cylinder and cone share one eye level.", scene: .basicForms),
        LabStarter(id: "figure", title: "Pose a figure", idea: "Pull on hands, feet, hips and head. The joints only go as far as real ones.", scene: figure("woman", "contrapposto"), overlays: []),
        LabStarter(id: "cloth", title: "Hanging cloth", idea: "Hang a cloth from one hook or two, thin or heavy, and see where the folds begin.", scene: .study(cloth: Drapes.forms("two.linen")), overlays: []),
        LabStarter(id: "hand", title: "Hand", idea: "Bend every finger and turn the hand to any side.", scene: .study(FigureSpec(shape: body("man"), pose: PosePreset.hands[0].pose, part: .hand(.right)), name: "Hand", yaw: 110), overlays: []),
        LabStarter(id: "head", title: "Head", idea: "Tilt and turn a head and see the planes change.", scene: .study(FigureSpec(shape: body("man"), pose: PosePreset.heads[0].pose, part: .bust), name: "Head", yaw: 32), overlays: []),
    ]
}
