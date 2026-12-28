import Figure
import Foundation
import Geometry
import SceneCore
import simd

/// The steps a drawing can be built from. An exercise lists the ones it teaches, in order.
public enum StageKind: String, Codable, Hashable, Sendable, CaseIterable {
    /// Where everything sits on the sheet: outer envelopes and centre lines.
    case placement
    /// Horizon and convergence.
    case perspective
    /// Basic forms, drawn through as if made of glass.
    case forms
    /// Axes, ellipse axes, centre lines and cross-contours.
    case construction
    /// Division of a face by its diagonals.
    case division
    /// Clean outline.
    case contour
    /// The gaps between forms, seen as shapes.
    case negativeSpace
    /// How a shadow is plotted from light and ground.
    case shadowPlot
    /// Outlines of the shadows with one flat tone.
    case shadowShapes
    /// Large value areas only.
    case masses
    /// One even value per plane of each form.
    case planes
    /// Ends of the straight edges, to connect in one stroke each.
    case points
    /// The square around each circle, in perspective.
    case ellipseBoxes
    /// Long axis and degree of each ellipse.
    case ellipseAxes
    /// Equal distances, found with diagonals.
    case repetition
    /// Where sloping edges vanish.
    case slopes
    /// How the lens bends straight edges.
    case distortion
    /// Hard, firm, soft and lost edges.
    case edges
    /// Names of the zones of light.
    case zones
    /// Which way colour shifts from light to shadow.
    case colours
    /// The sheet's edge and the group inside it.
    case framing
    /// Thirds and diagonals.
    case guides
    /// Where the eye goes first.
    case focus
    /// Visual weight to the left and right.
    case balance
    /// Front, middle and back.
    case depthOrder
    /// Four small designs of the same subject.
    case thumbnails
    /// The same subject on an upright, a square and a wide sheet.
    case formats
    /// Everything from halftone to the darkest accent.
    case fullValue
    /// A figure's line of action, tilts and head units.
    case gesture
    /// A ladder of head lengths beside every figure, with the middle of the body.
    case proportions
    /// Head, ribcage and pelvis.
    case bigMasses
    /// Limbs as cylinders and boxes.
    case limbs
    /// All forms joined into one simple body.
    case connection
    /// Landmarks and the muscles that this pose shows.
    case anatomy
    /// Where a cloth is held and how its folds run.
    case folds

    /// The steps of a figure, a hand or a head, in order.
    public static let figure: [StageKind] = [.gesture, .bigMasses, .limbs, .connection, .contour, .anatomy, .shadowShapes, .fullValue]

    /// Steps that suit any scene, for plates that come from no drill.
    public static func standard(for spec: SceneSpec) -> [StageKind] {
        if spec.forms.contains(where: { if case .cloth = $0.shape { true } else { false } }) { return [.placement, .folds, .contour, .shadowShapes, .fullValue] }
        return spec.forms.contains { if case .figure = $0.shape { true } else { false } } ? figure : [.placement, .forms, .construction, .contour, .shadowShapes, .fullValue]
    }

    /// Whether the step's lines stay on the sheet under the next ones. Studies made beside the drawing do not.
    public var staysOnSheet: Bool {
        switch self {
        case .thumbnails, .formats, .guides, .focus, .balance, .zones, .edges, .colours, .masses, .planes, .negativeSpace, .distortion, .depthOrder, .fullValue: false
        default: true
        }
    }
}

/// Turns a scene into the ordered strokes of a construction.
public struct StageBuilder: Sendable {
    let scene: ResolvedScene
    let drawing: LineDrawing
    let field: LightField
    let spec: SceneSpec
    let scale: Double
    /// The basic forms of each object: a prop is made of several, everything else is its own.
    let parts: [(owner: FormSpec, forms: [FormSpec])]
    let subjects: [Subject]
    let hatch: HatchStyle

