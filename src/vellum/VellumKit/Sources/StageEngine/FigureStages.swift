import Figure
import Foundation
import Geometry
import SceneCore
import simd

/// The steps of a figure, a hand or a head. All come from the same posed 3D body and the same frozen camera.
extension StageBuilder {
    /// A figure in the scene with what the steps need to know about it.
    struct Subject {
        let form: FormSpec
        let spec: FigureSpec
        let figure: ResolvedFigure
        let solids: [Solid]
        let projector: Projector

        func world(_ p: V3) -> V3 { form.transform.point(p) }
        func plate(_ p: V3) -> V2? { projector.project(world(p)) }
        func joint(_ bone: String) -> V2? { plate(figure.segment(bone).origin) }
        let cuts: [CutPlane]
        /// Whether a place on the skin is part of what is drawn.
        func has(_ p: V3) -> Bool { cuts.allSatisfy { dot($0.normal, p) < $0.offset } }
        func solid(_ id: String) -> Solid? { solids.first { $0.id == id } }
    }

    static func subjects(_ spec: SceneSpec, _ projector: Projector) -> [Subject] {
        spec.forms.compactMap { f in
            guard case .figure(let s) = f.shape else { return nil }
            let r = ResolvedFigure(s)
            return Subject(form: f, spec: s, figure: r, solids: r.solids(), projector: projector, cuts: r.cuts)
        }
    }

    // MARK: 1. Gesture

    func gesture() -> Stage {
        var strokes: [Stroke] = [], callouts: [Callout] = []
        var note = "One long line first, then the tilts, then the limbs. Take less than a minute: this step is about the whole pose, not about parts."
        for s in subjects {
            switch s.spec.part {
            case .body:
                bodyGesture(s, &strokes, &callouts)
            case .hand(let side):
                handGesture(s, side, &strokes, &callouts)
                note = "Draw one line from the forearm through the middle finger. Then the arcs: the knuckles lie on one curve, the fingertips on another."
            case .bust:
                headGesture(s, &strokes, &callouts)
                note = "Start with the tilt: the centre line of the face and the brow line, as curves around an egg. The features will follow these two lines."
            }
        }
        return Stage(id: StageKind.gesture.rawValue, title: "Gesture", note: note, strokes: strokes, callouts: callouts)
    }

    private func curve(_ p: [V2], _ role: StrokeRole = .primitive, weight: Double = 1, strength: Double = 1, id: Int, taper: Double = 0.7) -> Stroke {
        Stroke(line: p.resampled(spacing: 0.008), role: role, weight: weight, strength: strength, taper: taper, formID: id)
    }

