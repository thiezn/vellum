import CoreGraphics
import Foundation
import ImageIO
import Renderer
import SceneCore
import StageEngine
import Exercises
import UniformTypeIdentifiers
import simd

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
case "pack-props":
    // vellum-render pack-props <output folder> <folder with USDZ files>: turns the props into compact meshes for the app.
    let source = URL(filePath: arguments[3])
    for kind in PropKind.allCases {
        guard let name = kind.assetName else { continue }
        let mesh = try loadUSD(source.appending(path: name + ".usdz")).centred
        try mesh.packed.write(to: folder.appending(path: name + ".vmesh"))
        print(name, mesh.positions.count, "corners", mesh.triangleCount, "triangles", mesh.bounds.max - mesh.bounds.min)
    }
case "props":
    for (k, kind) in PropKind.allCases.enumerated() {
        var s = SceneSpec(lights: SceneSpec.basicForms.lights)
        var f = FormSpec(id: 1, name: kind.title, shape: .prop(kind), transform: Transform(rotation: Transform.yaw(k == 3 ? -30 : 25)))
        f.restOnGround()
        let size = f.shape.size, reach = size.max()
        s.forms = [f]
        s.camera = CameraSpec(position: V3(0, size.y / 2 + reach * 1.3, reach * 3.2), target: V3(0, size.y / 2, 0), focalLength: 60)
        s.camera.frame.aspect = 1
        if case .lamp(_, let r, let l) = s.lights[0].kind { s.lights[0].kind = .lamp(position: V3(-2.6, 3.4, 2.4) * reach, radius: r * reach, lumens: l * reach * reach) }
        var inside = s
        inside.forms = kind.primitives.map { p in
            var q = p
            q.transform.position = f.transform.point(p.transform.position)
            q.transform.quaternion = f.transform.quaternion * p.transform.quaternion
            return q
        }
        let d = time(kind.title) { LineDrawing(ResolvedScene(s)) }, lines = d.extractor.outlines()
        let under = LineDrawing(ResolvedScene(inside)), basic = under.extractor.outlines()
        let green = under.hidden(basic) + under.visible(basic).map { var t = $0; t.strength = 0.5; t.weight = 0.6; return t }
        save(PlateRenderer.image(d.visible(lines), aspect: 1, height: 600), "prop-\(kind.rawValue)")
        save(PlateRenderer.image(green + d.visible(lines).map { var t = $0; t.strength = 0.35; return t }, aspect: 1, height: 600), "prop-\(kind.rawValue)-forms")
    }
case "stages":
    var still = SceneSpec.basicForms
    let table: [(PropKind, V3, Double)] = [(.jug, V3(-0.12, 0, -0.05), 20), (.mug, V3(0.13, 0, 0.1), -40), (.books, V3(0.28, 0, -0.22), 65)]
    still.forms = table.enumerated().map { i, t in
        var f = FormSpec(id: i + 1, name: t.0.title, shape: .prop(t.0), transform: Transform(position: t.1, rotation: Transform.yaw(t.2)))
        f.restOnGround()
        return f
    }
    still.lights[0].kind = .lamp(position: V3(-0.9, 1.1, 0.7), radius: 0.05, lumens: 700)
    still.camera = CameraSpec(position: V3(0.1, 0.55, 1.35), target: V3(0.06, 0.1, 0), focalLength: 60)
    for (name, spec) in [("basic", SceneSpec.basicForms), ("still", still)] {
        let b = time("prepare \(name)") { StageBuilder(spec) }
        for (i, kind) in StageKind.allCases.enumerated() {
            let s = time(kind.rawValue) { b.stage(kind) }
            save(PlateRenderer.image(s.strokes, aspect: spec.camera.frame.aspect, height: 600), "stage-\(name)-\(i)")
        }
    }
case "drill":
    // drill <folder> <seed> <id>...: every stage over a ghost of the ones before, and the shaded scene.
    let seed = UInt64(CommandLine.arguments[3]) ?? 1
    for id in CommandLine.arguments.dropFirst(4) {
        guard let d = Course.drill(id) else { print("no drill \(id)"); continue }
        let s = Generator.scene(d, seed: seed), check = Check(s, d), b = StageBuilder(s)
        if check.cost > 0 { print("\(id): \(check.problems)") }
        var ghost: [Stroke] = []
        for (i, stage) in b.stages(d.stages).enumerated() {
            save(PlateRenderer.image(ghost.map { var g = $0; g.strength *= 0.35; return g } + stage.strokes, aspect: s.camera.frame.aspect, height: 600, callouts: stage.callouts), "drill-\(id)-\(i)")
            if d.stages[i].staysOnSheet { ghost += stage.strokes }
        }
    }
default:
    print("usage: vellum-render lines|shade|tone <folder>")
}