    public init(_ spec: SceneSpec, quality: LightField.Quality = .fine, hatch: HatchStyle = .form) {
        self.hatch = hatch
        self.spec = spec
        scene = ResolvedScene(spec)
        drawing = LineDrawing(scene)
        field = LightField(scene, quality)
        scale = FrameSpec.markScale(aspect: spec.camera.frame.aspect)
        subjects = Self.subjects(spec, scene.projector)
        parts = spec.forms.map { f in (f, f.parts) }
    }

    /// All values in the chosen hatching.
    public func fullTone() -> [Stroke] { Hatcher(scene, field, axis: axes).strokes(hatch) }
    /// White chalk for toned paper.
    public func lights() -> [Stroke] { Hatcher(scene, field, axis: axes).lights() }

    /// The lines that build what is in the scene, whatever that is: a figure from its gesture, a box from its edges.
    public func buildingLines() -> [Stroke] {
        let kinds = StageKind.standard(for: spec).filter { [.forms, .construction, .gesture, .bigMasses, .limbs, .folds].contains($0) }
        return kinds.flatMap { stage($0).strokes }
    }

    public func stages(_ kinds: [StageKind]) -> [Stage] { kinds.map(stage) }

    public func stage(_ kind: StageKind) -> Stage {
        switch kind {
        case .placement: Stage(id: kind.rawValue, title: "Placement", note: "Find the outermost points first. Mark the height and width of the whole group, then of each object. Compare sizes before you draw anything inside.", strokes: placement())
        case .perspective: perspective()
        case .forms: Stage(id: kind.rawValue, title: "Basic forms", note: "Draw through each form as if it were glass. The hidden side tells you whether the visible side is right.", strokes: basicForms(), callouts: partNames())
        case .construction: Stage(id: kind.rawValue, title: "Construction", note: "Add centre lines and slices that wrap around each form. They show which way it turns and tilts.", strokes: construction())
        case .division: Stage(id: kind.rawValue, title: "Divide", note: "The diagonals of a face cross at its true middle, also in perspective. An upright through that point halves the face; repeat for quarters.", strokes: division())
        case .contour: subjects.isEmpty ? contour() : figureContour()
        case .gesture: gesture()
        case .folds: folds()
        case .proportions: proportions()
        case .bigMasses: bigMasses()
        case .limbs: limbs()
        case .connection: connection()
        case .anatomy: anatomy()
        case .negativeSpace: Stage(id: kind.rawValue, title: "Negative shapes", note: "Draw the empty shapes between the objects. They have no name, so you see them as they are.", strokes: negativeSpace())
        case .shadowPlot: shadowPlot()
        case .shadowShapes: Stage(id: kind.rawValue, title: "Shadow shapes", note: "Outline the shadows as flat shapes and fill them with one even tone. Form shadow and cast shadow join into one big shape.", strokes: drawing.shadowEdges() + Hatcher(scene, field, axis: axes).flatShadow())
        case .masses: Stage(id: kind.rawValue, title: "Three values", note: "Squint until the detail is gone. Paper for the light, one tone for the middle, a second layer for the dark.", strokes: masses())
        case .planes: planes()
        case .points: points()
        case .ellipseBoxes: ellipseBoxes()
        case .ellipseAxes: ellipseAxes()
        case .repetition: repetition()
        case .slopes: slopes()
        case .distortion: distortion()
        case .edges: edges()
        case .zones: zones()
        case .colours: colours()
        case .framing: framing()
        case .guides: guides()
        case .focus: focus()
        case .balance: balance()
        case .depthOrder: depthOrder()
        case .thumbnails: thumbnails()
        case .formats: formats()
        case .fullValue: Stage(id: kind.rawValue, title: "Full value", note: "Let halftones turn the form into the shadow. Follow the form with your strokes and keep the darkest dark for the core shadow and the contact.", strokes: fullTone())
        }
    }