    /// One Bézier curve through many points: it keeps the sweep and drops the wobble.
    static func sweep(_ p: [V2], over: Double = 0) -> [V2] {
        guard p.count > 2 else { return p }
        var t = [0.0]
        for (a, b) in zip(p, p.dropFirst()) { t.append(t[t.count - 1] + distance(a, b)) }
        guard let total = t.last, total > 1e-9 else { return p }
        t = t.map { $0 / total }
        let a = p[0], d = p[p.count - 1]
        var m = simd_double2x2(), r1 = V2.zero, r2 = V2.zero
        for (q, t) in zip(p, t) {
            let u = 1 - t, b1 = 3 * u * u * t, b2 = 3 * u * t * t, rest = q - a * (u * u * u) - d * (t * t * t)
            m += simd_double2x2(V2(b1 * b1, b1 * b2), V2(b1 * b2, b2 * b2))
            r1 += rest * b1
            r2 += rest * b2
        }
        m += simd_double2x2(diagonal: V2(1e-4, 1e-4))
        let near = (a + (d - a) / 3) * 1e-4, far = (a + (d - a) * 2 / 3) * 1e-4, inverse = m.inverse
        let x = inverse * V2(r1.x + near.x, r2.x + far.x), y = inverse * V2(r1.y + near.y, r2.y + far.y)
        let b = V2(x.x, y.x), c = V2(x.y, y.y)
        return (0...40).map { k in
            let t = -over + (1 + 2 * over) * Double(k) / 40, u = 1 - t
            return a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t)
        }
    }

    static func isInside(_ p: V2, _ loop: [V2]) -> Bool {
        var inside = false
        for i in loop.indices {
            let a = loop[i], b = loop[(i + 1) % loop.count]
            if (a.y > p.y) != (b.y > p.y), p.x < a.x + (b.x - a.x) * (p.y - a.y) / (b.y - a.y) { inside.toggle() }
        }
        return inside
    }

    /// The gentlest arc from the first point to the last: one bend, no S.
    static func arc(_ p: [V2], over: Double = 0) -> [V2] {
        guard p.count > 2 else { return p }
        let a = p[0], d = p[p.count - 1], total = p.pathLength
        var walked = 0.0, sum = V2.zero, weight = 0.0
        for i in 1..<(p.count - 1) {
            walked += distance(p[i - 1], p[i])
            let t = walked / total, u = 1 - t, b = 2 * u * t
            sum += (p[i] - a * (u * u) - d * (t * t)) * b
            weight += b * b
        }
        let c = sum / max(weight, 1e-9)
        return (0...24).map { k in let t = -over + (1 + 2 * over) * Double(k) / 24, u = 1 - t; return a * (u * u) + c * (2 * u * t) + d * (t * t) }
    }

    private func headOval(_ s: Subject) -> [V2] {
        let p = ["cranium", "jaw"].compactMap { s.solid($0) }.flatMap { $0.mesh.positions }.compactMap { s.plate($0.double) }
        let hull = convexHull(p)
        guard hull.count > 3 else { return [] }
        let loop = (hull + [hull[0]]).resampled(spacing: 0.006 * max(0.3, (hull.map(\.y).max()! - hull.map(\.y).min()!) * 3))
        return loop.smoothed(passes: s.spec.part == .bust ? 60 : 30, closed: true)
    }

    private func bodyGesture(_ s: Subject, _ out: inout [Stroke], _ names: inout [Callout]) {
        let id = s.form.id, over = 0.012 * scale
        func j(_ b: String) -> V2? { s.joint(b) }
        guard let crown = s.solid("cranium").flatMap({ s.plate($0.rings[0].centre) }), let neck = j("neck01"), let ribs = s.solid("ribcage").flatMap({ s.plate($0.centre) }), let waist = j("spine04"), let pelvis = j("root") else { return }
        // The line of action runs from the head through the trunk into the leg that carries it on: the straighter one.
        let legs = Side.allCases.map { side -> (bend: Double, points: [V2]) in
            let n = "." + side.rawValue
            return (s.spec.pose[.knee, side].bend + max(0, s.spec.pose[.hip, side].bend - 20), ["upperleg01", "lowerleg01", "foot"].compactMap { j($0 + n) })
        }
        let leg = legs.min { $0.bend < $1.bend }!
        let action = Self.sweep([crown, neck, ribs, waist, pelvis] + (leg.bend < 55 ? Array(leg.points.dropFirst()) : []), over: 0.04)
        out.append(curve(action, .contour, weight: 0.75, strength: 0.8, id: id))
        if action.count > 12 { names.append(Callout(anchor: action[action.count * 3 / 10], text: "Line of action", detail: "One sweep through the whole pose. Exaggerate it slightly.")) }

        let oval = headOval(s)
        if oval.count > 2 { out.append(curve(oval, id: id, taper: 0.2)) }

        for (bone, name, detail, reach) in [("upperarm01", "Shoulders", "Their tilt against the hips gives the pose its life.", 0.12), ("upperleg01", "Hips", "The hip drops on the side of the leg that is at rest.", 0.3)] {
            guard let l = j(bone + ".L"), let r = j(bone + ".R") else { continue }
            let d = (r - l) * reach
            out.append(line(l - d, r + d, .axis, over: over, strength: 1.5, id: id))
            names.append(Callout(anchor: r + d, text: name, detail: detail))
        }
        for side in Side.allCases {
            let n = "." + side.rawValue
            // Limbs bend at the joints but flow in between.
            func limb(_ bones: [String]) {
                let p = bones.compactMap { j($0 + n) }
                guard p.count == bones.count else { return }
                out.append(curve(p.resampled(spacing: 0.006).smoothed(passes: 30), id: id))
            }
            limb(["shoulder01", "upperarm01", "lowerarm01", "wrist", "finger3-1", "finger3-3"])
            limb(["upperleg01", "lowerleg01", "foot", "toe3-1"])
        }
        headUnits(s, &out, &names)
    }

    /// Head lengths along the figure, measured in the picture with the pencil at arm's length.
    func headUnits(_ s: Subject, _ out: inout [Stroke], _ names: inout [Callout]) {
        let all = points(s.form)
        guard let first = all.first, let crown = AnatomyMap.shared.marks.first(where: { $0.id == "crown" }), let chin = AnatomyMap.shared.marks.first(where: { $0.id == "chin" }) else { return }
        guard let a = s.plate(crown.point.on(s.figure.vertices).double), let b = s.plate(chin.point.on(s.figure.vertices).double) else { return }
        let head = distance(a, b), box = all.reduce(first, simd_min), hi = all.reduce(first, simd_max), aspect = spec.camera.frame.aspect
        var lo = box
        // A head that tips towards or away from the eye looks short and is no unit for the rest.
        let from = s.form.transform.point(crown.point.on(s.figure.vertices).double), to = s.form.transform.point(chin.point.on(s.figure.vertices).double), p = Projector(spec.camera)
        guard head > 0.02, head > 0.86 * distance(from, to) / p.worldHeight(atDepth: max(p.depth((from + to) / 2), 0.1)) else { return }
        // A figure is measured from the crown, not from a raised hand.
        if min(a.y, b.y) - box.y > head * 0.35 { lo.y = min(a.y, b.y) }
        let count = (hi.y - lo.y) / head, id = s.form.id, wide = (hi.x - lo.x) > (hi.y - lo.y) * 1.2
        // Foreshortened heads give no useful unit.
        guard count < 12, count > 1.5 else { return }
        if wide {
            let y = min(hi.y + 0.035 * scale, 0.975), n = (hi.x - lo.x) / head
            out.append(line(V2(lo.x, y), V2(hi.x, y), .measure, id: id))
            for k in 0...Int(n + 0.05) { let x = lo.x + Double(k) * head; out.append(line(V2(x, y - 0.007 * scale), V2(x, y + 0.007 * scale), .measure, strength: 1.4, id: id)) }
            names.append(Callout(anchor: V2(lo.x + head * 1.5, y), text: Self.heads(n) + " wide", detail: "Measured in the picture, not on the body. Lying and foreshortened poses need it most."))
        } else {
            let x = hi.x + 0.05 * scale < aspect - 0.02 ? hi.x + 0.03 * scale : lo.x - 0.03 * scale
            out.append(line(V2(x, lo.y), V2(x, hi.y), .measure, id: id))
            for k in 0...Int(count + 0.05) { let y = lo.y + Double(k) * head; out.append(line(V2(x - 0.007 * scale, y), V2(x + 0.007 * scale, y), .measure, strength: 1.4, id: id)) }
            names.append(Callout(anchor: V2(x, lo.y + head * 0.5), text: Self.heads(count) + " high", detail: "One mark is one head, crown to chin, as it appears in this picture. Compare every length with it."))
        }
    }

    static func heads(_ n: Double) -> String {
        let q = Int((n * 4).rounded()), part = ["", "¼", "½", "¾"][q % 4]
        return "\(q / 4)\(part) heads"
    }

    private func handGesture(_ s: Subject, _ side: Side, _ out: inout [Stroke], _ names: inout [Callout]) {
        let id = s.form.id, n = "." + side.rawValue
        func tip(_ f: Int) -> V2? { s.solids.first { $0.id == ["thumb", "index", "middle", "ring", "little"][f - 1] + n + ".3" }.flatMap { s.plate($0.rings[1].centre) } }
        guard let elbow = s.joint("lowerarm01" + n), let wrist = s.joint("wrist" + n), let knuckle = s.joint("finger3-1" + n) else { return }
        let start = wrist + (elbow - wrist) * 0.4
        // The sweep ends where the finger folds back.
        let closed = max(s.spec.pose[.middle1, side].bend, s.spec.pose[.middle2, side].bend)
        let main = [start, wrist, knuckle] + ["finger3-2", "finger3-3"].prefix(closed > 75 ? 0 : closed > 45 ? 1 : 2).compactMap { s.joint($0 + n) } + [closed > 45 ? nil : tip(3)].compactMap(\.self)
        let action = Self.sweep(main)
        out.append(curve(action, .contour, weight: 0.75, strength: 0.8, id: id))
        names.append(Callout(anchor: action[action.count / 4], text: "Main line", detail: "Forearm, palm and middle finger as one sweep."))
        for f in [1, 2, 4, 5] {
            let p = [wrist] + (f == 1 ? [] : [s.joint("finger\(f)-1" + n)].compactMap(\.self)) + (1...3).compactMap { s.joint("finger\(f)-\($0)" + n) } + [tip(f)].compactMap(\.self)
            out.append(curve(p.resampled(spacing: 0.006).smoothed(passes: 20), id: id))
        }
        for (k, name) in [(1, "Knuckles"), (4, "Fingertips")] {
            let p = (2...5).compactMap { f in k == 4 ? tip(f) : s.joint("finger\(f)-\(k)" + n) }
            guard p.count == 4 else { continue }
            let arc = Self.arc(p, over: 0.06)
            out.append(curve(arc, .axis, strength: 1.5, id: id))
            names.append(Callout(anchor: arc[arc.count - 1], text: name, detail: k == 1 ? "A curved row, never a straight one." : "A stray finger shows up against this curve."))
        }
    }

    private func headGesture(_ s: Subject, _ out: inout [Stroke], _ names: inout [Callout]) {
        let id = s.form.id, oval = headOval(s)
        if oval.count > 2 { out.append(curve(oval, .contour, weight: 0.7, strength: 0.75, id: id, taper: 0.2)) }
        // The two guide lines run over the surface, so they bend with the head.
        for l in faceGuides(s, ["centre", "brow"]) { out.append(contentsOf: l.strokes.map { var t = $0; t.strength = 1.6; return t }); if let c = l.callout { names.append(c) } }
        if let base = s.joint("neck01"), let top = s.joint("head") { out.append(line(top + (base - top) * 0.15, base + (base - top) * 0.6, .primitive, over: 0.01, id: id)) }
        if let l = s.joint("upperarm01.L"), let r = s.joint("upperarm01.R") {
            out.append(line(l, r, .axis, over: 0.02 * scale, strength: 1.4, id: id))
            names.append(Callout(anchor: r, text: "Shoulders", detail: "The head rarely tilts the same way as the shoulders."))
        }
    }

    // MARK: 2. Big masses

    /// Draws construction forms. Each is drawn through as if it stood alone, or all are put together so that near ones cover far ones.
    private func drawn(_ s: Subject, _ solids: [Solid], through: Bool, hidden: Double = 1) -> [Stroke] {
        func form(_ i: Int, _ m: Solid) -> FormSpec { FormSpec(id: 1000 + i, name: m.id, shape: .mass(s.spec, m.id), transform: s.form.transform) }
        let order = solids.sorted { s.projector.depth(s.world($0.centre)) > s.projector.depth(s.world($1.centre)) }
        var out: [Stroke] = []
        if through {
            for (i, m) in order.enumerated() {
                let o = outline([form(i, m)])
                out += o.visible.map { Stroke($0.points, role: .primitive, weight: 1.15, formID: s.form.id) } + o.hidden.map { var t = $0; t.formID = s.form.id; t.strength = hidden; return t }
            }
        } else {
            let o = outline(order.enumerated().map(form))
            out += o.visible.map { Stroke($0.points, role: .primitive, weight: 1.15, formID: s.form.id) } + o.hidden.map { var t = $0; t.formID = s.form.id; t.strength = hidden; return t }
        }
        return out
    }

    /// Construction forms put together, ready to be sliced.
    private struct Slicer {
        let drawing: LineDrawing
        let ids: [String: Int]
        let formID: Int, transform: Transform
        init(_ spec: SceneSpec, _ s: Subject, _ solids: [Solid]) {
            var scene = spec
            scene.forms = solids.enumerated().map { FormSpec(id: 1000 + $0, name: $1.id, shape: .mass(s.spec, $1.id), transform: s.form.transform) }
            drawing = LineDrawing(ResolvedScene(scene, detail: 64))
            ids = Dictionary(uniqueKeysWithValues: solids.enumerated().map { ($1.id, 1000 + $0) })
            formID = s.form.id
            transform = s.form.transform
        }
        /// Where planes cut through one form, on the side that is seen.
        func cuts(_ m: Solid, _ planes: [(normal: V3, through: V3)], keep: (V3) -> Bool = { _ in true }) -> [Stroke] {
            guard let id = ids[m.id] else { return [] }
            return planes.flatMap { p in drawing.visible(drawing.extractor.slice(formID: id, normal: transform.direction(p.normal), through: transform.point(p.through)).filter { keep($0.normal) }) }.map { var t = $0; t.formID = formID; return t }
        }
    }

    func bigMasses() -> Stage {
        var strokes: [Stroke] = [], callouts: [Callout] = []
        var note = "Three solid masses: head, ribcage and pelvis. They do not bend. Draw through each one, and give each a centre line that shows where it faces."
        for s in subjects {
            let names: [String]
            switch s.spec.part {
            case .body: names = ["pelvis", "ribcage", "jaw", "cranium"]
            case .hand(let side):
                names = ["forearm", "palm", "thumb"].map { $0 + "." + side.rawValue }
                note = "The palm is a wedge: thicker at the wrist, thinner at the knuckles. The thumb starts low on its side, from a mass of its own."
            case .bust:
                names = ["ribcage", "neck", "jaw", "cranium"]
                note = "A ball with its sides sliced off, and the jaw as a wedge below it. The neck is a cylinder that leans forward into the head."
            }
            let own = s.solids.filter { m in names.contains(m.mass) && !(m.mass.hasPrefix("thumb") && m.id.hasSuffix("3")) }
            if s.spec.part == .body {
                // The spine joins the masses: the one line that bends.
                let p = ["head", "neck02", "neck01", "spine01", "spine02", "spine03", "spine04", "root"].compactMap { s.joint($0) }
                strokes.append(curve(p.resampled(spacing: 0.006).smoothed(passes: 12), .axis, strength: 1.6, id: s.form.id))
            }
            strokes += drawn(s, own, through: true)
            for m in own {
                let base = String(m.mass.split(separator: ".")[0])
                // The name points at the part that is drawn, also when most of it is cut away.
                let ends = [m.rings[0].centre, m.rings[m.rings.count - 1].centre], inside = (0...8).map { mix(ends[0], ends[1], t: Double($0) / 8) }.filter(s.has)
                let place = s.has(m.centre) || inside.isEmpty ? m.centre : inside.reduce(.zero, +) / Double(inside.count)
                if let mid = s.plate(place), !(base == "thumb" && !m.id.hasSuffix("1")), let a = Anatomy.shared.mass(base) { callouts.append(Callout(anchor: mid, text: a.name, detail: a.note)) }
                if let bone = ["ribcage": "spine01", "pelvis": "root"][base] {
                    let alone = Slicer(spec, s, [m])
                    // Centre lines in front and at the back, whichever is seen.
                    let g = s.figure.segment(bone)
                    strokes += alone.cuts(m, [(g.axes.act(.xAxis), g.point(.zero))])
                    if base == "ribcage" { strokes += alone.cuts(m, [(m.axis, m.rings[7].centre)]) }
                }
            }
            if s.spec.part != .hand(.left), s.spec.part != .hand(.right) { strokes += faceGuides(s, ["centre", "brow"]).flatMap(\.strokes) }
        }
        return Stage(id: StageKind.bigMasses.rawValue, title: "Big masses", note: note, strokes: strokes, callouts: callouts)
    }

    /// Guide lines over the face: the middle, and the heights that divide it into thirds.
    private func faceGuides(_ s: Subject, _ which: [String]) -> [(strokes: [Stroke], callout: Callout?)] {
        guard let ball = s.solid("cranium"), let jaw = s.solid("jaw") else { return [] }
        let head = s.figure.segment("head"), skin = s.figure.vertices, face = Slicer(spec, s, [ball, jaw])
        func mark(_ id: String) -> V3? { AnatomyMap.shared.marks.first { $0.id == id }?.point.on(skin).double }
        func isFront(_ n: V3) -> Bool { dot(n, s.form.transform.direction(head.axes.act(.zAxis))) > -0.1 }
        return which.compactMap { id in
            var out: [Stroke] = [], callout: Callout?
            if id == "centre" {
                let x = head.axes.act(.xAxis)
                out = face.cuts(ball, [(x, ball.rings[0].centre)], keep: isFront) + face.cuts(jaw, [(x, ball.rings[0].centre)], keep: isFront).filter { $0.length > 0.03 }
                if let p = mark("nosebase").flatMap(s.plate) { callout = Callout(anchor: p, text: "Centre line", detail: "It curves with the head. In a turned head it moves towards the far side.") }
            } else if let p = mark(id) {
                let up = head.axes.act(.yAxis)
                out = face.cuts(ball, [(up, p)]) + face.cuts(jaw, [(up, p)], keep: isFront)
                let names = ["brow": ("Brow line", "Wraps around the ball and ends at the top of the ear."), "hairline": ("Hairline", "One third above the brow."), "nosebase": ("Base of the nose", "One third below the brow, level with the bottom of the ear."), "chin": ("Chin", "One more third down."), "eye": ("Eye line", "Halfway between crown and chin.")]
                if let n = names[id], let q = s.plate(p) { callout = Callout(anchor: q, text: n.0, detail: n.1) }
            }
            return (out, callout)
        }
    }

    // MARK: 3. Limbs, or the parts of a hand and a head

    func limbs() -> Stage {
        var strokes: [Stroke] = [], callouts: [Callout] = []
        var title = "Limbs", note = "Tapered cylinders for arms and legs, boxes for hands and feet. The ellipses across them show which way each one points: rounder means more towards you."
        for s in subjects {
            let fixed = ["cranium", "jaw", "ribcage", "pelvis"]
            func base(_ m: Solid) -> String { String(m.mass.split(separator: ".")[0]) }
            switch s.spec.part {
            case .bust:
                title = "Face guides"
                note = "Hairline to brow, brow to nose, nose to chin: three equal steps on the centre line. The eyes lie halfway down the whole head."
                strokes += drawn(s, s.solids.filter { base($0) == "neck" }, through: false, hidden: 0.7)
                for g in faceGuides(s, ["hairline", "brow", "eye", "nosebase", "chin"]) { strokes += g.strokes; if let c = g.callout { callouts.append(c) } }
            default:
                let isHand = s.spec.part != .body
                if isHand {
                    title = "Fingers"
                    note = "Each finger is three cylinders, each shorter than the one before. Draw the joints as ellipses: they show how much a finger points at you."
                }
                // Soft fillers would clutter this step. They come with the connection.
                let own = s.solids.filter { !["yoke", "buttock", "breast"].contains(base($0)) && (isHand ? !["palm", "forearm"].contains(base($0)) : !fixed.contains(base($0))) }
                strokes += drawn(s, own + (isHand ? s.solids.filter { base($0) == "palm" } : s.solids.filter { fixed.contains(base($0)) }), through: false, hidden: 0.75)
                let slicer = Slicer(spec, s, s.solids.filter { !["yoke", "buttock", "breast"].contains(base($0)) })
                for m in own where m.kind == .round && m.rings.count > 1 {
                    let a = m.rings[0].centre, b = m.rings[m.rings.count - 1].centre, long = distance(a, b), wide = m.rings.map { length($0.u) + length($0.v) }.max() ?? 0.1
                    let count = isHand ? 1 : (long / wide * 1.5).rounded().clamped(1, 4)
                    let planes = (1...Int(count)).map { k -> (normal: V3, through: V3) in (m.axis, a + (b - a) * Double(k) / (count + 1)) }
                    strokes += slicer.cuts(m, planes)
                }
                for m in own where !isHand || m.id.hasSuffix("1") {
                    guard let p = s.plate(m.centre), let a = Anatomy.shared.mass(m.mass), !callouts.contains(where: { $0.text == a.name }) else { continue }
                    callouts.append(Callout(anchor: p, text: a.name, detail: a.note))
                }
            }
        }
        return Stage(id: StageKind.limbs.rawValue, title: title, note: note, strokes: strokes, callouts: callouts)
    }

    // MARK: 4. Connection

    func connection() -> Stage {
        var strokes: [Stroke] = []
        for s in subjects {
            var joined = spec
            joined.forms = [FormSpec(id: s.form.id, name: s.form.name, shape: .blendedFigure(s.spec), transform: s.form.transform)]
            let d = LineDrawing(ResolvedScene(joined, detail: 64)), l = d.extractor.outlines().map { var t = $0; if t.points.count > 4 { t.points = t.points.smoothed(passes: 10) }; return t }
            strokes += d.visible(l).filter { $0.length > 0.02 * scale }.map { Stroke($0.points, role: .contour, weight: $0.weight * 0.62, strength: 0.8, formID: s.form.id) }
            strokes += d.hidden(l).filter { $0.length > 0.03 * scale }.map { var t = $0; t.strength = 0.6; return t }
        }
        let isBody = subjects.allSatisfy { $0.spec.part == .body }
        return Stage(id: StageKind.connection.rawValue, title: "Connection", note: isBody ? "Join the forms into one body. Look for what overlaps what: at every joint one form passes in front of the other, and that short line gives depth." : "Join the forms with simple curves. Where two forms meet, let one line pass in front of the other.", strokes: strokes)
    }

    // MARK: 5. Contour

    /// Traces a line on the skin, tested against everything in front of it.
    private func traced(_ s: Subject, _ curve: AnatomyMap.Curve, _ skin: (positions: [F3], normals: [F3])) -> [TracedLine] {
        let t = s.form.transform
        // Skin that a hand or a bust leaves out carries no lines.
        let runs = curve.points.split { !s.has($0.on(skin.positions).double) }
        return runs.flatMap { run in drawing.extractor.surface(run.map { q in (t.point(q.on(skin.positions).double), t.direction(q.on(skin.normals).double)) }, formID: s.form.id) }
    }

    /// Eyes, mouth, nails: how much of them a drawing of this size can hold.
    func features(_ s: Subject) -> [Stroke] {
        let skin = s.figure.surface()
        guard let a = s.joint("head") else { return [] }
        let head = s.solid("cranium").flatMap { m in s.plate(m.centre + m.axis * m.dome.x).map { distance($0, a) } } ?? 0
        let few: Set<String> = ["upperlid", "browhair", "mouthline", "nosetip"]
        return AnatomyMap.shared.curves.filter { c in
            guard c.kind == .feature else { return false }
            if c.id == "nails" { return s.spec.part == .hand(c.side ?? .left) }
            guard s.spec.part == .body || s.spec.part == .bust else { return false }
            return s.spec.part == .bust || few.contains(c.id) || head > 0.16
        }.flatMap { c in
            traced(s, c, skin).filter { $0.isVisible && $0.points.pathLength > 0.004 }.map { l in Stroke(line: s.spec.part == .body && l.points.count > 3 ? Self.arc(l.points) : l.points, role: .crease, weight: c.weight * (s.spec.part == .body ? 0.6 : 1), taper: 0.5, formID: s.form.id) }
        }
    }

    func figureContour() -> Stage {
        let lines = drawing.extractor.outlines() + drawing.extractor.intersections()
        let marks = subjects.flatMap(features), near = marks.flatMap { $0.points.map(\.position) }
        let isBody = subjects.contains { $0.spec.part == .body }
        let heads = isBody ? subjects.compactMap { s -> (V2, Double, [V2])? in s.solid("cranium").flatMap { m in s.plate(m.centre).map { c in
            let head = m.mesh.positions.compactMap { s.plate($0.double) }.map { distance($0, c) }.max() ?? 0
            return (c, head * 1.6, headOval(s).map { c + ($0 - c) * 0.93 })
        } } } : []
        let all = drawing.visible(lines), least = (isBody ? 0.03 : 0.024) * scale
        // Between the legs the skin folds into short dark ticks.
        let forks = subjects.filter { $0.spec.part == .body }.compactMap { s in AnatomyMap.shared.marks.first { $0.id == "pubis" }.flatMap { s.plate($0.point.on(s.figure.vertices).double) } }
        let ends = all.filter { $0.length > least }.flatMap { [$0.points[0].position, $0.points[$0.points.count - 1].position] }
        func closesGap(_ l: Stroke) -> Bool { [l.points[0], l.points[l.points.count - 1]].allSatisfy { p in ends.contains { distance($0, p.position) < 0.008 * scale } } }
        let strokes = all.filter { l in
            // Specks inside the figure are folds of the mesh, not lines that anyone would draw.
            guard l.length > least || (l.length > 0.006 * scale && closesGap(l)) else { return false }
            if l.length < 0.075 * scale, forks.contains(where: { f in l.points.allSatisfy { distance($0.position, f) < 0.055 * scale } }) { return false }
            guard l.length < 0.12, !near.isEmpty else { return true }
            let p = l.points.map(\.position)
            // In a small head the folds of the ear run together to a blot.
            if let h = heads.first(where: { distance($0.0, p[p.count / 2]) < $0.1 }), l.length < h.1 * 0.5, Self.isInside(p[p.count / 2], h.2) { return false }
            // Neither do small loops that the pencil could not leave open.
            let size = p.reduce(p[0], simd_max) - p.reduce(p[0], simd_min)
            if length(size) < 0.03 * scale, l.length > length(size) * 1.7 { return false }
            let doubled = p.filter { q in near.contains { distance($0, q) < 0.007 } }.count
            return Double(doubled) < Double(p.count) * 0.5
        }.sorted { a, b in (a.points.map(\.position.y).min() ?? 0) + (a.length > 0.15 ? 0 : 1) < (b.points.map(\.position.y).min() ?? 0) + (b.length > 0.15 ? 0 : 1) }
        return Stage(id: StageKind.contour.rawValue, title: "Contour", note: "Now draw the real edge over the construction, from one overlap to the next. Press harder where a form is near, where it carries weight and on its shadow side.", strokes: strokes + marks)
    }

    // MARK: 6. Anatomy

    func anatomy() -> Stage {
        var strokes: [Stroke] = [], callouts: [Callout] = []
        for s in subjects {
            let skin = s.figure.surface()
            struct Seen { var name: String, note: String, length: Double, anchor: V2 }
            var seen: [String: Seen] = [:]
            func isWanted(_ mass: String) -> Bool {
                let base = mass.split(separator: ".")[0]
                switch s.spec.part {
                case .body: return !["cranium", "jaw"].contains(base) && !(base == "palm")
                case .hand(let side): return mass.hasSuffix("." + side.rawValue) && ["palm", "forearm"].contains(base)
                case .bust: return ["cranium", "jaw", "neck", "ribcage"].contains(base)
                }
            }
            let shows = s.spec.shape.definition
            for c in AnatomyMap.shared.curves where c.kind == .muscle && isWanted(c.mass) {
                // Fat hides the muscles of the belly first, then those of the limbs. The bony places stay.
                let base = c.mass.split(separator: ".")[0]
                if s.spec.part == .body, shows < (["waist", "ribcage"].contains(base) ? 0.42 : ["shoulder", "upperarm", "thigh"].contains(base) ? 0.25 : 0) { continue }
                for l in traced(s, c, skin) where l.isVisible && l.points.pathLength > 0.015 * scale {
                    let long = l.points.pathLength
                    strokes.append(Stroke(line: l.points, role: .crease, weight: 0.72, strength: 0.45 + 0.6 * shows, taper: 0.75, formID: s.form.id))
                    if long > seen[c.id]?.length ?? 0 { seen[c.id] = Seen(name: c.name, note: c.note, length: long, anchor: l.points[l.points.count / 2]) }
                }
            }
            // Bones that touch the skin: small crosses.
            var marks: [(name: String, note: String, at: V2)] = []
            for m in AnatomyMap.shared.marks where isWanted(m.mass) || (s.spec.part != .hand(.left) && s.spec.part != .hand(.right) && m.id == "chin") {
                guard s.has(m.point.on(skin.positions).double) else { continue }
                let p = s.form.transform.point(m.point.on(skin.positions).double), n = s.form.transform.direction(m.point.on(skin.normals).double)
                guard drawing.extractor.isSeen(p, normal: n), let q = scene.projector.project(p) else { continue }
                let r = 0.0055 * scale
                strokes.append(line(q - V2(r, 0), q + V2(r, 0), .intersection, strength: 0.9, id: s.form.id))
                strokes.append(line(q - V2(0, r), q + V2(0, r), .intersection, strength: 0.9, id: s.form.id))
                if !marks.contains(where: { $0.name == m.name }) { marks.append((m.name, m.note, q)) }
            }
            // More than a dozen names would hide the drawing. The first choice are the bones that a teacher asks for, then
            // the longest muscles, each some way from the others. Every other part tells its name when it is tapped.
            let first = ["Pit of the neck", "Hip point", "Kneecap", "Shoulder point", "Point of the elbow", "Outer ankle", "Knuckle", "Cheekbone", "Corner of the jaw", "Ear", "Chin", "Seventh neck vertebra", "Heel"]
            func rank(_ n: String) -> Int { first.firstIndex(of: n) ?? first.count }
            let all = marks.sorted { rank($0.name) < rank($1.name) }.map { Callout(anchor: $0.at, text: $0.name, detail: $0.note) }, muscles = seen.values.sorted { $0.length > $1.length }.map { Callout(anchor: $0.anchor, text: $0.name, detail: $0.note) }
            var named: [Callout] = []
            for (list, most) in [(all.filter { rank($0.text) < first.count }, 6), (muscles, 12), (all, 12)] {
                for c in list where named.count < most && !named.contains(where: { distance($0.anchor, c.anchor) < 0.05 || $0.text == c.text }) { named.append(c) }
            }
            callouts += named
        }
        let part = subjects.first?.spec.part
        let note = part == .bust ? "Look for the corners where planes meet: temple, cheekbone, jaw. The strap from ear to collarbone shows the turn of the neck."
            : part == .body || part == nil ? "Mark the places where bone lies under the skin: they stay hard in every body. Then add only the muscles that this body and this pose show, with light lines that follow the form."
            : "Bone and tendon on the back of the hand, soft pads on the palm. Mark knuckles and creases lightly."
        return Stage(id: StageKind.anatomy.rawValue, title: "Anatomy", note: note, strokes: strokes, callouts: callouts)
    }
}

