import Foundation
import Geometry
import SceneCore
import simd

/// Steps that belong to one lesson: ellipses, repetition in depth, slopes, edges, colour and composition.
extension StageBuilder {
    private var sheet: V2 { V2(spec.camera.frame.aspect, 1) }

    private func make(_ kind: StageKind, _ title: String, _ note: String, _ strokes: [Stroke], _ callouts: [Callout] = []) -> Stage {
        Stage(id: kind.rawValue, title: title, note: note, strokes: strokes, callouts: callouts)
    }

    private func middle(_ f: FormSpec) -> V2? { scene.projector.project(f.transform.position) }

    private func isGround(_ i: Int) -> Bool { field.form[i] < 0 || scene.forms[Int(field.form[i])].id == ResolvedScene.groundID }

    // MARK: Line and ellipse

    func points() -> Stage {
        let r = 0.006 * scale
        var strokes: [Stroke] = [], seen: [V2] = []
        for f in spec.forms where f.hasStraightEdges {
            let h = f.shape.size / 2
            for k in 0..<8 {
                let corner = f.transform.point(h * V3(k & 1 == 0 ? -1 : 1, k & 2 == 0 ? -1 : 1, k & 4 == 0 ? -1 : 1))
                let out = normalize(corner - f.transform.position), eye = scene.projector.toEye(from: corner), start = corner + (out + eye) * scene.lift * 2
                guard let p = scene.projector.project(corner), !scene.bvh.isBlocked(origin: start.float, direction: eye.float, maxDistance: Float(distance(corner, scene.projector.origin))),
                      !seen.contains(where: { distance($0, p) < r * 1.5 }) else { continue }
                seen.append(p)
                strokes += [Stroke(line: [p - V2(r, 0), p + V2(r, 0)], role: .contour, weight: 0.6, taper: 0, formID: f.id), Stroke(line: [p - V2(0, r), p + V2(0, r)], role: .contour, weight: 0.6, taper: 0, formID: f.id)]
            }
        }
        return make(.points, "Mark the ends", "Mark where each edge begins and ends. Move your arm between two marks a few times without touching the paper, then draw the line in one stroke.", strokes)
    }

    private struct Circle { var centre, u, v: V3; var radius: Double; var id: Int }

    /// The end circles of all round forms.
    private var circles: [Circle] {
        parts.flatMap { owner, forms in
            forms.flatMap { f -> [Circle] in
                let ends: (Double, Double, Double)? = switch f.shape {
                case .cylinder(let r, let h): (r, r, h)
                case .cone(let r, let t, let h): (r, t, h)
                default: nil
                }
                guard let (r, t, h) = ends, abs(f.transform.scale.x - f.transform.scale.z) < 1e-6 else { return [] }
                let a = f.transform.axes, s = f.transform.scale, isThin = h * s.y < 0.15 * r * s.x
                return [(h / 2, t), isThin ? (0, 0) : (-h / 2, r)].filter { $0.1 > 1e-4 }.map { Circle(centre: f.transform.position + a[1] * $0.0 * s.y, u: a[0], v: a[2], radius: $0.1 * s.x, id: owner.id) }
            }
        }
    }

    private func ellipse(_ c: Circle) -> [V2] {
        (0..<72).compactMap { k in let t = Double(k) * 5.0.radians; return scene.projector.project(c.centre + (c.u * cos(t) + c.v * sin(t)) * c.radius) }
    }

    func ellipseBoxes() -> Stage {
        var out: [Stroke] = []
        for c in circles {
            // Turn the square to the picture, so that its sides run like the edges of a room.
            var u = c.u, v = c.v
            let across = scene.projector.right - cross(c.u, c.v) * dot(scene.projector.right, cross(c.u, c.v))
            if length(across) > 0.2 { u = normalize(across); v = normalize(cross(u, cross(c.u, c.v))) }
            func at(_ x: Double, _ y: Double) -> V3 { c.centre + (u * x + v * y) * c.radius }
            func add(_ a: V3, _ b: V3, _ role: StrokeRole, _ s: Double = 1) { if let (p, q) = scene.projector.project(a, b) { out.append(line(p, q, role, strength: s, id: c.id)) } }
            add(at(-1, -1), at(1, -1), .axis); add(at(-1, 1), at(1, 1), .axis); add(at(-1, -1), at(-1, 1), .axis); add(at(1, -1), at(1, 1), .axis)
            add(at(-1, -1), at(1, 1), .measure); add(at(-1, 1), at(1, -1), .measure); add(at(0, -1), at(0, 1), .measure); add(at(-1, 0), at(1, 0), .measure)
            let e = ellipse(c)
            if e.count == 72 { out.append(Stroke(line: e + [e[0]], role: .primitive, taper: 0, formID: c.id)) }
        }
        return make(.ellipseBoxes, "Circle in its square", "Draw the square in perspective, then its diagonals to find the centre. The ellipse touches each side at the end of the centre lines. Its widest place lies in front of the centre of the circle.", out)
    }