    func outline(_ forms: [FormSpec]) -> (visible: [Stroke], hidden: [Stroke]) {
        var s = spec
        s.forms = forms
        let d = LineDrawing(ResolvedScene(s, detail: 64)), l = d.extractor.outlines()
        return (d.visible(l), d.hidden(l))
    }

    func points(_ f: FormSpec) -> [V2] {
        guard let r = scene.forms.first(where: { $0.id == f.id }) else { return [] }
        return r.mesh.positions.compactMap { scene.projector.project($0.double) }
    }

    /// A light searching line, a little longer than what it measures.
    func line(_ a: V2, _ b: V2, _ role: StrokeRole, over: Double = 0, strength: Double = 1, id: Int? = nil) -> Stroke {
        let d = distance(a, b) > 1e-9 ? normalize(b - a) * over : .zero
        return Stroke(line: [a - d, b + d].resampled(spacing: 0.02), role: role, strength: strength, taper: 0.55, formID: id)
    }

    // MARK: Steps

    private func placement() -> [Stroke] {
        let over = 0.012 * scale
        func box(_ p: [V2], strength: Double, id: Int?) -> [Stroke] {
            guard let first = p.first else { return [] }
            let lo = p.reduce(first, simd_min), hi = p.reduce(first, simd_max)
            // Height before width: tops and bottoms are the first things to compare.
            return [
                line(V2(lo.x, lo.y), V2(hi.x, lo.y), .envelope, over: over, strength: strength, id: id), line(V2(lo.x, hi.y), V2(hi.x, hi.y), .envelope, over: over, strength: strength, id: id),
                line(V2(lo.x, lo.y), V2(lo.x, hi.y), .envelope, over: over, strength: strength, id: id), line(V2(hi.x, lo.y), V2(hi.x, hi.y), .envelope, over: over, strength: strength, id: id),
            ]
        }
        // Steps are one object, however many boxes they are made of.
        if spec.forms.contains(where: { $0.name.hasPrefix("Step") }) {
            let quad = envelope(convexHull(spec.forms.flatMap(points)))
            return box(spec.forms.flatMap(points), strength: 0.75, id: nil) + zip(quad, quad.dropFirst() + quad.prefix(1)).map { line($0, $1, .envelope, over: over) }
        }
        let each = spec.forms.map { ($0, points($0)) }
        var out = spec.forms.count > 1 ? box(each.flatMap(\.1), strength: 0.75, id: nil) : []
        for (f, p) in each {
            let quad = block(f, p)
            for (a, b) in zip(quad, quad.dropFirst() + quad.prefix(1)) { out.append(line(a, b, .envelope, over: over, id: f.id)) }
            let up = f.transform.axes[1], half = f.shape.size.y * f.transform.scale.y / 2
            if let (a, b) = scene.projector.project(f.transform.position - up * half, f.transform.position + up * half), distance(a, b) > 0.03 * scale {
                out.append(line(a, b, .axis, over: over * 1.5, strength: 0.8, id: f.id))
            }
        }
        return out
    }