/// Answers what part of a figure lies under a point of the picture.
public struct FigureProbe: Sendable {
    public struct Answer: Hashable, Sendable {
        public var title: String
        /// Where it belongs: "Leg, thigh, front of the thigh".
        public var path: String
        public var note: String
    }
    private let projector: Projector
    private let figures: [(form: FormSpec, figure: ResolvedFigure)]
    /// Everything else in the scene, which may stand in front.
    private let others: ResolvedScene

    public init(_ spec: SceneSpec) {
        projector = Projector(spec.camera)
        figures = spec.forms.compactMap { f in if case .figure(let s) = f.shape { (f, ResolvedFigure(s)) } else { nil } }
        var rest = spec
        rest.forms.removeAll { $0.shape.isFigure }
        others = ResolvedScene(rest, detail: 32)
    }

    public func answer(at plate: V2) -> Answer? {
        let r = projector.ray(through: plate), map = AnatomyMap.shared
        var best: (t: Double, quad: Int, item: Int)?
        for (k, item) in figures.enumerated() {
            let t = item.form.transform, o = t.inversePoint(r.origin), d = t.inversePoint(r.origin + r.direction) - o, skin = item.figure.vertices, cuts = item.figure.cuts
            for (i, q) in item.figure.model.quads.enumerated() {
                let a = skin[Int(q[0])].double, c = skin[Int(q[2])].double
                for b in [skin[Int(q[1])].double, skin[Int(q[3])].double] {
                    let e = b - a, f = c - a, p = cross(d, f), det = dot(e, p)
                    guard abs(det) > 1e-14 else { continue }
                    let s = o - a, u = dot(s, p) / det, h = cross(s, e), v = dot(d, h) / det
                    guard u >= 0, v >= 0, u + v <= 1 else { continue }
                    let at = dot(f, h) / det
                    if at > 0, at < best?.t ?? .infinity, cuts.allSatisfy({ dot($0.normal, o + d * at) < $0.offset }) { best = (at, i, k) }
                }
            }
        }
        guard let best else { return nil }
        if let near = others.bvh.closestHit(origin: r.origin.float, direction: r.direction.float), Double(near.distance) < best.t, !others.forms.isEmpty, Int(others.formOfTriangle[near.triangle]) < others.forms.count { return nil }
        let (form, figure) = figures[best.item], at = r.origin + r.direction * best.t, local = form.transform.inversePoint(at).float, skin = figure.vertices
        let mass = map.masses[Int(map.massOfQuad[best.quad])], plane = Int(map.planeOfQuad[best.quad])
        guard let part = Anatomy.shared.parts.first(where: { $0.masses.contains { mass.split(separator: ".")[0] == $0.id } }), let m = Anatomy.shared.mass(mass) else { return nil }
        let where_ = [part.name, m.name] + (plane >= 0 ? [m.planes[plane].name] : [])
        let path = where_.enumerated().map { $0 == 0 ? $1 : $1.prefix(1).lowercased() + $1.dropFirst() }.reduce(into: [String]()) { if $0.last?.lowercased() != $1.lowercased() { $0.append($1) } }.joined(separator: ", ")
        // A landmark or muscle line wins if the finger is close to it.
        let reach = 0.018 * projector.worldHeight(atDepth: projector.depth(at))
        let mark = map.marks.map { ($0, Double(distance($0.point.on(skin), local))) }.min { $0.1 < $1.1 }
        if let mark, mark.1 < reach { return Answer(title: mark.0.name, path: path, note: mark.0.note) }
        let line = map.curves.filter { $0.kind == .muscle }.map { c in (c, Double(c.points.map { distance($0.on(skin), local) }.min() ?? 9)) }.min { $0.1 < $1.1 }
        if let line, line.1 < reach * 1.2 { return Answer(title: line.0.name, path: path, note: line.0.note) }
        return Answer(title: m.name, path: path, note: m.note)
    }
}