    func ellipseAxes() -> Stage {
        var out: [Stroke] = [], notes: [Callout] = []
        for c in circles {
            let e = ellipse(c)
            guard e.count == 72, let fit = fitEllipse(e), fit.major > 0.01 else { continue }
            out.append(line(fit.centre - fit.direction * fit.major, fit.centre + fit.direction * fit.major, .axis, over: 0.02 * scale, strength: 1.2, id: c.id))
            let up = cross(c.u, c.v) * c.radius
            if let (a, b) = scene.projector.project(c.centre - up * 0.8, c.centre + up * 0.8) { out.append(line(a, b, .axis, over: 0.01 * scale, id: c.id)) }
            let degree = asin((fit.minor / fit.major).clamped(0, 1)).degrees
            if spec.forms.count < 7 { notes.append(Callout(anchor: fit.centre + fit.direction * fit.major * (fit.direction.x > 0 ? 1 : -1), text: "\(Int(degree.rounded()))°", detail: "An ellipse of 0° is a line, one of 90° a full circle. The further a level circle lies from your eye level, the rounder it looks.")) }
        }
        return make(.ellipseAxes, "Axes of the ellipses", "The long axis of each ellipse stands square to the axis of the form. Check this before the curve: a leaning long axis makes the form look bent.", out, notes)
    }

    // MARK: Perspective

    func repetition() -> Stage {
        let row = spec.forms, p = scene.projector
        guard row.count > 2 else { return make(.repetition, "Repeat in depth", "", []) }
        let ends = row.map { f -> (top: V3, base: V3) in let u = f.transform.axes[1] * f.shape.size.y / 2; return (f.transform.position + u, f.transform.position - u) }
        var out: [Stroke] = []
        func add(_ a: V3, _ b: V3, _ role: StrokeRole, _ s: Double = 1) { if let (q, r) = p.project(a, b) { out.append(line(q, r, role, over: 0.01 * scale, strength: s)) } }
        let last = ends.count - 1
        add(ends[0].top, ends[last].top, .axis, 1.2)
        add(ends[0].base, ends[last].base, .axis, 1.2)
        add((ends[0].top + ends[0].base) / 2, (ends[last].top + ends[last].base) / 2, .axis)
        for e in ends { add(e.base, e.top, .primitive) }
        // From the top of one post through the middle of the next to the foot of the one after.
        for i in 0..<(ends.count - 2) { add(ends[i].top, ends[i + 2].base, .measure, 1.3) }
        return make(.repetition, "Repeat in depth", "Draw the first two posts and the lines along tops, middles and feet. A line from the top of the first through the middle of the second meets the ground where the third stands. Go on like this.", out)
    }

    /// Sloping directions with two edges each: the sides of wedges and the noses of steps.
    private var slopeEdges: [(id: Int, edges: [(V3, V3)])] {
        var out = spec.forms.compactMap { f -> (id: Int, edges: [(V3, V3)])? in
            guard case .wedge(let s) = f.shape else { return nil }
            return (f.id, [-1.0, 1].map { x in (f.transform.point(V3(x * s.x, -s.y, s.z) / 2), f.transform.point(V3(x * s.x, s.y, -s.z) / 2)) })
        }
        let steps = spec.forms.filter { $0.name.hasPrefix("Step") }
        if let a = steps.first, let b = steps.last, steps.count > 2 {
            out.append((a.id, [-1.0, 1].map { x in (a.transform.point(a.shape.size / 2 * V3(x, 1, 1)), b.transform.point(b.shape.size / 2 * V3(x, 1, 1))) }))
        }
        return out
    }