    /// Four sides around an object: along its axis for turned forms, otherwise the tightest envelope of the silhouette.
    private func block(_ f: FormSpec, _ p: [V2]) -> [V2] {
        let hull = convexHull(p)
        guard hull.count > 3 else { return hull }
        func rectangle(_ u: V2) -> [V2] {
            let v = V2(-u.y, u.x), a = hull.map { dot($0, u) }, b = hull.map { dot($0, v) }
            return [(a.min()!, b.min()!), (a.max()!, b.min()!), (a.max()!, b.max()!), (a.min()!, b.max()!)].map { u * $0.0 + v * $0.1 }
        }
        let isRound = switch f.shape { case .sphere, .ellipsoid, .torus, .cylinder, .lathe: true; case .prop(let k): k != .chair && k != .books; default: false }
        if isRound {
            let up = f.transform.axes[1] * 0.05
            if case .sphere = f.shape { return rectangle(V2(1, 0)) }
            guard let (a, b) = scene.projector.project(f.transform.position - up, f.transform.position + up), distance(a, b) > 1e-4 else { return rectangle(V2(1, 0)) }
            return rectangle(normalize(b - a))
        }
        if case .cone(let r, let top, let h) = f.shape {
            // A triangle, or a triangle without its tip.
            let a = f.transform.axes, c = f.transform.position, s = f.transform.scale
            func ends(_ y: Double, _ radius: Double) -> [V2] { (0..<48).compactMap { k in let t = Double(k) * 7.5.radians; return scene.projector.project(c + a[1] * y * s.y + (a[0] * cos(t) * s.x + a[2] * sin(t) * s.z) * radius) } }
            let base = ends(-h / 2, r), tip = ends(h / 2, top)
            if base.count == 48, tip.count == 48 {
                let m = tip.reduce(.zero, +) / 48, n = base.reduce(.zero, +) / 48
                if distance(m, n) > 0.35 * (base.map { distance($0, n) }.max() ?? 0) {
                    let u = normalize(m - n), v = V2(-u.y, u.x), w0 = base.map { dot($0 - n, v) }, w1 = tip.map { dot($0 - n, v) }
                    let low = (base + tip).map { dot($0 - n, u) }.min()!, high = (base + tip).map { dot($0 - n, u) }.max()!
                    // The sides run past the base ellipse, so carry its width down along them.
                    let grow = low / max(high, 1e-6)
                    func at(_ x: Double, _ y: Double) -> V2 { n + v * x + u * y }
                    let l0 = w0.min()!, l1 = w0.max()!, t0 = w1.min()!, t1 = w1.max()!
                    let corners = [at(l0 + (l0 - t0) * -grow, low), at(l1 + (l1 - t1) * -grow, low), at(t1, high), at(t0, high)]
                    return top > 0 ? corners : Array(corners.prefix(3))
                }
            }
        }
        let quad = envelope(hull), lo = hull.reduce(hull[0], simd_min), hi = hull.reduce(hull[0], simd_max), slack = (hi - lo) * 0.12
        // An envelope with a far corner is harder to judge than a plain box.
        return quad.allSatisfy { ($0 - lo + slack).min() >= 0 && (hi + slack - $0).min() >= 0 } ? quad : rectangle(V2(1, 0))
    }

    private func perspective() -> Stage {
        let guide = PerspectiveGuide(spec, forms: Set(spec.forms.filter(\.hasStraightEdges).map(\.id)))
        let named = guide.namedPoints.filter { $0.point.x > 0.02 && $0.point.x < spec.camera.frame.aspect - 0.02 && $0.point.y > 0.02 && $0.point.y < 0.98 }
        return Stage(id: StageKind.perspective.rawValue, title: "Eye level and convergence", note: "Draw the horizon at your eye level. Edges that are parallel in the room aim at one point; level ones meet on the horizon.",
                     strokes: guide.families.flatMap { f in f.edges.map { line($0.0, $0.1, .primitive, strength: 0.7, id: f.formID) } } + guide.strokes(aspect: spec.camera.frame.aspect), callouts: named.map { Callout(anchor: $0.point, text: $0.name, detail: "All edges in this direction meet here.") })
    }

    private func basicForms() -> [Stroke] {
        // One object at a time, back to front, each drawn through.
        let order = parts.sorted { scene.projector.depth($0.owner.transform.position) > scene.projector.depth($1.owner.transform.position) }
        return order.flatMap { owner, forms in
            forms.flatMap { f -> [Stroke] in
                let o = outline([f])
                return (o.visible.map { s in Stroke(s.points, role: .primitive, formID: owner.id) }) + o.hidden.map { s in Stroke(s.points, role: .hidden, formID: owner.id) }
            }
        }
    }