/// Head lengths beside standing figures.
extension StageBuilder {
    func proportions() -> Stage {
        var strokes: [Stroke] = [], names: [Callout] = []
        let c = scene.projector, over = 0.01 * scale
        var bodies: [(form: FormSpec, base: V3, heads: Double, head: Double, wide: Double, middle: (String, Double))] = []
        for f in spec.forms {
            switch f.shape {
            case .mannequin(let m):
                let place = m.heads < 4.5 ? "the navel" : m.heads < 6.5 ? "between navel and crotch" : "the crotch"
                bodies.append((f, f.transform.position, m.heads, m.head, m.shoulders * m.head / 2 + m.head * 0.4, (place, m.heads / 2)))
            case .figure(let s) where s.part == .body:
                guard let r = scene.forms.first(where: { $0.id == f.id }) else { continue }
                let m = BodyMeasures.of(s.shape), y = r.mesh.positions.map { Double($0.y) }, lo = y.min() ?? 0, hi = y.max() ?? 0
                // A ladder in the room only makes sense for a body that stands upright.
                guard abs(hi - lo - m.height) < m.height * 0.05 else { subjects.first { $0.form.id == f.id }.map { headUnits($0, &strokes, &names) }; continue }
                bodies.append((f, V3(f.transform.position.x, lo, f.transform.position.z), (hi - lo) / m.head, m.head, m.shoulders * m.head / 2 + m.head * 0.3, ("near the crotch", (hi - lo) / m.head / 2)))
            default: continue
            }
        }
        let right = normalize(V3(c.right.x, 0, c.right.z))
        for b in bodies {
            func at(_ heads: Double, _ side: Double) -> V3 { b.base + V3(0, (b.heads - heads) * b.head, 0) + right * b.wide * side }
            func rung(_ heads: Double, _ from: Double, _ to: Double, _ role: StrokeRole, _ strength: Double) { if let (p, q) = c.project(at(heads, from), at(heads, to)) { strokes.append(line(p, q, role, over: over, strength: strength, id: b.form.id)) } }
            if let (p, q) = c.project(at(0, 1), at(b.heads, 1)) { strokes.append(line(p, q, .measure, id: b.form.id)) }
            for k in 0...Int(b.heads + 0.02) { rung(Double(k), -0.95, 1.1, .envelope, k == 0 ? 1.2 : 0.8) }
            if b.heads.truncatingRemainder(dividingBy: 1) > 0.02 { rung(b.heads, -0.95, 1.1, .envelope, 1.2) }
            rung(b.middle.1, -1.05, 1.15, .axis, 1.8)
            if let p = c.project(at(0.5, 1)) { names.append(Callout(anchor: p, text: Self.heads(b.heads), detail: "\(b.form.name): each rung is one head, crown to chin.")) }
            if bodies.count < 3, let p = c.project(at(b.middle.1, 1.1)) { names.append(Callout(anchor: p, text: "Middle", detail: "Half the height falls at \(b.middle.0).")) }
        }
        return Stage(id: StageKind.proportions.rawValue, title: "Head units", note: "Mark the top and the soles. Halve the height first, then step off heads from the crown down. Place the chin, chest, hips and knees on these rungs before you draw any outline.", strokes: strokes, callouts: names)
    }
}
