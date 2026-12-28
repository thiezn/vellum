import Figure
import Foundation
import Geometry
import SceneCore
import simd

/// What a drawing of a scene is compared with: the outlines by part, the sets of parallel edges, and light against shadow.
public struct Reference: Sendable {
    /// Something that is drawn as one thing: a form, or the head, trunk or a limb of a figure.
    public struct Part: Sendable, Identifiable {
        public var id: Int
        /// As in a sentence: "the tall box", "the figure's left arm".
        public var name: String
        public var formID: Int
        /// Limbs can point the wrong way; whole forms are judged by their edges.
        public var isLimb: Bool
        public var lines: [[V2]]
        public var length: Double { lines.reduce(0) { $0 + $1.pathLength } }
    }
    public struct Edge: Sendable { public var a: V2, b: V2 }
    /// Visible parallel edges of one form.
    public struct Family: Sendable {
        public var partID: Int
        public var axis: Int
        public var vanishing: VanishingPoint
        public var edges: [Edge]
    }

    public let parts: [Part]
    public let families: [Family]
    public let aspect: Double
    public let field: LightField
    /// Whether there is one clear light, so that light and shadow can be told apart.
    public let hasLight: Bool
    /// Outlines of the shadows.
    public let shadows: [[V2]]
    /// The form's own id for every index in `field.form`.
    public let formIDs: [Int]

    public init(_ spec: SceneSpec) {
        let builder = StageBuilder(spec, quality: .quick)
        aspect = spec.camera.frame.aspect
        field = builder.field
        hasLight = spec.keyLight != nil
        shadows = spec.keyLight == nil ? [] : builder.drawing.shadowEdges().map { $0.points.map(\.position) }
        formIDs = builder.scene.forms.map(\.id)
        let strokes = builder.stage(.contour).strokes.filter { [.contour, .crease, .intersection].contains($0.role) && $0.length > 0.004 }
        var parts: [Part] = []
        let names = Self.names(spec)
        for form in spec.forms {
            let own = strokes.filter { $0.formID == form.id }.map { $0.points.map(\.position) }
            guard let s = builder.subjects.first(where: { $0.form.id == form.id }), s.spec.part != .bust else {
                if !own.isEmpty { parts.append(Part(id: parts.count, name: names[form.id] ?? "the form", formID: form.id, isLimb: false, lines: own)) }
                continue
            }
            // Every piece of outline goes to the mass whose picture is nearest.
            var cloud: [(place: V2, region: String)] = []
            for m in s.solids { let r = Self.region(m.mass, s.spec.part); for (i, p) in m.mesh.positions.enumerated() where i % 3 == 0 { if let q = s.plate(p.double) { cloud.append((q, r)) } } }
            var found: [String: [[V2]]] = [:]
            for line in own {
                var run: [V2] = [], now = ""
                for p in line.resampled(spacing: 0.012) {
                    let r = cloud.min { distance_squared($0.place, p) < distance_squared($1.place, p) }?.region ?? "trunk"
                    if r != now { if run.count > 1 { found[now, default: []].append(run) }; run = []; now = r }
                    run.append(p)
                }
                if run.count > 1 { found[now, default: []].append(run) }
            }
            let who = builder.subjects.count > 1 ? (names[form.id] ?? "the figure") : s.spec.part == .body ? "the figure" : "the hand"
            for (r, lines) in found.sorted(by: { $0.key < $1.key }) where lines.reduce(0, { $0 + $1.pathLength }) > 0.05 {
                parts.append(Part(id: parts.count, name: s.spec.part == .body && r.contains(" ") ? "\(who)'s \(r)" : builder.subjects.count > 1 ? "the \(r) of \(who.replacingOccurrences(of: "the ", with: ""))" : "the \(r)", formID: form.id, isLimb: r != "trunk" && r != "palm" && r != "head", lines: lines))
            }
        }
        self.parts = parts

        // Only boxes have edges that are straight and parallel on purpose.
        let boxes = Set(spec.forms.filter { switch $0.shape { case .box, .bevelledBox: $0.cuts.isEmpty; default: false } }.map(\.id))
        families = spec.camera.distortion != 0 ? [] : PerspectiveGuide(spec, forms: boxes).families.compactMap { f in
            guard let part = parts.first(where: { $0.formID == f.formID }) else { return nil }
            let seen = part.lines.flatMap { $0.resampled(spacing: 0.006) }
            let edges = f.edges.compactMap { a, b -> Edge? in
                let n = max(Int(distance(a, b) / 0.01), 2)
                // The longest part of the edge that is in view.
                var best = (from: 0, to: -1), start: Int?
                for i in 0...n + 1 {
                    let p = a + (b - a) * (Double(i) / Double(n)), isSeen = i <= n && seen.contains { distance_squared($0, p) < 0.007 * 0.007 }
                    if isSeen { if start == nil { start = i } } else if let s = start { if i - 1 - s > best.to - best.from { best = (s, i - 1) }; start = nil }
                }
                let e = Edge(a: a + (b - a) * (Double(best.from) / Double(n)), b: a + (b - a) * (Double(max(best.to, best.from)) / Double(n)))
                return distance(e.a, e.b) > 0.07 ? e : nil
            }
            return edges.isEmpty ? nil : Family(partID: part.id, axis: f.axis, vanishing: f.vanishing, edges: edges)
        }
    }

    private static func region(_ mass: String, _ part: FigureSpec.Part) -> String {
        let base = String(mass.prefix { $0 != "." }), side = mass.hasSuffix(".L") ? "left " : mass.hasSuffix(".R") ? "right " : ""
        if part != .body {
            return ["thumb", "index", "middle", "ring", "little"].contains(base) ? (["thumb"].contains(base) ? base : base + " finger") : "palm"
        }
        switch base {
        case "cranium", "face", "jaw", "neck", "head", "skull": return "head"
        case "thigh", "shank", "calf", "foot", "toes", "knee", "heel": return side + "leg"
        case "upperarm", "arm", "forearm", "palm", "fingers", "thumb", "index", "middle", "ring", "little", "hand", "elbow": return side + "arm"
        default: return "trunk"
        }
    }

    /// Names that tell the forms apart: by kind, and when two are alike by where they stand.
    private static func names(_ spec: SceneSpec) -> [Int: String] {
        let p = Projector(spec.camera)
        var out: [Int: String] = [:]
        let groups = Dictionary(grouping: spec.forms) { $0.shape.displayName.lowercased() }
        for (kind, forms) in groups {
            if forms.count == 1 { out[forms[0].id] = "the \(kind)"; continue }
            let row = forms.sorted { (p.project($0.transform.position)?.x ?? 0) < (p.project($1.transform.position)?.x ?? 0) }
            let words = forms.count == 2 ? ["left", "right"] : forms.count == 3 ? ["left", "middle", "right"] : ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth"]
            for (i, f) in row.enumerated() { out[f.id] = i < words.count ? "the \(words[i]) \(kind)" + (forms.count > 3 ? " from the left" : "") : "a \(kind)" }
        }
        return out
    }
}