    private func partNames() -> [Callout] {
        parts.filter { $0.forms.count > 1 }.flatMap { _, forms in
            // One name for equal parts.
            forms.enumerated().filter { i, f in !forms[..<i].contains { $0.name.prefix { $0 != ":" } == f.name.prefix { $0 != ":" } } }.map(\.element).compactMap { f in
                let words = f.name.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return scene.projector.project(f.transform.position).map { Callout(anchor: $0, text: words[0], detail: words.count > 1 ? words[1].prefix(1).uppercased() + words[1].dropFirst() + "." : "") }
            }
        }
    }

    private func construction() -> [Stroke] {
        parts.flatMap { owner, forms -> [Stroke] in
            var s = spec
            s.forms = forms
            let d = LineDrawing(ResolvedScene(s, detail: 64))
            return forms.flatMap { f -> [Stroke] in
                var out: [Stroke] = []
                let c = f.transform.position, axes = f.transform.axes, half = f.shape.size * f.transform.scale / 2
                if f.isTurned, let (a, b) = scene.projector.project(c - axes[1] * half.y * 1.12, c + axes[1] * half.y * 1.12), distance(a, b) > 0.02 * scale {
                    out.append(line(a, b, .axis, id: owner.id))
                }
                // The long axis of each end ellipse stands square to the form's axis as seen: the usual check.
                if case .cylinder = f.shape { out += endAxes(f, owner.id) } else if case .cone = f.shape { out += endAxes(f, owner.id) }
                return out + d.crossContours(of: f, most: forms.count > 1 ? 3 : 9).map { var t = $0; t.formID = owner.id; return t }
            }
        }
    }

    func endAxes(_ f: FormSpec, _ id: Int) -> [Stroke] {
        let radii: (Double, Double) = switch f.shape {
        case .cylinder(let r, _): (r, r)
        case .cone(let r, let top, _): (r, top)
        default: (0, 0)
        }
        let axes = f.transform.axes, h = f.shape.size.y * f.transform.scale.y / 2
        return [(-h, radii.0), (h, radii.1)].compactMap { y, r in
            guard r > 1e-4, abs(f.transform.scale.x - f.transform.scale.z) < 1e-6 else { return nil }
            let c = f.transform.position + axes[1] * y, rr = r * f.transform.scale.x
            let ring = (0..<72).compactMap { k in scene.projector.project(c + (axes[0] * cos(Double(k) * 5.0.radians) + axes[2] * sin(Double(k) * 5.0.radians)) * rr) }
            guard ring.count == 72, let e = fitEllipse(ring), e.minor > 0.004 * scale else { return nil }
            return line(e.centre - e.direction * e.major, e.centre + e.direction * e.major, .axis, over: 0.01 * scale, strength: 0.8, id: id)
        }
    }

    private func division() -> [Stroke] {
        spec.forms.filter(\.hasStraightEdges).flatMap { f -> [Stroke] in
            let c = f.transform.position, a = f.transform.axes, h = f.shape.size * f.transform.scale / 2
            // The side face that the eye sees most squarely.
            let faces = [(a[0], a[2], h.x, h.z), (-a[0], a[2], h.x, h.z), (a[2], a[0], h.z, h.x), (-a[2], a[0], h.z, h.x)]
            guard let (n, u, out, w) = faces.max(by: { dot($0.0, scene.projector.toEye(from: c + $0.0 * $0.2)) < dot($1.0, scene.projector.toEye(from: c + $1.0 * $1.2)) }) else { return [] }
            func at(_ x: Double, _ y: Double) -> V3 { c + n * out + u * x * w + a[1] * y * h.y }
            func edge(_ p: V3, _ q: V3, _ role: StrokeRole, _ strength: Double = 1) -> Stroke? { scene.projector.project(p, q).map { line($0.0, $0.1, role, strength: strength, id: f.id) } }
            func halve(_ l: Double, _ r: Double, _ depth: Int) -> [Stroke] {
                let m = (l + r) / 2, fade = depth == 2 ? 1.0 : 0.75
                let own = [edge(at(l, -1), at(r, 1), .measure, fade), edge(at(l, 1), at(r, -1), .measure, fade), edge(at(m, -1), at(m, 1), .primitive, fade)].compactMap(\.self)
                return own + (depth > 1 ? halve(l, m, depth - 1) + halve(m, r, depth - 1) : [])
            }
            return [edge(at(-1, 0), at(1, 0), .axis)].compactMap(\.self) + halve(-1, 1, 2)
        }
    }

