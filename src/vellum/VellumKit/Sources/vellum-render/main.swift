import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Renderer
import Geometry
import SceneCore
import StageEngine
import Exercises
import Export
import Figure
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
        for style in HatchStyle.allCases {
            let tone = time(style.rawValue) { hatcher.strokes(style) }
            save(try await media.image([DrawingLayer(tone + drawing.visible(lines))], medium: .pencil, aspect: aspect, height: 1100), "hatch-\(name)-\(style.rawValue)")
        }
        for m in Medium.all {
            save(try await media.image([DrawingLayer(m.lights == nil ? [] : hatcher.lights(), tint: m.lights), DrawingLayer(hatch + drawing.visible(lines))], medium: m, aspect: aspect, height: 900), "media-\(name)-\(m.id)")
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
case "export":
    // vellum-render export <folder> <seed> <drill ids...>: the PDF guide and the USDZ of a drill
    for id in arguments.dropFirst(4) {
        let drill = Course.drill(id)!, concept = Course.concept(drill.conceptID), spec = Generator.scene(drill, seed: UInt64(arguments[3])!)
        let picture = try await SceneRenderer().image(of: spec, width: Int(1100 * spec.camera.frame.aspect), height: 1100, samples: 96)
        let guide = Guide(title: drill.title, goal: drill.goal, task: drill.task, lookFor: concept?.lookFor ?? [], mistakes: concept?.mistakes ?? [], scene: spec, stages: StageBuilder(spec).stages(drill.stages), kinds: drill.stages, subject: picture)
        try guide.pdf(paper: .a4)!.write(to: folder.appending(path: "\(id).pdf"))
        try SceneFile.usdz(spec, title: drill.title).write(to: folder.appending(path: "\(id).usdz"))
    }
case "bench":
    // vellum-render bench <folder>: time on the GPU for a frame while moving and for one while still, at window sizes
    for (name, spec) in [("solids", SceneSpec.basicForms), ("figure and skirt", Generator.scene(Course.drill("drapery.worn.1")!, seed: 3))] {
        let r = try SceneRenderer(), clock = ContinuousClock()
        let build = try clock.measure { try r.update(spec) }
        var moved = spec
        moved.camera.orbit(yaw: 0.1, pitch: 0)
        let again = try clock.measure { try r.update(moved) }
        print(name, "scene", build, "camera only", again, "ray tracing hardware", r.hasRayTracingHardware)
        for (label, w, h, scale, bounces) in [("moving", 2560, 1600, 0.55, 1), ("still", 2560, 1600, 1.0, 4), ("still", 1179, 2556, 1.0, 4)] {
            var times: [Double] = []
            for _ in 0..<12 {
                times.append(try await r.time(SceneRenderer.Pass(width: Int(Double(w) * scale), height: Int(Double(h) * scale), samples: 1, bounces: bounces)))
            }
            print("  \(label) \(w)x\(h) at \(scale): \(times.sorted()[6] * 1000) ms")
        }
    }
case "bake-drapes":
    // vellum-render bake-drapes <Sources/Exercises/Resources/Drapes> [ids...]
    let wanted = Set(arguments.dropFirst(3)), solver = try ClothSolver()
    for r in Drapes.recipes where wanted.isEmpty || wanted.contains(r.id) {
        var scene = SceneSpec()
        if let preset = PosePreset.bodies.first(where: { $0.id == r.on }) {
            let shape = BodyPreset.all.first { $0.id == r.body }!.shape
            var pose = preset.pose
            // Arms out of the way: beside the body and a little back.
            if r.style != .cape { for s in Side.allCases { pose[.shoulder, s] = JointAngles(bend: r.style == .lap ? -24 : -14, spread: r.style == .lap ? 20 : 26, twist: 0); pose[.elbow, s] = JointAngles(bend: 14) } }
            if r.style == .lap { for s in Side.allCases { pose[.hip, s].spread = 5 } }
            let s = Poser(shape).settled(pose, on: preset.contacts)
            scene = .study(FigureSpec(shape: shape, pose: s.pose), pelvis: s.pelvis, seat: preset.seat)
        } else if !r.on.isEmpty {
            let shape: FormShape = switch r.on { case "ball": .sphere(radius: 0.2); case "drum": .cylinder(radius: 0.19, height: 0.5); case "cone": .cone(radius: 0.22, topRadius: 0, height: 0.62); default: .box(size: V3(0.42, 0.4, 0.36)) }
            scene.forms = [FormSpec(id: 1, name: shape.displayName, shape: shape)]
            scene.forms[0].restOnGround()
        }
        do {
            let d = try Draping(r.style, in: scene, size: r.size, fabric: r.fabric, seed: r.seed), done = try await solver.settle(d, longest: 9)
            for (i, p) in d.pegs.enumerated() { scene.forms.append(FormSpec(id: 20 + i, name: "Hook", shape: .sphere(radius: 0.011), transform: Transform(position: p + V3(0, 0.006, 0)))) }
            scene.forms.append(d.form(id: 9, points: done.points, material: .paper))
            let data = try Drapes.encode(scene.forms)
            try data.write(to: folder.appending(path: r.id + ".drape"))
            print(r.id, data.count / 1024, "KB", "top \(done.topSpeed) mean \(done.speed) stretch \(done.stretch) depth \(done.depth)")
        } catch { print(r.id, "FAILED", error) }
    }
case "drape":
    // vellum-render drape <folder> <style> [size] [fabric] [seed] [pose]
    let style = DrapeStyle(rawValue: arguments[3])!, size = arguments.count > 4 ? Double(arguments[4])! : 1.0, fabric = arguments.count > 5 ? Fabric(rawValue: arguments[5])! : .linen, seed = arguments.count > 6 ? UInt64(arguments[6])! : 1
    var scene = SceneSpec(lights: SceneSpec.basicForms.lights)
    if style.needsFigure {
        let id = arguments.count > 7 ? arguments[7] : style == .lap ? "seated" : "standing", preset = PosePreset.bodies.first { $0.id == id }!, shape = BodyPreset.all[seed % 2 == 0 ? 0 : 1].shape
        let s = Poser(shape).settled(preset.pose, on: preset.contacts)
        scene = .study(FigureSpec(shape: shape, pose: s.pose), pelvis: s.pelvis, yaw: 30, seat: preset.seat)
    } else if style == .cover {
        scene.forms = [FormSpec(id: 1, name: "Form", shape: seed % 3 == 0 ? .sphere(radius: 0.2) : seed % 3 == 1 ? .box(size: V3(0.4, 0.4, 0.4)) : .cylinder(radius: 0.18, height: 0.5))]
        scene.forms[0].transform.rotation = Transform(rotation: Transform.yaw(30)).rotation
        scene.forms[0].restOnGround()
    }
    let draping = try Draping(style, in: scene, size: size, fabric: fabric, seed: seed), began = ContinuousClock.now
    let settled = try await ClothSolver().settle(draping)
    print(style, draping.columns, draping.rows, ContinuousClock.now - began, "fell \(settled.seconds) s, top \(settled.topSpeed) mean \(settled.speed), stretch \(settled.stretch * 100)%, depth \(settled.depth * 1000) mm")
    scene.forms.append(draping.form(id: 9, points: settled.points, material: .paper))
    if !style.needsFigure {
        let c = scene.forms.last!
        scene.camera = CameraSpec(position: V3(1.2, c.transform.position.y + 0.5, 2.4) * max(c.shape.size.max(), 0.7) * 1.15, target: c.transform.position, focalLength: 60)
    }
    save(try await SceneRenderer().image(of: scene, width: Int(1000 * scene.camera.frame.aspect), height: 1000, samples: 96), "drape-\(style)-\(seed)")
    let builder = time("resolve") { StageBuilder(scene, quality: .quick) }
    for kind in [StageKind.folds, .contour, .shadowShapes] {
        let stage = time("\(kind)") { builder.stage(kind) }
        save(PlateRenderer.image(stage.strokes, aspect: scene.camera.frame.aspect, height: 1000, callouts: stage.callouts), "drape-\(style)-\(seed)-\(kind)")
    }
case "figure":
    // vellum-render figure <folder> <bodies|hands|heads> <body> <yaw> [pose...]: shaded figures.
    let all = arguments[3] == "bodies" ? PosePreset.bodies : arguments[3] == "hands" ? PosePreset.hands : PosePreset.heads
    let body = BodyPreset.all.first { $0.id == arguments[4] } ?? BodyPreset.all[0], renderer = try SceneRenderer()
    let part: FigureSpec.Part = arguments[3] == "bodies" ? .body : arguments[3] == "hands" ? .hand(.right) : .bust
    for p in all where arguments.count < 7 || arguments[6...].contains(p.id) {
        let stance = part == .body ? time("\(p.id) stance") { p.stance(body.shape) } : Stance(pose: p.pose, pelvis: .zero)
        let s = SceneSpec.study(FigureSpec(shape: body.shape, pose: stance.pose, part: part), pelvis: part == .body ? stance.pelvis : nil, yaw: Double(arguments[5]) ?? 25, seat: p.seat)
        if part == .body {
            let q = Poser(body.shape), b = q.balance(stance, contacts: p.contacts), r = ResolvedFigure(FigureSpec(shape: body.shape, pose: stance.pose)), m = r.model
            var low: [String: Float] = [:]
            for v in r.vertices.indices {
                let w = (Int(m.skinStart[v])..<Int(m.skinStart[v + 1])).max { m.skinWeights[$0] < m.skinWeights[$1] }!, n = m.boneNames[Int(m.skinBones[w])]
                low[n] = min(low[n] ?? 9, r.vertices[v].y + Float(stance.pelvis.y))
            }
            print("  overlap \(Int(q.depth(stance.pose) * 1000)) mm, balance \(Int((b.margin * 1000).clamped(-9999, 9999))) mm, under ground:", low.filter { $0.value < -0.004 }.sorted { $0.value < $1.value }.prefix(6).map { "\($0.key) \(Int($0.value * 1000))" })
        }
        if let bone = ProcessInfo.processInfo.environment["CLOSE"] {
            // A close look at one joint: CLOSE=wrist.R
            var c = s
            let r = ResolvedFigure(FigureSpec(shape: body.shape, pose: stance.pose, part: part)), at = r.segment(bone).origin + s.forms[0].transform.position
            c.camera.position = at + (s.camera.position - s.camera.target) / length(s.camera.position - s.camera.target) * 1.6
            c.camera.target = at
            c.camera.focalLength = 110
            save(try await renderer.image(of: c, width: 600, height: 800, samples: 48), "close-\(body.id)-\(arguments[5])-\(p.id)-\(bone)")
            continue
        }
        save(try await renderer.image(of: s, width: 450, height: 600, samples: 48), "figure-\(arguments[3])-\(body.id)-\(arguments[5])-\(p.id)")
    }
case "figure-lines":
    // vellum-render figure-lines <folder> <bodies|hands|heads> <body> <yaw> [pose...]: the raw outline.
    let all = arguments[3] == "bodies" ? PosePreset.bodies : arguments[3] == "hands" ? PosePreset.hands : PosePreset.heads
    let body = BodyPreset.all.first { $0.id == arguments[4] } ?? BodyPreset.all[0]
    let part: FigureSpec.Part = arguments[3] == "bodies" ? .body : arguments[3] == "hands" ? .hand(.right) : .bust
    for p in all where arguments.count < 7 || arguments[6...].contains(p.id) {
        let stance = part == .body ? p.stance(body.shape) : Stance(pose: p.pose, pelvis: .zero)
        let s = SceneSpec.study(FigureSpec(shape: body.shape, pose: stance.pose, part: part), pelvis: part == .body ? stance.pelvis : nil, yaw: Double(arguments[5]) ?? 25, seat: p.seat)
        let d = time("resolve") { LineDrawing(ResolvedScene(s)) }, l = time("outlines") { d.extractor.outlines() }
        save(PlateRenderer.image(d.visible(l), aspect: s.camera.frame.aspect, height: 900), "raw-\(arguments[3])-\(p.id)")
        // The construction forms over the light outline, and the joined body.
        let figure = FigureSpec(shape: body.shape, pose: stance.pose, part: part), faint = d.visible(l).map { q in var t = q; t.strength = 0.35; return t }
        var masses = s
        masses.forms = ResolvedFigure(figure).solids().enumerated().map { i, m in FormSpec(id: 100 + i, name: m.id, shape: .mass(figure, m.id), transform: s.forms[0].transform) }
        let dm = time("masses") { LineDrawing(ResolvedScene(masses)) }, lm = dm.extractor.outlines()
        save(PlateRenderer.image(faint + dm.hidden(lm) + dm.visible(lm).map { q in Stroke(q.points, role: .primitive, formID: q.formID) }, aspect: s.camera.frame.aspect, height: 900), "mass-\(arguments[3])-\(p.id)")
        var joined = s
        joined.forms = [FormSpec(id: 1, name: "Body", shape: .blendedFigure(figure), transform: s.forms[0].transform)]
        let dj = time("joined") { LineDrawing(ResolvedScene(joined)) }
        save(PlateRenderer.image(faint + dj.visible(dj.extractor.outlines()), aspect: s.camera.frame.aspect, height: 900), "join-\(arguments[3])-\(p.id)")
    }
case "pose-speed":
    // vellum-render pose-speed <folder>: the parts of one step of dragging a hand, in milliseconds, each the middle of 20.
    let shape = BodyPreset.all[0].shape, poser = Poser(shape), clock = ContinuousClock()
    var stance = PosePreset.bodies[0].stance(shape)
    func median(_ name: String, _ work: () -> Void) {
        let t = (0..<20).map { _ in clock.measure(work) / .milliseconds(1) }.sorted()
        print("\(name): \((t[10] * 100).rounded() / 100) ms, slowest \((t[19] * 100).rounded() / 100)")
    }
    let model = BodyModel.shared
    _ = ResolvedFigure(FigureSpec(shape: shape, pose: stance.pose)).solids()
    var k = 0.0
    median("solve") { k += 0.01; stance = poser.dragged(.hand(.left), to: poser.place(.hand(.left), in: stance) + V3(0.01, 0.01, 0.01), from: stance, contacts: [.foot(.left), .foot(.right)], steps: 3) }
    let r = ResolvedFigure(FigureSpec(shape: shape, pose: stance.pose))
    median("skin and relax") { _ = ResolvedFigure(FigureSpec(shape: shape, pose: stance.pose)) }
    median("skin only") { _ = model.skin(r.vertices, r.posed.moves) }
    median("coarse mesh") { _ = r.mesh(smoothing: 0) }
    median("smooth mesh") { _ = r.mesh(smoothing: 1) }
    let coarse = r.mesh(smoothing: 0)
    median("tree of coarse mesh") { _ = BVH(positions: coarse.positions, indices: coarse.indices) }
    median("balance") { _ = poser.balance(stance) }
case "shape-speed":
    // vellum-render shape-speed <folder>: what a slider of the body costs, and the first scene after launch.
    let clock = ContinuousClock()
    print("first study", clock.measure { _ = SceneSpec.study(FigureSpec(shape: BodyPreset.all[0].shape, pose: PosePreset.bodies[1].stance(BodyPreset.all[0].shape).pose)) })
    print("second study", clock.measure { _ = SceneSpec.study(FigureSpec(shape: BodyPreset.all[1].shape, pose: PosePreset.bodies[1].stance(BodyPreset.all[1].shape).pose)) })
    var shape = BodyPreset.all[0].shape
    var poser: Poser?
    for i in 1...3 {
        shape.build = 0.5 + Double(i) * 0.05
        print("rest body", clock.measure { poser = Poser(shape) }, "again", clock.measure { poser = Poser(shape) }, "settle", clock.measure { _ = poser!.settled(PosePreset.bodies[1].pose, on: PosePreset.bodies[1].contacts) }, "draft mesh", clock.measure { _ = ResolvedFigure(FigureSpec(shape: shape, pose: PosePreset.bodies[1].pose)).mesh(smoothing: 0) })
    }
case "drag":
    // vellum-render drag <folder>: how far each handle follows when it is pulled, and what holds it back.
    let shape = BodyPreset.all[0].shape, poser = Poser(shape), start = PosePreset.bodies[0].stance(shape), held = poser.contacts(in: start)
    for (h, move) in [(PoseHandle.hips, V3(0, -0.15, 0)), (.chest, V3(0, 0, 0.12)), (.hand(.left), V3(0.1, 0.35, 0.3)), (.foot(.right), V3(-0.1, 0.25, 0.25))] {
        var s = start
        let from = poser.place(h, in: start)
        for k in 1...30 {
            s = poser.dragged(h, to: from + move * (Double(k) / 30), from: s, contacts: held, steps: 3)
            if k % 6 == 0 { print(h.name, k, "moved", poser.place(h, in: s) - from, "depth", poser.depth(s.pose), "knee", s.pose[.knee, .left].bend, "pelvis", s.pelvis.y) }
        }
    }
    for n in [3, 10, 60] {
        let a = poser.dragged(.hips, to: poser.place(.hips, in: start) + V3(0, -0.15, 0), from: start, contacts: held, steps: n)
        func at(_ b: String) -> V3 { a.pelvis + poser.skeleton.segment(b, in: poser.skeleton.posed(a.pose)).origin }
        print("steps", n, "pelvis", a.pelvis, "hip", a.pose[.hip, .left], "knee", a.pose[.knee, .left].bend, "ankle", a.pose[.ankle, .left], "toes", a.pose[.toes, .left].bend, "foot", at("foot.L"), at("toe3-1.L"), "contacts", poser.contacts(in: a).count)
    }
    for b in BodyPreset.all {
        let stance = PosePreset.bodies[0].stance(b.shape), r = ResolvedFigure(FigureSpec(shape: b.shape, pose: stance.pose))
        let far = r.solids().filter { $0.kind == .round && $0.rings.count > 1 && !$0.mass.hasSuffix(".R") }.map { s -> String in
            let along = normalize(s.rings[s.rings.count - 1].centre - s.rings[0].centre), mid = s.centre, reach = s.rings.map { max(length($0.u), length($0.v)) }.max()! * 1.4
            let d = r.vertices.filter { v in let q = v.double - mid; return abs(dot(q, along)) < 0.02 && length(q - along * dot(q, along)) < reach }.map { Double(s.distance($0)) }.sorted()
            return d.isEmpty ? "\(s.id) -" : "\(s.id) \(Int(d[d.count / 10] * 1000))/\(Int(d[d.count / 2] * 1000))/\(Int(d[d.count * 9 / 10] * 1000))"
        }
        print(b.id, far.joined(separator: ", "))
    }
case "body-look":
    // vellum-render body-look <folder> <yaw> <name> <key=value,...> ...: any body, standing. Keys are those of BodyShape and its controls.
    let renderer = try SceneRenderer()
    for k in stride(from: 4, to: arguments.count - 1, by: 2) {
        var shape = BodyShape(sex: 0.5, age: 0.05, height: 0.45, proportions: 0.3)
        for pair in arguments[k + 1].split(separator: ",") {
            let p = pair.split(separator: "="), x = Double(p[1])!
            switch p[0] {
            case "sex": shape.sex = x
            case "age": shape.age = x
            case "height": shape.height = x
            case "build": shape.build = x
            case "muscle": shape.muscle = x
            default: shape.controls[BodyControl(rawValue: String(p[0]))!] = x
            }
        }
        let stance = PosePreset.bodies[0].stance(shape), m = BodyMeasures.of(shape)
        print("\(arguments[k]): tall \(Int(m.height * 100)), waist \(Int(m.waist * 100)), seat \(Int(m.seat * 100)), definition \(shape.definition)")
        let s = SceneSpec.study(FigureSpec(shape: shape, pose: stance.pose), pelvis: stance.pelvis, yaw: Double(arguments[3])!)
        save(try await renderer.image(of: s, width: 420, height: 720, samples: 48), "body-\(arguments[k])")
    }
case "body-sizes":
    // vellum-render body-sizes <folder>: waist, hip and calf of a man and a woman for several builds, in cm, and the volume in litres.
    for sex in [0.0, 1.0] { for muscle in [0.2, 0.5, 0.9] { for build in [0, 0.25, 0.5, 0.75, 1.0] {
        let shape = BodyShape(sex: sex, age: 0.1, height: 0.5, build: build, muscle: muscle, proportions: 0.4), m = BodyModel.shared, v = m.rest(shape).vertices
        let top = v.map(\.y).max()!, low = v.map(\.y).min()!, tall = top - low
        func size(_ at: Float, _ reach: Float) -> String {
            let s = v.filter { abs($0.y - (low + tall * at)) < 0.012 && abs($0.x) < reach }
            return "\(Int(((s.map(\.x).max() ?? 0) - (s.map(\.x).min() ?? 0)) * 100)) x \(Int(((s.map(\.z).max() ?? 0) - (s.map(\.z).min() ?? 0)) * 100))"
        }
        let volume = m.quads.reduce(Float(0)) { sum, q in let a = v[Int(q.x)], b = v[Int(q.y)], c = v[Int(q.z)], d = v[Int(q.w)]; return sum + (dot(a, cross(b, c)) + dot(a, cross(c, d))) / 6 }
        print("sex \(sex) muscle \(muscle) build \(build): tall \(Int(tall * 100)), waist \(size(0.62, 0.24)), hips \(size(0.52, 0.28)), volume \(Int(volume * 1000))")
    } } }
case "figure-stages":
    // vellum-render figure-stages <folder> <bodies|hands|heads> <body> <yaw> [pose...]: every step of a construction.
    let all = arguments[3] == "bodies" ? PosePreset.bodies : arguments[3] == "hands" ? PosePreset.hands : PosePreset.heads
    let body = BodyPreset.all.first { $0.id == arguments[4] } ?? BodyPreset.all[0]
    let part: FigureSpec.Part = arguments[3] == "bodies" ? .body : arguments[3] == "hands" ? .hand(.right) : .bust
    for p in all where arguments.count < 7 || arguments[6...].contains(p.id) {
        let stance = part == .body ? p.stance(body.shape) : Stance(pose: p.pose, pelvis: .zero)
        let s = SceneSpec.study(FigureSpec(shape: body.shape, pose: stance.pose, part: part), pelvis: part == .body ? stance.pelvis : nil, yaw: Double(arguments[5]) ?? 25, seat: p.seat)
        let builder = time("\(p.id) builder") { StageBuilder(s) }
        var ghost: [Stroke] = []
        for (i, k) in StageKind.figure.enumerated() {
            let stage = time("  \(k.rawValue)") { builder.stage(k) }
            save(PlateRenderer.image(ghost + stage.strokes, aspect: s.camera.frame.aspect, height: 900), "stage-\(arguments[3])-\(body.id)-\(p.id)-\(i + 1)")
            if k.staysOnSheet { ghost = (k == .contour ? [] : ghost.map { q in var t = q; t.strength *= 0.35; return t }) + stage.strokes.map { q in var t = q; t.strength *= k == .contour ? 1 : 0.3; return t } }
        }
    }
case "figure-map":
    // vellum-render figure-map <folder> <view> <x0> <x1> <y0> <y1> [bones...]: the reference body seen square on, with a grid in centimetres.
    let r = SurfaceMap.reference, n = arguments.dropFirst(4).prefix(4).map { Double($0)! / 100 }, view = SurfaceMap.View(rawValue: arguments[3])!
    let wide = n[1] - n[0], tall = n[3] - n[2], scale = 1100 / max(wide, tall), w = Int(wide * scale), h = Int(tall * scale)
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let only = Array(arguments.dropFirst(8))
    let map = SurfaceMap(bones: only)
    // Triangles straight into a depth buffer.
    var depth = [Double](repeating: -.infinity, count: w * h), grey = [UInt8](repeating: 255, count: w * h)
    var smooth = [V3](repeating: .zero, count: map.skin.count)
    for t in map.triangles {
        let a = map.skin[Int(t.x)].double, c = cross(map.skin[Int(t.y)].double - a, map.skin[Int(t.z)].double - a)
        for i in 0..<3 { smooth[Int(t[i])] += c }
    }
    let lamp = normalize(view.towards * 0.8 + view.across * -0.6 + V3(0, 0.6, 0))
    for t in map.triangles {
        let c = (0..<3).map { map.skin[Int(t[$0])].double }, q = c.map { V2((dot($0, view.across) - n[0]) * scale, (dot($0, view.up) - n[2]) * scale) }
        let area = cross2(q[1] - q[0], q[2] - q[0]), lo = simd_min(q[0], simd_min(q[1], q[2])), hi = simd_max(q[0], simd_max(q[1], q[2]))
        guard abs(area) > 1e-9, hi.x > 0, hi.y > 0, lo.x < Double(w - 1), lo.y < Double(h - 1) else { continue }
        for y in max(0, Int(lo.y))...min(h - 1, Int(hi.y) + 1) { for x in max(0, Int(lo.x))...min(w - 1, Int(hi.x) + 1) {
            let p = V2(Double(x) + 0.5, Double(y) + 0.5), k1 = cross2(p - q[0], q[2] - q[0]) / area, k2 = cross2(q[1] - q[0], p - q[0]) / area, k0 = 1 - k1 - k2
            guard k0 >= 0, k1 >= 0, k2 >= 0 else { continue }
            let z = dot(c[0], view.towards) * k0 + dot(c[1], view.towards) * k1 + dot(c[2], view.towards) * k2, i = (h - 1 - y) * w + x
            if z > depth[i] {
                depth[i] = z
                let m = normalize(smooth[Int(t.x)] * k0 + smooth[Int(t.y)] * k1 + smooth[Int(t.z)] * k2)
                grey[i] = UInt8(pow(max(0, dot(m, lamp)), 0.8) * 215 + 25)
            }
        } }
    }
    let provider = CGDataProvider(data: Data(grey) as CFData)!
    context.draw(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!, in: CGRect(x: 0, y: 0, width: w, height: h))
    let every = max(wide, tall) > 0.8 ? 0.05 : max(wide, tall) > 0.3 ? 0.02 : 0.01
    func label(_ t: String, _ x: Double, _ y: Double) {
        let a = NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 15, nil), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.9, green: 0.1, blue: 0, alpha: 1)])
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(a), context)
    }
    for (lo, hi, isX) in [(n[0], n[1], true), (n[2], n[3], false)] {
        var k = Int((lo / every).rounded(.up))
        while Double(k) * every <= hi {
            let at = (Double(k) * every - lo) * scale, strong = k % 5 == 0
            context.setFillColor(CGColor(red: 1, green: 0.2, blue: 0, alpha: strong ? 0.55 : 0.22))
            context.fill(isX ? CGRect(x: at, y: 0, width: 1.5, height: Double(h)) : CGRect(x: 0, y: at, width: Double(w), height: 1.5))
            let t = "\(Int((Double(k) * every * 100).rounded()))"
            if isX { label(t, at + 2, 3) } else { label(t, 2, at + 2) }
            k += 1
        }
    }
    save(context.makeImage(), "map-\(arguments[3])-\(arguments[4])-\(arguments[6])")
    if only.isEmpty { for b in ["root", "spine05", "spine04", "spine03", "spine02", "spine01", "neck01", "neck02", "neck03", "head", "clavicle.L", "shoulder01.L", "upperarm01.L", "lowerarm01.L", "wrist.L", "finger3-1.L", "upperleg01.L", "lowerleg01.L", "foot.L", "toe3-1.L"] { let o = r.segment(b).origin; print(b, String(format: "%.1f %.1f %.1f", o.x * 100, o.y * 100, o.z * 100)) } }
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
        if let p = d.page { save(PlateRenderer.image(p.example(seed: seed), aspect: PageTask.aspect, height: 600), "page-\(p.rawValue)-\(seed)"); continue }
        let s = Generator.scene(d, seed: seed), check = Check(s, d), b = StageBuilder(s)
        if check.cost > 0 { print("\(id): \(check.problems)") }
        save(try await SceneRenderer().image(of: s, width: Int(480 * s.camera.frame.aspect), height: 480, samples: 48), "drill-\(id)-\(seed)-shaded")
        var ghost: [Stroke] = []
        for (i, stage) in b.stages(d.stages).enumerated() {
            print(stage.title, stage.beats(Dictionary(uniqueKeysWithValues: s.forms.map { ($0.id, $0.name) })).map { "\(($0.at * 100).rounded() / 100) \($0.title)" })
            save(PlateRenderer.image(ghost.map { var g = $0; g.strength *= 0.35; return g } + stage.strokes, aspect: s.camera.frame.aspect, height: 600, callouts: stage.callouts), "drill-\(id)-\(i)")
            if d.stages[i].staysOnSheet { ghost += stage.strokes }
        }
    }
default:
    print("usage: vellum-render lines|shade|tone <folder>")
}