    func slopes() -> Stage {
        let p = scene.projector, margin = V2(0.1, 0.1), guide = PerspectiveGuide(spec, forms: [])
        var out: [Stroke] = [], notes: [Callout] = []
        func add(_ a: V2, _ b: V2, _ role: StrokeRole, _ s: Double, _ id: Int?) { if let (q, r) = clip(a, b, -margin, sheet + margin) { out.append(line(q, r, role, strength: s, id: id)) } }
        for (a, b) in zip(guide.horizon, guide.horizon.dropFirst()) { add(a, b, .horizon, 1, nil) }
        for s in slopeEdges {
            let d = normalize(s.edges[0].1 - s.edges[0].0), level = V3(d.x, 0, d.z)
            for (a, b) in s.edges {
                guard let (q, r) = p.project(a, b) else { continue }
                add(q, r, .primitive, 1, s.id)
                if let v = p.vanishingPoint(of: d).point { add(distance(q, v) < distance(r, v) ? q : r, v, .convergence, 1.4, s.id) }
            }
            if let v = p.vanishingPoint(of: d).point, let w = p.vanishingPoint(of: level).point {
                add(w, v, .measure, 1.3, s.id)
                for (q, name) in [(v, "Slope VP"), (w, "Level VP")] where q.x > 0.02 && q.x < sheet.x - 0.02 && q.y > 0.02 && q.y < 0.98 { notes.append(Callout(anchor: q, text: name, detail: "The two points stand one above the other, because the slope runs in the same direction as the level edges below it.")) }
            }
        }
        return make(.slopes, "Vanishing point of the slope", "Find where the level edges below the slope vanish on the horizon. The slope itself vanishes straight above that point when it climbs away from you, straight below when it drops.", out, notes)
    }

    func distortion() -> Stage {
        var s = spec
        s.camera.distortion = 0
        let d = LineDrawing(ResolvedScene(s, detail: 64)), straight = d.visible(d.extractor.outlines()).map { t in Stroke(t.points, role: .axis, strength: 0.9, formID: t.formID) }
        return make(.distortion, "Without the lens", "These are the straight edges as pure perspective places them. A real wide lens bends them, more so towards the corners. Compare both before you decide what to draw.", straight)
    }

    // MARK: Light

    func planes() -> Stage {
        let groups = ValueGroups(field.form.indices.filter { !isGround($0) }.map { field.lightness[$0] }, count: 3)
        guard groups.values.count > 1 else { return make(.planes, "Planes", "", []) }
        let h = Hatcher(scene, field, axis: axes), top = groups.values.last!, low = groups.values.first!
        let strokes = h.flat(spacing: 0.0085, turn: 0, only: { !isGround($0) }) { groups.value(of: $0) < top } + (groups.values.count > 2 ? h.flat(spacing: 0.0075, turn: 42, only: { !isGround($0) }) { groups.value(of: $0) == low } : [])
        return make(.planes, "One value per plane", "Give each plane one flat value: the plane that faces the light stays paper, the one turned away gets two layers. Planes that face the same way share a value.", strokes)
    }

    func edges() -> Stage {
        let lines = drawing.extractor.outlines() + drawing.extractor.intersections()
        let runs = EdgeAnalysis(field, lines: lines.filter(\.isVisible).map(\.points) + drawing.shadowEdges().map { $0.points.map(\.position) }).runs
        var best: [EdgeQuality: (Double, V2)] = [:], out: [Stroke] = []
        for r in runs where r.points.count > 1 {
            let (weight, strength) = switch r.quality { case .hard: (1.25, 1.0); case .firm: (0.85, 0.75); case .soft: (1.1, 0.4); case .lost: (0.4, 0.18) }
            out.append(Stroke(line: r.points, role: .contour, weight: weight, strength: strength, taper: 0.2))
            let n = r.points.pathLength
            if n > best[r.quality]?.0 ?? 0.05 { best[r.quality] = (n, r.points[r.points.count / 2]) }
        }
        return make(.edges, "Edges", "Decide for every edge how fast the value changes. Press for the hard ones, draw soft ones with the side of the pencil, and leave the lost ones out.", out, EdgeQuality.allCases.compactMap { q in best[q].map { Callout(anchor: $0.1, text: q.title, detail: q.explanation) } })
    }

