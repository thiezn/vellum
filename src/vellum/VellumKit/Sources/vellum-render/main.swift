import CoreGraphics
import Foundation
import ImageIO
import Renderer
import SceneCore
import StageEngine
import UniformTypeIdentifiers

// Headless rendering for looking at results: vellum-render <what> <output folder>
let arguments = CommandLine.arguments
let folder = URL(filePath: arguments.count > 2 ? arguments[2] : ".")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func save(_ image: CGImage?, _ name: String) {
    guard let image, let d = CGImageDestinationCreateWithURL(folder.appending(path: name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil) else { return print("cannot write", name) }
    CGImageDestinationAddImage(d, image, nil)
    CGImageDestinationFinalize(d)
}

func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
    let start = ContinuousClock.now
    let r = try work()
    print(name, ContinuousClock.now - start)
    return r
}

switch arguments.count > 1 ? arguments[1] : "" {
case "lines":
    var scenes = [("basic", SceneSpec.basicForms)]
    var mixed = SceneSpec(camera: CameraSpec(position: V3(1.5, 1.6, 3), target: V3(0, 0.35, 0)), lights: SceneSpec.basicForms.lights)
    mixed.forms = [
        FormSpec(id: 1, name: "Bevel", shape: .bevelledBox(size: V3(0.5, 0.5, 0.5), bevel: 0.07), transform: Transform(position: V3(-0.9, 0, 0.3), rotation: Transform.yaw(20))),
        FormSpec(id: 2, name: "Bent", shape: .bentCylinder(radius: 0.13, height: 1, degrees: 80), transform: Transform(position: V3(-0.3, 0, -0.4))),
        FormSpec(id: 3, name: "Cut", shape: .sphere(radius: 0.3), transform: Transform(position: V3(0.05, 0, 0.6)), cuts: [CutPlane(normal: V3(0.5, 1, 0.4), offset: 0.12)]),
        FormSpec(id: 4, name: "Post", shape: .cylinder(radius: 0.16, height: 0.9), transform: Transform(position: V3(0.75, 0, 0))),
        FormSpec(id: 5, name: "Block", shape: .box(size: V3(0.8, 0.3, 0.3)), transform: Transform(position: V3(0.75, 0, 0.05), rotation: Transform.yaw(-15))),
        FormSpec(id: 6, name: "Ring", shape: .torus(radius: 0.22, tube: 0.07, degrees: 360), transform: Transform(position: V3(0.75, 0, 0.75))),
    ]
    for i in mixed.forms.indices { mixed.forms[i].restOnGround() }
    scenes.append(("mixed", mixed))
    for (name, spec) in scenes {
        let drawing = time("resolve \(name)") { LineDrawing(ResolvedScene(spec)) }
        let lines = time("extract \(name)") { drawing.extractor.outlines() + drawing.extractor.intersections() }
        let slices = spec.forms.flatMap { f in [-0.25, 0, 0.25].flatMap { drawing.extractor.slice(formID: f.id, normal: f.transform.axes[1], through: f.transform.point(V3(0, $0 * f.shape.size.y, 0))) } }
        let guide = PerspectiveGuide(spec, forms: [1]).strokes(aspect: spec.camera.frame.aspect)
        save(PlateRenderer.image(guide + drawing.hidden(lines) + drawing.visible(slices) + drawing.visible(lines), aspect: spec.camera.frame.aspect, height: 900), "lines-\(name)")
    }
case "shade":
    let renderer = try SceneRenderer(), software = try SceneRenderer(forceSoftware: true)
    let sun = { () -> SceneSpec in
        var s = SceneSpec.basicForms
        s.forms[0].material = .terracotta
        s.forms[1].material = .glazed
        s.forms[2].material = .cobalt
        s.lights = [LightSpec(id: 1, name: "Sun", kind: .sun(time: SunTime(hour: 15.5), angularDiameter: 0.53, lux: 70_000), kelvin: 5200)]
        s.environment.ambientLux = 12_000
        s.environment.ambientKelvin = 10_000
        return s
    }()
    for (name, spec) in [("lamp", SceneSpec.basicForms), ("sun", sun)] {
        for (kind, r) in [("rt", renderer), ("bvh", software)] {
            for n in [1, 4, 256] where kind == "rt" || n == 4 {
                let start = ContinuousClock.now
                save(try await r.image(of: spec, width: 1200, height: 900, samples: n), "shade-\(name)-\(kind)-\(n)")
                print(name, kind, n, ContinuousClock.now - start)
            }
        }
    }
case "tone":
    var coloured = SceneSpec.basicForms
    coloured.forms[0].material = .terracotta
    coloured.forms[2].material = .cobalt
    coloured.lights = [LightSpec(id: 1, name: "Sun", kind: .sun(time: SunTime(hour: 16), angularDiameter: 0.53, lux: 1), kelvin: 5000)]
    coloured.setSun(SunTime(hour: 16), id: 1)
    for (name, spec) in [("lamp", SceneSpec.basicForms), ("sun", coloured)] {
        let scene = ResolvedScene(spec), aspect = spec.camera.frame.aspect
        let field = time("field") { LightField(scene) }
        let hatcher = Hatcher(scene, field)
        let hatch = time("hatch") { hatcher.strokes() }
        let drawing = LineDrawing(scene)
        let shadows = time("shadow edges") { drawing.shadowEdges() }
        let lines = drawing.extractor.outlines()
        save(PlateRenderer.image(hatcher.flatShadow() + shadows + drawing.visible(lines), aspect: aspect, height: 900), "tone-\(name)-shapes")
        save(PlateRenderer.image(hatch + drawing.visible(lines), aspect: aspect, height: 900), "tone-\(name)-full")
        for f in spec.forms { print(f.name, LightAnalysis(scene, field, formID: f.id).marks.map { "\($0.zone.rawValue) (\(Int($0.anchor.x * 900)), \(Int($0.anchor.y * 900)))" }) }
        let edges = EdgeAnalysis(field, lines: lines.filter(\.isVisible).map(\.points) + shadows.map { $0.points.map(\.position) })
        print(Dictionary(grouping: edges.runs, by: \.quality).mapValues { $0.reduce(0) { $0 + $1.points.pathLength } })
        print(hatch.count, "hatch lines")
        let media = try MediaRenderer()
        for m in Medium.all {
            save(try await media.image([DrawingLayer(hatch + drawing.visible(lines))], medium: m, aspect: aspect, height: 900), "media-\(name)-\(m.id)")
        }
    }
default:
    print("usage: vellum-render lines|shade|tone <folder>")
}
