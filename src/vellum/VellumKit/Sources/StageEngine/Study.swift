import Foundation
import Geometry
import SceneCore
import simd

/// Which layers of a study to work out.
public struct StudyOptions: Hashable, Sendable {
    public enum Layer: Hashable, Sendable, CaseIterable { case lines, hidden, tone, shadowEdges, crossContours, edges, light, zones, lights }
    public var layers: Set<Layer>
    /// The form that the light rays and the names belong to.
    public var formID: Int?
    /// Coarser light, for scenes that are being changed right now.
    public var isQuick: Bool
    /// Number of groups to sort the picture's values into, or 0.
    public var valueSteps: Int
    /// How tone is built.
    public var hatch = HatchStyle.form
    public init(_ layers: Set<Layer>, formID: Int? = nil, isQuick: Bool = false, valueSteps: Int = 0) {
        self.valueSteps = valueSteps
        self.layers = layers
        self.formID = formID
        self.isQuick = isQuick
    }
}

/// Everything that can be drawn over or instead of the picture. Only the layers asked for are filled.
public struct Study: Sendable {
    public var lines: [Stroke] = []
    public var hidden: [Stroke] = []
    public var tone: [Stroke] = []
    /// White chalk, for toned paper.
    public var lights: [Stroke] = []
    public var shadowEdges: [Stroke] = []
    public var crossContours: [Stroke] = []
    public var edges: [EdgeAnalysis.Run] = []
    public var light: LightGuide?
    public var zones: [LightAnalysis.Mark] = []
    public var values: ValueGroups?

    public init() {}

    public init(_ spec: SceneSpec, _ options: StudyOptions) {
        let wanted = options.layers
        guard !wanted.isEmpty || options.valueSteps > 1 else { return }
        let scene = ResolvedScene(spec, detail: options.isQuick ? 48 : 96), drawing = LineDrawing(scene), key = spec.keyLight
        let needsField = options.valueSteps > 1 || !wanted.isDisjoint(with: [.edges, .tone, .zones, .lights])
        let field = needsField ? LightField(scene, options.isQuick ? .quick : .fine) : nil
        if !wanted.isDisjoint(with: [.lines, .hidden, .edges]) {
            let found = drawing.extractor.outlines() + drawing.extractor.intersections()
            if wanted.contains(.lines) { lines = drawing.visible(found) }
            if wanted.contains(.hidden) { hidden = drawing.hidden(found) }
            if wanted.contains(.edges), let field {
                edges = EdgeAnalysis(field, lines: found.filter(\.isVisible).map(\.points) + drawing.shadowEdges().map { $0.points.map(\.position) }).runs
            }
        }
        if wanted.contains(.shadowEdges) { shadowEdges = drawing.shadowEdges() }
        if wanted.contains(.crossContours) { crossContours = spec.forms.flatMap { drawing.crossContours(of: $0) } }
        if wanted.contains(.light), let key { light = LightGuide(scene, light: key, formID: options.formID) }
        guard let field else { return }
        if options.valueSteps > 1 { values = ValueGroups(field.lightness, count: options.valueSteps) }
        if wanted.contains(.tone) { tone = Hatcher(scene, field).strokes(options.hatch) }
        if wanted.contains(.lights) { lights = Hatcher(scene, field).lights() }
        if wanted.contains(.zones), key != nil, let id = options.formID { zones = LightAnalysis(scene, field, formID: id).marks }
    }
}

extension LineDrawing {
    /// Slices that describe how a form turns: around its axis, and for flat-sided forms parallel to its faces.
    public func crossContours(of form: FormSpec, most: Int = 9) -> [Stroke] {
        let size = form.shape.size
        func slices(_ axis: Int, _ count: Int) -> [TracedLine] {
            (1...count).flatMap { k in
                var at = V3.zero
                at[axis] = (Double(k) / Double(count + 1) - 0.5) * size[axis]
                return extractor.slice(formID: form.id, normal: form.transform.axes[axis], through: form.transform.point(at))
            }
        }
        if form.shape.centreLine(at: 0) != nil {
            // Slices square to the centre line, and the two curves that run along it.
            let rings = (1...7).flatMap { k -> [TracedLine] in
                guard let c = form.shape.centreLine(at: Double(k) / 8) else { return [] }
                return extractor.slice(formID: form.id, normal: form.transform.direction(c.direction), through: form.transform.point(c.place))
            }
            return visible(rings + extractor.slice(formID: form.id, normal: form.transform.axes[2], through: form.transform.position))
        }
        if case .torus(let r, _, let degrees) = form.shape {
            // A ring is sliced across its tube.
            return visible((0..<16).filter { Double($0) * 22.5 < degrees }.flatMap { k -> [TracedLine] in
                let a = (Double(k) * 22.5 - degrees / 2 + 11.25).radians, out = V3(cos(a), 0, -sin(a)), middle = form.transform.point(out * r)
                return extractor.slice(formID: form.id, normal: form.transform.direction(V3(-sin(a), 0, -cos(a))), through: middle).filter { l in
                    guard let m = scene.projector.project(middle), let p = l.points.first else { return true }
                    return distance(m, p) < 0.6 * form.shape.size.x / scene.projector.worldHeight(atDepth: l.depth)
                }
            })
        }
        // As many as keep the gaps about square.
        let across = max(size.x, size.z), rings = Int((size.y / across * 5).rounded()).clamped(min(3, most), most)
        let isTurned = switch form.shape { case .sphere, .ellipsoid, .cylinder, .cone, .torus, .lathe, .bentCylinder: true; default: false }
        let found = slices(1, rings) + (isTurned ? slices(0, 1) + slices(2, 1) : slices(0, 3) + slices(2, 3))
        return visible(found)
    }
}

/// Finds room for name tags near the places they point at.
public enum LabelLayout {
    /// Returns the centre of each tag. All values are in points.
    public static func place(_ anchors: [V2], sizes: [V2], around middle: V2, in lo: V2, _ hi: V2, reach: Double) -> [V2] {
        var placed: [(V2, V2)] = []
        func overlap(_ a: V2, _ sa: V2, _ b: V2, _ sb: V2) -> Double {
            let o = simd_min(a + sa / 2, b + sb / 2) - simd_max(a - sa / 2, b - sb / 2)
            return max(o.x, 0) * max(o.y, 0)
        }
        for (anchor, size) in zip(anchors, sizes) {
            let out = distance(anchor, middle) > 1 ? normalize(anchor - middle) : V2(0, -1)
            var best = (cost: Double.infinity, place: anchor)
            for ring in 1...4 {
                for k in 0..<24 {
                    let a = 2 * Double.pi * Double(k) / 24, d = V2(cos(a), sin(a))
                    let half = abs(d.x) * size.x / 2 + abs(d.y) * size.y / 2
                    let c = simd_clamp(anchor + d * (reach * Double(ring) + half), lo + size / 2, hi - size / 2)
                    // Prefer short leaders that point outwards; never cover another tag or an anchor.
                    var cost = Double(ring) * 8 - dot(d, out) * 12 + distance(c, anchor) * 0.05
                    for (p, s) in placed { cost += overlap(c, size + 10, p, s) }
                    for q in anchors { cost += overlap(c, size, q, V2(14, 14)) * 2 }
                    if cost < best.cost { best = (cost, c) }
                }
            }
            placed.append((best.place, size))
        }
        return placed.map(\.0)
    }
}