    /// The form that takes up most of the picture.
    private var mainForm: Int? {
        var count: [Int32: Int] = [:]
        for i in field.form.indices where !isGround(i) { count[field.form[i], default: 0] += 1 }
        return count.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { scene.forms[Int($0.key)].id }
    }

    func zones() -> Stage {
        let id = mainForm ?? 0, a = LightAnalysis(scene, field, formID: id), r = 0.008 * scale
        let marks = a.marks.flatMap { m in [Stroke(line: [m.anchor - V2(r, r), m.anchor + V2(r, r)], role: .axis, taper: 0, formID: id), Stroke(line: [m.anchor + V2(-r, r), m.anchor + V2(r, -r)], role: .axis, taper: 0, formID: id)] }
        return make(.zones, "Zones of light", "Find each zone on the form before you shade it. Everything in the light stays lighter than anything in shadow.", drawing.shadowEdges() + marks, a.callouts)
    }

    func colours() -> Stage {
        guard let id = mainForm, let form = spec.forms.first(where: { $0.id == id }), let key = spec.lights.first(where: \.isOn) else { return make(.colours, "Colour in light and shadow", "", drawing.shadowEdges()) }
        let marks = LightAnalysis(scene, field, formID: id).marks
        // How much warmer the light side is than the fill that reaches the shadow.
        let isWarm = key.kelvin < spec.environment.ambientKelvin
        let g = spec.environment.ground.albedo, chroma = g.max() - g.min()
        let bounce = chroma > 0.08 ? "It also picks up the \(spec.environment.ground.name.lowercased()) colour that the ground throws back, most of all near the base." : "The pale ground adds light but hardly any colour."
        let text: [LightAnalysis.Zone: (String, String)] = [
            .highlight: ("Local colour, \(isWarm ? "warmer" : "cooler")", "\(form.material.name) under light of \(Int(key.kelvin)) K. The lamp's colour mixes with the object's own."),
            .coreShadow: ("Shadow, \(isWarm ? "cooler" : "warmer")", "The lamp is gone; only the \(isWarm ? "cooler" : "warmer") light of the surroundings is left. The object's own colour does not change, the light on it does."),
            .reflectedLight: ("Bounced colour", bounce),
        ]
        return make(.colours, "Colour in light and shadow", "Compare light side and shadow side of one object. Name which is warmer before you name the colour. In pencil, write the names beside the shapes.", drawing.shadowEdges(), marks.compactMap { m in text[m.zone].map { Callout(anchor: m.anchor, text: $0.0, detail: $0.1) } })
    }

    // MARK: Composition

    private var groupBox: (V2, V2)? {
        let p = spec.forms.flatMap(points)
        guard let f = p.first else { return nil }
        return (p.reduce(f, simd_min), p.reduce(f, simd_max))
    }

    private func rectangle(_ lo: V2, _ hi: V2, _ role: StrokeRole, strength: Double = 1, weight: Double = 1) -> [Stroke] {
        let c = [lo, V2(hi.x, lo.y), hi, V2(lo.x, hi.y)]
        return (0..<4).map { Stroke(line: [c[$0], c[($0 + 1) % 4]].resampled(spacing: 0.02), role: role, weight: weight, strength: strength, taper: 0) }
    }

    func framing() -> Stage {
        var out = rectangle(V2(0.006, 0.006), sheet - 0.006, .contour, weight: 0.7), notes: [Callout] = []
        if let (lo, hi) = groupBox {
            out += rectangle(simd_max(lo, .zero), simd_min(hi, sheet), .envelope)
            let share = Int(((hi - lo).x * (hi - lo).y / sheet.x * 100).rounded())
            notes.append(Callout(anchor: (lo + hi) / 2, text: "\(min(share, 100))% of the sheet", detail: "The box around the group. A small share leaves room and distance, a large one brings the subject close."))
        }
        return make(.framing, "Place the group on the sheet", "Draw the edge of the picture first: it is the first shape of the composition. Then place one box for the whole group and look at the four margins. Equal margins are calm, unequal ones give direction.", out, notes)
    }