    func contour() -> Stage {
        let lines = drawing.extractor.outlines() + drawing.extractor.intersections()
        // One object after the other, front to back, long lines first.
        let depth = Dictionary(uniqueKeysWithValues: spec.forms.map { ($0.id, scene.projector.depth($0.transform.position)) })
        let strokes = drawing.visible(lines).sorted { a, b in
            let da = depth[a.formID ?? -1] ?? 0, db = depth[b.formID ?? -1] ?? 0
            return da != db ? da < db : a.length > b.length
        }
        return Stage(id: StageKind.contour.rawValue, title: "Contour", note: "Draw the final line over the construction with the whole arm. Press more in front and on the shadow side, less where a form turns away.", strokes: strokes)
    }

    private func negativeSpace() -> [Stroke] {
        drawing.extractor.outlines().filter { l in
            guard l.isVisible, l.kind == .contour, l.points.count > 2 else { return false }
            // Keep lines with nothing but ground or backdrop on one side.
            let m = l.points.count / 2, d = l.points[m] - l.points[m - 1], n = normalize(V2(-d.y, d.x)) * 0.008 * scale
            return [n, -n].contains { o in
                guard let i = field.index(at: l.points[m] + o) else { return false }
                return field.form[i] < 0 || scene.forms[Int(field.form[i])].id == ResolvedScene.groundID
            }
        }.map { Stroke(line: $0.points, role: .contour, weight: 0.8, taper: 0.1, formID: $0.formID) } + ground()
    }

    /// Tone on everything that is not an object, near the group.
    private func ground() -> [Stroke] {
        let all = spec.forms.flatMap(points)
        guard let first = all.first else { return [] }
        let pad = V2(0.07, 0.07) * scale, lo = all.reduce(first, simd_min) - pad, hi = all.reduce(first, simd_max) + pad
        let step = 0.011 * scale
        var out: [Stroke] = [], c = lo.x - (hi.y - lo.y)
        // Parallel slanted lines, broken where an object starts.
        while c < hi.x {
            var run: [V2] = []
            func flush() { if run.count > 2 { out.append(Stroke(line: run.resampled(spacing: 0.01), role: .hatch, strength: 0.75, taper: 0.4)) }; run = [] }
            for k in 0...Int((hi.y - lo.y) / 0.003) {
                let y = hi.y - Double(k) * 0.003, p = V2(c + (hi.y - y), y)
                let isEmpty = p.x > lo.x && p.x < hi.x && field.index(at: p).map { field.form[$0] < 0 || scene.forms[Int(field.form[$0])].id == ResolvedScene.groundID } ?? false
                if isEmpty { run.append(p) } else { flush() }
            }
            flush()
            c += step
        }
        return out
    }

    private func shadowPlot() -> Stage {
        guard let key = spec.keyLight else { return Stage(id: StageKind.shadowPlot.rawValue, title: "Plot the shadow", note: "There is no light to plot a shadow from.", strokes: []) }
        let aspect = spec.camera.frame.aspect, margin = V2(0.05, 0.05)
        var out: [Stroke] = []
        for f in spec.forms {
            // With several forms, the tip of each shadow is enough.
            for r in LightGuide(scene, light: key, formID: f.id).rays.prefix(spec.forms.count > 2 ? 1 : 3) {
                if let p = r.plan, let (a, b) = clip(p.0, p.1, -margin, V2(aspect, 1) + margin) { out.append(line(a, b, .measure, strength: 1.2, id: f.id)) }
                if let (a, b) = clip(r.line.0, r.line.1, -margin, V2(aspect, 1) + margin) { out.append(line(a, b, .convergence, strength: 1.4, id: f.id)) }
            }
        }
        return Stage(id: StageKind.shadowPlot.rawValue, title: "Plot the shadow",
                     note: key.isSun ? "The sun is so far away that its rays are parallel. Draw the ray's direction and, on the ground, the direction straight below it. Where the two cross, the shadow ends." : "Draw a line from the lamp past each corner, and one on the ground from the point below the lamp. Where the two cross, the shadow of that corner lies.",
                     strokes: out + drawing.shadowEdges())
    }

