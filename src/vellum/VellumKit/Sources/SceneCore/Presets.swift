import Geometry
import Foundation
import simd

extension SceneSpec {
    /// Four basic solids on a table, the opening scene of the perspective lab.
    public static let basicForms: SceneSpec = {
        var forms = [
            FormSpec(id: 1, name: "Box", shape: .box(size: V3(0.7, 0.5, 0.5)), transform: Transform(position: V3(-0.55, 0, 0.1), rotation: Transform.yaw(28))),
            FormSpec(id: 2, name: "Sphere", shape: .sphere(radius: 0.26), transform: Transform(position: V3(0.2, 0, 0.62))),
            FormSpec(id: 3, name: "Cylinder", shape: .cylinder(radius: 0.22, height: 0.75), transform: Transform(position: V3(0.35, 0, -0.35))),
            FormSpec(id: 4, name: "Cone", shape: .cone(radius: 0.28, topRadius: 0, height: 0.7), transform: Transform(position: V3(0.95, 0, 0.25))),
        ]
        for i in forms.indices { forms[i].restOnGround() }
        return SceneSpec(
            seed: 1,
            camera: CameraSpec(position: V3(1.3, 1.5, 3.4), target: V3(0.15, 0.3, 0.1), focalLength: 50),
            forms: forms,
            lights: [LightSpec(id: 1, name: "Lamp", kind: .lamp(position: V3(-2.6, 3.4, 2.4), radius: 0.16, lumens: 5200), kelvin: 3000)]
        )
    }()
}