    func guides() -> Stage {
        var out: [Stroke] = []
        for k in [1.0 / 3, 2.0 / 3] {
            out.append(line(V2(sheet.x * k, 0), V2(sheet.x * k, 1), .axis))
            out.append(line(V2(0, k), V2(sheet.x, k), .axis))
        }
        out += [line(.zero, sheet, .measure), line(V2(0, 1), V2(sheet.x, 0), .measure)]
        return make(.guides, "Thirds and diagonals", "Lay the lines over your sketch to see where things sit. They help you notice, they do not decide: move the subject off a line and see whether the picture gets better.", out)
    }

    func focus() -> Stage {
        // Contrast in small windows; the strongest one draws the eye.
        let w = max(field.height / 14, 4)
        var best = (0.0, V2.zero)
        for y in stride(from: w, to: field.height - w, by: w / 2) { for x in stride(from: w, to: field.width - w, by: w / 2) {
            var lo = Float.infinity, hi = -Float.infinity, sum: Float = 0, square: Float = 0, n: Float = 0
            for yy in stride(from: y - w / 2, through: y + w / 2, by: 2) { for xx in stride(from: x - w / 2, through: x + w / 2, by: 2) {
                let v = field.lightness[field.index(xx, yy)]
                lo = min(lo, v); hi = max(hi, v); sum += v; square += v * v; n += 1
            } }
            let spread = Double(max(square / n - (sum / n) * (sum / n), 0).squareRoot())
            if spread > best.0 { best = (spread, field.plate(field.index(x, y))) }
        } }
        let r = 0.09 * scale, ring = (0...60).map { k in best.1 + V2(cos(Double(k) * 6.0.radians), sin(Double(k) * 6.0.radians)) * r }
        return make(.focus, "Where the eye goes", "The strongest contrast wins: light against dark, sharp against soft, one odd shape among equals. Make sure it sits on what matters, and keep the rest quieter.", [Stroke(line: ring, role: .contour, weight: 0.6, taper: 0)],
                    [Callout(anchor: best.1, text: "Strongest contrast", detail: "The biggest jump in value of this picture. Your sharpest edges and darkest darks belong here.")])
    }

    func balance() -> Stage {
        // Weight is how far a place differs from the paper around it, times its area.
        var weight = 0.0, moment = V2.zero
        let ground = field.form.indices.filter { isGround($0) && field.visibility[$0] > 0.9 }.map { Double(field.lightness[$0]) }.sorted()
        let paper = ground.isEmpty ? 70 : ground[ground.count / 2]
        for i in field.form.indices where !isGround(i) || field.visibility[i] < 0.6 {
            let k = abs(Double(field.lightness[i]) - paper)
            weight += k
            moment += field.plate(i) * k
        }
        guard weight > 0 else { return make(.balance, "Balance", "", []) }
        let c = moment / weight, base = 0.95, r = 0.03 * scale, off = (c.x - sheet.x / 2) / sheet.x
        let strokes = drawing.shadowEdges() + [line(V2(sheet.x / 2, 0.02), V2(sheet.x / 2, 0.98), .measure), line(V2(c.x, c.y), V2(c.x, base), .axis, strength: 1.2),
                       line(V2(sheet.x * 0.1, base), V2(sheet.x * 0.9, base), .primitive), line(V2(c.x, base), V2(c.x - r, base + r), .primitive), line(V2(c.x, base), V2(c.x + r, base + r), .primitive), line(V2(c.x - r, base + r), V2(c.x + r, base + r), .primitive)]
        let side = abs(off) < 0.03 ? "in the middle" : "\(Int((abs(off) * 100).rounded()))% to the \(off < 0 ? "left" : "right")"
        return make(.balance, "Balance", "Imagine the picture on a seesaw: large and dark shapes weigh more, and so does a small one far from the middle. Off-centre weight is fine when something on the other side answers it.", strokes, [Callout(anchor: c, text: "Weight \(side)", detail: "The centre of everything that stands out from the paper, by size and contrast.")])
    }

