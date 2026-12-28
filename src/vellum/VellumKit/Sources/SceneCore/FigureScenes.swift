import Figure
import Foundation
import Geometry
import simd

extension SceneSpec {
    /// A figure on the ground, lit by one lamp from the upper left, seen from `yaw` degrees around it.
    /// The camera steps back until the figure fills the sheet.
    public static func study(_ figure: FigureSpec, name: String = "Figure", pelvis: V3? = nil, yaw: Double = 25, pitch: Double = 4, focalLength: Double = 60, aspect: Double = 0.75, seat: Double? = nil) -> SceneSpec {
        var f = FormSpec(id: 1, name: name, shape: .figure(figure))
        let isWhole = figure.part == .body
        if let pelvis { f.transform.position = pelvis } else { f.restOnGround() }
        var forms = [f]
        if let seat, isWhole {
            forms.append(FormSpec(id: 2, name: "Seat", shape: .box(size: V3(0.46, seat, 0.42)), transform: Transform(position: f.transform.position * V3(1, 0, 1) + V3(0, seat / 2, -0.1), rotation: Transform.yaw(0))))
        }
        let points = f.localMesh(detail: 48).transformed(by: f.transform).positions.map(\.double)
        let lo = points.reduce(points[0]) { simd_min($0, $1) }, hi = points.reduce(points[0]) { simd_max($0, $1) }
        let middle = (lo + hi) / 2, reach = length(hi - lo)
        let a = yaw.radians, b = pitch.radians, towards = V3(sin(a) * cos(b), sin(b), cos(a) * cos(b))
        var camera = CameraSpec(position: middle + towards * reach * 2, target: middle, focalLength: focalLength)
        camera.frame.aspect = aspect
        for _ in 0..<16 {
            let p = Projector(camera), q = points.compactMap { p.project($0) }
            guard let first = q.first else { break }
            let a = q.reduce(first) { simd_min($0, $1) }, b = q.reduce(first) { simd_max($0, $1) }, fill = max((b.x - a.x) / aspect, b.y - a.y)
            camera.pan(V2(aspect, 1) / 2 - (a + b) / 2)
            if abs(fill - 0.86) < 0.004 { break }
            camera.dolly(fill / 0.86)
        }
        // The lamp keeps its place against the camera and its distance against the size of the subject.
        let right = V3(cos(a), 0, -sin(a)), size = isWhole ? 1.7 : reach
        let lamp = middle - right * size * 1.5 + V3(0, 1, 0) * size * 1.5 + V3(sin(a), 0, cos(a)) * size * 1.3
        return SceneSpec(camera: camera, forms: forms, lights: [LightSpec(id: 1, name: "Lamp", kind: .lamp(position: lamp, radius: size * 0.09, lumens: 5200 * size * size / 2.9), kelvin: 3400)])
    }
}