    func masses(spacing k: Double = 1) -> [Stroke] {
        // Ground and backdrop in the light are one shape: a lamp's slow falloff is not a border.
        let open = field.form.indices.filter { (field.form[$0] < 0 || scene.forms[Int(field.form[$0])].id == ResolvedScene.groundID) && field.visibility[$0] > 0.5 }
        let typical = open.isEmpty ? 0 : open.map { field.lightness[$0] }.sorted()[open.count / 2]
        // Light ground is the paper itself.
        let one = typical > 60 ? max(typical, field.lightness.max() ?? 0) : typical
        var even = field.lightness
        for i in open { even[i] = one }
        let groups = ValueGroups(even, count: 3)
        guard groups.values.count > 1 else { return [] }
        let h = Hatcher(scene, field, axis: axes), top = groups.values[groups.values.count - 1]
        return h.flat(spacing: 0.0085 * k, turn: 0, only: { groups.value(of: Double(even[$0])) < top }) { _ in true } + (groups.values.count > 2 ? h.flat(spacing: 0.0075 * k, turn: 42, only: { groups.value(of: Double(even[$0])) == groups.values[0] }) { _ in true } : [])
    }

    // MARK: Directions for hatching

    /// Lines wrap around the nearest basic form of an object, so that a handle is hatched as a handle.
    var axes: @Sendable (Int, F3) -> F3 {
        let byForm: [[(centre: F3, axis: F3, size: Float)]] = scene.forms.map { r in
            guard let f = r.spec else { return [] }
            if case .figure(let s) = f.shape {
                return s.solids().filter { !["breast", "buttock", "yoke"].contains($0.mass.split(separator: ".")[0]) }.flatMap { m -> [(centre: F3, axis: F3, size: Float)] in
                    let a = m.rings[0].centre, b = m.rings[m.rings.count - 1].centre, axis = f.transform.direction(m.kind == .ball ? cross(m.rings[0].v, m.rings[0].u) : b - a)
                    let size = Float(m.rings.map { length($0.u) }.max() ?? 0.05)
                    guard length(axis) > 1e-9 else { return [] }
                    // Several points along a long form, so that nearness follows its whole length.
                    return (0...4).map { k in (f.transform.point(a + (b - a) * Double(k) / 4).float, normalize(axis).float, size) }
                }
            }
            return f.parts.map { ($0.transform.position.float, $0.transform.axes[1].float, Float(($0.shape.size * $0.transform.scale).max() / 2)) }
        }
        let isFigure = scene.forms.map { if case .figure = $0.spec?.shape { true } else { false } }
        return { i, p in
            guard let best = byForm[i].min(by: { distance($0.centre, p) / $0.size < distance($1.centre, p) / $1.size }) else { return F3(0, 1, 0) }
            guard isFigure[i] else { return best.axis }
            // On a body one form runs into the next, so the direction turns gradually.
            var sum = F3.zero
            for q in byForm[i] {
                let d = max(distance(q.centre, p) / q.size, 0.2), w = 1 / (d * d * d * d * d * d)
                sum += (dot(q.axis, best.axis) < 0 ? -q.axis : q.axis) * w
            }
            return length(sum) > 1e-6 ? normalize(sum) : best.axis
        }
    }
}