    func depthOrder() -> Stage {
        let order = spec.forms.sorted { scene.projector.depth($0.transform.position) < scene.projector.depth($1.transform.position) }
        let names = order.count == 1 ? ["Front"] : order.count == 2 ? ["Front", "Back"] : ["Front"] + (1..<(order.count - 1)).map { _ in "Middle" } + ["Back"]
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element.id, Double($0.offset) / Double(max(order.count - 1, 1))) })
        var strokes = contour().strokes
        for i in strokes.indices { let k = rank[strokes[i].formID ?? -1] ?? 0; strokes[i].weight *= 1.35 - 0.8 * k; strokes[i].strength *= 1 - 0.45 * k }
        return make(.depthOrder, "Front to back", "Draw the front form whole, then what it covers. Let each line behind stop just short of the edge in front, and lighten the line with distance.", strokes, zip(order, names).compactMap { f, n in middle(f).map { Callout(anchor: $0, text: n, detail: "Where one outline crosses another, the unbroken one is in front.") } })
    }

    func thumbnails() -> Stage {
        var designs: [(String, SceneSpec)] = [("As it stands", spec)]
        func design(_ name: String, _ change: (inout CameraSpec) -> Void) { var s = spec; change(&s.camera); designs.append((name, s)) }
        design("Closer") { $0.frame.scale *= 0.62; $0.frame.offset += V2(0.05, 0.02) }
        design("Lower eye") { $0.orbit(yaw: 0.25, pitch: -0.3) }
        design("More room") { $0.frame.scale *= 1.45; $0.frame.offset += V2(0.2, -0.08) }
        let gap = 0.05, k = (1 - 3 * gap) / 2, cell = sheet * k, left = (sheet.x - 2 * cell.x) / 3
        var out: [Stroke] = [], notes: [Callout] = []
        for (i, d) in designs.enumerated() {
            let origin = V2(left + Double(i % 2) * (cell.x + left), gap + Double(i / 2) * (cell.y + gap))
            out += small(d.1, at: origin, height: k)
            notes.append(Callout(anchor: origin + V2(0.03, 0.03), text: d.0, detail: "Three values and no detail. If it reads at this size, it will read large."))
        }
        return make(.thumbnails, "Thumbnails", "Draw four small versions, a minute each, in three values. Change one thing at a time: distance, eye level, room around the group. Then pick one.", out, notes)
    }

    func formats() -> Stage {
        let box = groupBox ?? (sheet * 0.25, sheet * 0.75), size = box.1 - box.0, gap = 0.06
        let shapes: [(String, Double, String)] = [
            ("Upright", 0.75, "Stresses height. Tall subjects stand, and wide ones feel squeezed."),
            ("Square", 1, "Favours no direction. The subject itself has to give the movement."),
            ("Wide", 1.5, "Gives the ground and the space beside things a part to play."),
        ]
        // All three have the same area, so only the shape differs.
        let unit = (sheet.x - 4 * gap) / shapes.reduce(0) { $0 + $1.1.squareRoot() }
        var x = gap, out: [Stroke] = [], notes: [Callout] = []
        for (name, aspect, detail) in shapes {
            var design = spec
            design.camera = spec.camera.cropped(to: Viewfinder(centre: (box.0 + box.1) / 2, height: max(size.y / 0.7, size.x / aspect / 0.76), aspect: aspect))
            let height = unit / aspect.squareRoot(), origin = V2(x, 0.5 - height / 2)
            out += small(design, at: origin, height: height)
            notes.append(Callout(anchor: origin + V2(height * aspect / 2, 0), text: name, detail: detail))
            x += height * aspect + gap
        }
        return make(.formats, "Three formats", "Draw an upright, a square and a wide frame of the same size in area. Put the group in each, as large as it comfortably goes. Look at the shapes left over around it, and choose.", out, notes)
    }

    /// A scene as a thumbnail in three values inside its frame.
    private func small(_ design: SceneSpec, at origin: V2, height: Double) -> [Stroke] {
        let b = StageBuilder(design, quality: .quick), aspect = design.camera.frame.aspect
        let marks = b.masses(spacing: 2.1) + b.contour().strokes.map { var s = $0; s.weight *= 0.8; return s }
        return rectangle(origin, origin + V2(aspect, 1) * height, .contour, weight: 0.55) + marks.compactMap { s in
            var t = s
            t.points = s.points.filter { $0.position.x > 0 && $0.position.y > 0 && $0.position.x < aspect && $0.position.y < 1 }.map { StrokePoint(origin + $0.position * height, $0.pressure) }
            return t.points.count > 1 ? t : nil
        }
    }
}