extension FormSpec {
    /// Basic forms in world space. Everything that is not a prop is its own basic form.
    public var parts: [FormSpec] {
        guard case .prop(let kind) = shape else { return [self] }
        return kind.primitives.map { p in
            var q = p
            q.transform.position = transform.point(p.transform.position)
            q.transform.quaternion = transform.quaternion * p.transform.quaternion
            q.transform.scale = p.transform.scale * transform.scale
            q.material = material
            return q
        }
    }

    public var isTurned: Bool { switch shape { case .cylinder, .cone, .lathe, .sphere, .ellipsoid: true; default: false } }
    public var hasStraightEdges: Bool { switch shape { case .box, .bevelledBox, .wedge: true; case .prop(let k): k == .books || k == .chair; default: false } }
}

// MARK: - Flat geometry

/// Corners of the smallest convex outline, counter-clockwise in a y-up sense.
public func convexHull(_ points: [V2]) -> [V2] {
    let p = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
    guard p.count > 2 else { return p }
    func half(_ s: [V2]) -> [V2] {
        var h: [V2] = []
        for q in s {
            while h.count > 1, cross2(h[h.count - 1] - h[h.count - 2], q - h[h.count - 2]) <= 0 { h.removeLast() }
            h.append(q)
        }
        return Array(h.dropLast())
    }
    return half(p) + half(p.reversed())
}

/// The smallest four-sided envelope with sides along the hull: grow the hull's least useful sides away.
func envelope(_ hull: [V2]) -> [V2] {
    var h = hull
    while h.count > 4 {
        var best: (cost: Double, side: Int, corner: V2)?
        for i in h.indices {
            // Drop side i..i+1 by extending its neighbours until they meet.
            let n = h.count, a = h[(i + n - 1) % n], b = h[i], c = h[(i + 1) % n], d = h[(i + 2) % n]
            let u = b - a, v = c - d, den = cross2(u, v)
            guard abs(den) > 1e-12 else { continue }
            let t = cross2(c - b, v) / den, q = b + u * t
            guard t > 0, dot(q - c, v) > 0 else { continue }
            let area = abs(cross2(c - b, q - b)) / 2
            if area < best?.cost ?? .infinity { best = (area, i, q) }
        }
        guard let best else { break }
        let j = (best.side + 1) % h.count
        h[best.side] = best.corner
        h.remove(at: j)
    }
    return h
}

/// The ellipse through evenly traced points, by its second moments around the ellipse's own centre.
func fitEllipse(_ p: [V2]) -> (centre: V2, direction: V2, major: Double, minor: Double)? {
    // In perspective the ellipse's centre is not the circle's centre, so weigh by area.
    var area = 0.0, c = V2.zero
    for (a, b) in zip(p, p.dropFirst() + p.prefix(1)) { let k = cross2(a, b); area += k; c += (a + b) * k }
    guard abs(area) > 1e-12 else { return nil }
    c /= 3 * area
    var xx = 0.0, xy = 0.0, yy = 0.0
    for (a0, b0) in zip(p, p.dropFirst() + p.prefix(1)) {
        let a = a0 - c, b = b0 - c, k = cross2(a, b)
        xx += (a.x * a.x + a.x * b.x + b.x * b.x) * k
        yy += (a.y * a.y + a.y * b.y + b.y * b.y) * k
        xy += (a.x * b.y + 2 * a.x * a.y + 2 * b.x * b.y + b.x * a.y) * k / 2
    }
    // For a full ellipse the second moment over the area is a quarter of the squared half axis.
    let f = 4 / (6 * area)
    (xx, xy, yy) = (xx * f, xy * f, yy * f)
    let mean = (xx + yy) / 2, r = (((xx - yy) / 2) * ((xx - yy) / 2) + xy * xy).squareRoot()
    let angle = atan2(2 * xy, xx - yy) / 2
    return (c, V2(cos(angle), sin(angle)), max(mean + r, 0).squareRoot(), max(mean - r, 0).squareRoot())
}
