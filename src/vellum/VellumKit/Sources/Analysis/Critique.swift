import CoreGraphics
import Foundation
import Geometry
import SceneCore
import StageEngine
import simd

/// One thing measured in a drawing, with what it should be.
public struct Finding: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case convergence, angle, proportion, size, position, lean, values }
    /// A line to show on the drawing, in page units: the page is 1 high.
    public struct Mark: Codable, Hashable, Sendable {
        public enum Role: String, Codable, Sendable { case drawn, right }
        public var points: [V2]
        public var role: Role
        public init(_ points: [V2], _ role: Role) { (self.points, self.role) = (points, role) }
    }

    public var kind: Kind
    /// "the left box", "the figure's left arm".
    public var part: String
    /// In degrees or percent, as `statement` says.
    public var drawn: Double
    public var expected: Double
    /// The error against what a careful hand may miss: below 1 is good, above 1 is worth correcting.
    public var error: Double
    /// 0 to 1.
    public var sureness: Double
    public var title: String
    /// What was measured, in one sentence with its numbers.
    public var statement: String
    /// What to do next time.
    public var advice: String
    public var marks: [Mark]
    public var id: String { "\(kind.rawValue) \(part) \(title)" }
}

/// What can be said about a drawing, and what cannot.
public struct Critique: Codable, Hashable, Sendable {
    public enum Sureness: String, Codable, Sendable {
        /// The drawing does not match the exercise well enough to say anything.
        case none
        case low
        case good
    }
    public var sureness: Sureness
    /// How far the outline was found beyond what chance would give, 0 to 1.
    public var match: Double
    public var placement: Placement?
    public var parts: [Int: PartFit] = [:]
    /// Everything that was measured, worst first.
    public var findings: [Finding] = []
    public var strength: Finding?
    /// At most two.
    public var fixes: [Finding] = []
    /// What could not be judged, and why.
    public var remarks: [String] = []
}

public enum Critic {
    /// A form that is too wide also has wrong angles, and then the width is what to work on. When all forms are off in the same way,
    /// the drawing as a whole is.
    static func causesFirst(_ all: [Finding]) -> [Finding] {
        var out = all
        let shapes = all.filter { $0.kind == .proportion }, off = shapes.filter { $0.error > 1 && $0.sureness > 0.5 }
        for i in out.indices where [.angle, .convergence].contains(out[i].kind) && out[i].error > 1 && off.contains(where: { $0.part == out[i].part && $0.error > 1.4 }) { out[i].sureness *= 0.45 }
        if shapes.count > 1, off.count == shapes.count, Set(off.map { $0.drawn > 100 }).count == 1, let first = off.first {
            let mean = off.reduce(0) { $0 + $1.drawn } / Double(off.count), spread = off.map { abs($0.drawn - mean) }.max() ?? 0
            if spread < 6 {
                var f = first
                f.part = "the whole drawing"
                f.drawn = mean
                f.error = off.reduce(0) { $0 + $1.error } / Double(off.count)
                f.sureness = off.map(\.sureness).max() ?? 0
                f.statement = "The whole drawing is \(whole(mean - 100))% too \(mean > 100 ? "wide" : "narrow") for its height."
                f.marks = off.flatMap(\.marks)
                out.removeAll { $0.kind == .proportion }
                out.append(f)
            }
        }
        return out
    }

    /// Compares a straightened page with the scene it was drawn from. `judgesValues` when the exercise asks for tone.
    @concurrent public static func review(_ page: CGImage, scene: SceneSpec, judgesValues: Bool = true) async -> Critique {
        let r = Reference(scene)
        guard let map = InkMap(page), map.extent != nil else { return Critique(sureness: .none, match: 0, remarks: ["The page looks empty."]) }
        let aligner = Aligner(map, r)
        guard let t = aligner.whole() else { return Critique(sureness: .none, match: 0, remarks: ["This exercise has no outline to compare with."]) }
        var fits: [Int: PartFit] = [:]
        for p in r.parts { fits[p.id] = aligner.fit(p, t) }

        // How much of the outline would seem to be there if the plate lay anywhere: a page full of hatching matches everything.
        let near = aligner.coverage(t, fits)
        var chance = 0.0
        for i in 0..<10 {
            let a = Double(i) * 2.4, far = 0.04 + 0.012 * Double(i % 4)
            chance += aligner.coverage(t, fits, off: V2(cos(a), sin(a)) * far) / 10
        }
        let match = ((near - chance) / max(1 - chance, 0.05)).clamped(0, 1)
        let sureness: Critique.Sureness = match > 0.62 ? .good : match > 0.42 ? .low : .none
        var out = Critique(sureness: sureness, match: match, placement: t, parts: fits)
        guard out.sureness != .none else {
            out.remarks = ["The lines on this page could not be matched with the exercise. Check the corners of the page, or whether this photo belongs to this exercise."]
            return out
        }
        let m = Measurer(reference: r, aligner: aligner, placement: t, fits: fits, map: map)
        var all = m.edges(&out.remarks)
        all += m.proportions()
        if judgesValues { all += m.values(&out.remarks) }
        all = Self.causesFirst(all)
        all.sort { $0.error * $0.sureness > $1.error * $1.sureness }
        out.findings = all
        let least = out.sureness == .good ? 0.5 : 0.7
        // Two things to fix, and not twice the same one: a box that is too wide also has wrong angles.
        for f in all where f.error > 1 && f.sureness >= least && out.fixes.count < 2 {
            if !out.fixes.contains(where: { $0.part == f.part || $0.kind == f.kind }) { out.fixes.append(f) }
        }
        // The best thing is what is right by the widest margin, where being right is hard.
        let worth: [Finding.Kind: Double] = [.convergence: 1, .angle: 0.85, .proportion: 0.8, .size: 0.75, .values: 0.95, .position: 0.6, .lean: 0.8]
        func merit(_ f: Finding) -> Double { (1 - f.error) * f.sureness * (worth[f.kind] ?? 0.5) }
        let right = all.filter { f in f.error < 0.7 && f.sureness >= least && !out.fixes.contains { $0.part == f.part && $0.kind == f.kind } }
        out.strength = right.max { merit($0) < merit($1) }
        if out.sureness == .low { out.remarks.append("Only part of the drawing could be matched with the exercise, so take this as a hint.") }
        if out.fixes.isEmpty, out.sureness == .good { out.remarks.append("Everything that could be measured is within what a careful hand can do.") }
        return out
    }
}

private func whole(_ v: Double) -> String { "\(Int(abs(v).rounded()))" }
private func start(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

struct Measurer {
    let reference: Reference, aligner: Aligner, placement: Placement, fits: [Int: PartFit], map: InkMap

    private func part(_ id: Int) -> Reference.Part? { reference.parts.first { $0.id == id } }
    private func mark(_ p: [V2], _ role: Finding.Mark.Role) -> Finding.Mark { Finding.Mark(p.map { placement($0) }, role) }
    /// Angle between two directions as lines, -90 to 90 degrees; positive turns clockwise on the page.
    private func turn(from a: V2, to b: V2) -> Double { var d = (atan2(b.y, b.x) - atan2(a.y, a.x)).degrees; while d > 90 { d -= 180 }; while d <= -90 { d += 180 }; return d }

    // MARK: Straight edges

    private typealias Pair = (right: Reference.Edge, drawn: Aligner.DrawnEdge)

    /// For every family the edges that were really found: on a drawn line from end to end, and each on a line of its own.
    private func found(_ missing: inout Set<Int>) -> [[Pair]] {
        struct Claim { var family: Int, pair: Pair, support: Double, far: Double }
        var claims: [Claim] = []
        for (i, family) in reference.families.enumerated() {
            guard let part = part(family.partID) else { continue }
            let fit = fits[part.id]
            for e in family.edges {
                guard let d = aligner.edge(e, fit, placement), d.found > 0.45 else { continue }
                let s = aligner.support(d.a, d.b, placement)
                guard s > 0.68 else { continue }
                let a = fit.map { $0(e.a) } ?? e.a, b = fit.map { $0(e.b) } ?? e.b
                claims.append(Claim(family: i, pair: (e, d), support: s, far: distance(a, d.a) + distance(b, d.b)))
            }
        }
        // Where two edges found the same pencil line, it belongs to the nearer one.
        var kept: [Claim] = []
        for c in claims.sorted(by: { $0.far < $1.far }) {
            let d = c.pair.drawn, m = (d.a + d.b) / 2, u = normalize(d.b - d.a)
            let isTaken = kept.contains { k in
                let o = k.pair.drawn, v = normalize(o.b - o.a), t = dot(m - o.a, v), r = k.pair.right, e = c.pair.right
                guard abs(cross2(u, v)) < 0.05, abs(cross2(v, m - o.a)) < 0.005, t > 0, t < distance(o.a, o.b) else { return false }
                // Edges that truly lie in one line may share it.
                return abs(cross2(normalize(r.b - r.a), (e.a + e.b) / 2 - r.a)) > 0.006
            }
            if !isTaken { kept.append(c) }
        }
        for (i, family) in reference.families.enumerated() where family.edges.contains(where: { distance($0.a, $0.b) > 0.08 }) && !kept.contains(where: { $0.family == i }) { missing.insert(family.partID) }
        return reference.families.indices.map { i in kept.filter { $0.family == i }.map(\.pair) }
    }

    func edges(_ remarks: inout [String]) -> [Finding] {
        var out: [Finding] = [], missing: Set<Int> = []
        let all = found(&missing)
        // Nothing is said about a form of which no edge was found, and that is said once.
        let lost = reference.parts.filter { p in missing.contains(p.id) && !zip(reference.families, all).contains { $0.partID == p.id && !$1.isEmpty } }.map(\.name)
        if !lost.isEmpty { remarks.append("The edges of \(lost.formatted(.list(type: .and).locale(Locale(identifier: "en")))) lie too far from where they belong to measure them.") }
        for (family, pairs) in zip(reference.families, all) {
            guard let part = part(family.partID), !pairs.isEmpty else { continue }
            let errors = pairs.map { turn(from: $0.right.b - $0.right.a, to: $0.drawn.b - $0.drawn.a) }
            // How well a line of this length and unsteadiness tells its own angle.
            let doubts = pairs.map { (atan2(max($0.drawn.sigma, 0.0007) * 3.5, distance($0.right.a, $0.right.b)) / 24.0.squareRoot() * 2).degrees + 0.35 }
            let found = pairs.reduce(0) { $0 + $1.drawn.found } / Double(pairs.count)
            func sure(_ error: Double, _ doubt: Double) -> Double { found.clamped(0, 1) * (1 - (doubt / max(abs(error), 2) - 0.4).clamped(0, 0.9)) }
            let direction = name(family)

            // Mean lean of the set.
            let mean = errors.reduce(0, +) / Double(errors.count), doubt = (doubts.reduce(0) { $0 + $1 * $1 }).squareRoot() / Double(doubts.count)
            let steady = pairs.reduce(0) { $0 + (0.0045 / distance($1.right.a, $1.right.b)) * 180 / .pi } / Double(pairs.count) / Double(pairs.count).squareRoot()
            let i = errors.indices.max { abs(errors[$0]) < abs(errors[$1]) } ?? 0, d = pairs[i]
            let marks = [mark([d.drawn.a, d.drawn.b], .drawn), mark(about(d.right, d.drawn), .right)]
            let isUpright = abs(turn(from: V2(0, 1), to: d.right.b - d.right.a)) < 12
            out.append(Finding(kind: .angle, part: part.name, drawn: mean, expected: 0, error: abs(mean) / (2.6 + steady), sureness: sure(mean, doubt), title: abs(mean) < 2.1 ? "Angles are true" : isUpright ? "Uprights lean" : "Angles are off",
                statement: abs(mean) < 2.1 ? "On \(part.name), \(direction) lie within \(max(Int(abs(mean).rounded(.up)), 1))° of their true angle."
                    : "On \(part.name), \(direction) are \(whole(mean))° too far \(mean > 0 ? "clockwise" : "anticlockwise").",
                advice: isUpright ? "Compare every upright with the side of your paper before you make it dark." : "Hold your pencil along the edge of the subject, then carry that angle to the page without turning your wrist.", marks: marks))

            // How the set closes towards its vanishing point.
            guard pairs.count > 1 else { continue }
            var best = (0, 1), apart = 0.0
            for a in pairs.indices { for b in pairs.indices where b > a {
                let e = pairs[a].right, n = normalize(e.b - e.a), off = abs(cross2(n, (pairs[b].right.a + pairs[b].right.b) / 2 - (e.a + e.b) / 2))
                if off > apart { apart = off; best = (a, b) }
            } }
            guard apart > 0.05 else { continue }
            let (p, q) = (pairs[best.0], pairs[best.1])
            var right = turn(from: p.right.b - p.right.a, to: q.right.b - q.right.a), drawn = turn(from: p.drawn.b - p.drawn.a, to: q.drawn.b - q.drawn.a)
            if right < 0 { (right, drawn) = (-right, -drawn) }
            let miss = drawn - right, unsure = (doubts[best.0] * doubts[best.0] + doubts[best.1] * doubts[best.1]).squareRoot(), 
                // A pencil point lands within about half a millimetre on A4; on a short edge that is a larger angle.
                short = (0.0045 / min(distance(p.right.a, p.right.b), distance(q.right.a, q.right.b))) * 180 / .pi, allowed = (right < 1 ? 2.2 : 1.9) + right * 0.15 + short
            let title: String, statement: String, advice: String
            if right < 1 {
                // Parallel in the picture. Which way two lines lean towards each other does not matter then.
                let off = abs(miss)
                title = off < allowed * 0.75 ? "Edges stay parallel" : "Parallel edges converge"
                statement = off < allowed * 0.75 ? "On \(part.name), \(direction) stay parallel, as they should." : "On \(part.name), \(direction) are \(whole(off))° away from parallel. They should stay parallel."
                advice = off < allowed * 0.75 ? "Keep checking pairs of edges against each other." : "Look at the gap between the two lines at both ends. When it is as wide at one end as at the other, they are parallel."
            } else if abs(miss) < allowed * 0.75 {
                title = "Edges converge well"
                statement = whole(drawn) == whole(right) ? "On \(part.name), \(direction) close by \(whole(drawn))°, just as in the subject." : "On \(part.name), \(direction) close by \(whole(drawn))°. In the subject it is \(whole(right))°."
                advice = "Keep checking pairs of edges against each other."
            } else if drawn < -1.2 {
                title = "Edges open instead of close"
                statement = "On \(part.name), \(direction) spread by \(whole(drawn))° as they go back. They should close by \(whole(right))°."
                advice = "Find the vanishing point first, even if it lies off the page, and aim every edge of the set at it."
            } else if miss < 0 {
                title = "Edges run too parallel"
                statement = drawn < 0.5 ? "On \(part.name), \(direction) do not close at all. They should close by \(whole(right))°." : "On \(part.name), \(direction) close by only \(whole(drawn))°. They should close by \(whole(right))°."
                advice = "Extend both edges lightly. They must meet at the same vanishing point, so tilt the farther one more."
            } else {
                title = "Edges close too fast"
                statement = "On \(part.name), \(direction) close by \(whole(drawn))°. They should close by \(whole(right))°."
                advice = "Your vanishing point is too near. Move it outward and aim the edges again."
            }
            out.append(Finding(kind: .convergence, part: part.name, drawn: drawn, expected: right, error: abs(miss) / allowed, sureness: sure(miss, unsure), title: title, statement: statement, advice: advice,
                marks: [mark(extended(p.drawn.a, p.drawn.b), .drawn), mark(extended(q.drawn.a, q.drawn.b), .drawn), mark(about(p.right, p.drawn), .right), mark(about(q.right, q.drawn), .right)]))
        }
        return out
    }

    /// The right edge, laid through the middle of the drawn one, so that only the angle differs.
    private func about(_ right: Reference.Edge, _ d: Aligner.DrawnEdge) -> [V2] {
        let half = normalize(right.b - right.a) * distance(d.a, d.b) / 2 * 1.12, m = (d.a + d.b) / 2
        return [m - half, m + half]
    }
    private func extended(_ a: V2, _ b: V2) -> [V2] { let d = (b - a) * 0.06; return [a - d, b + d] }

    private func name(_ f: Reference.Family) -> String {
        guard let e = f.edges.first else { return "the edges" }
        let d = e.b - e.a
        if abs(d.x) < abs(d.y) * 0.21 { return "the uprights" }
        guard let v = f.vanishing.point else { return abs(d.y) < abs(d.x) * 0.1 ? "the level edges" : "the slanting edges" }
        let middle = f.edges.reduce(V2.zero) { $0 + $1.a + $1.b } / Double(f.edges.count * 2), to = v - middle
        return abs(to.x) < abs(to.y) * 0.4 ? "the edges that run \(to.y < 0 ? "up" : "down") and away" : "the edges that run away to the \(to.x < 0 ? "left" : "right")"
    }

    // MARK: Size and place of parts

    func proportions() -> [Finding] {
        var out: [Finding] = []
        let sound = reference.parts.compactMap { p in fits[p.id].map { (part: p, fit: $0) } }.filter { $0.fit.found > 0.5 && $0.part.length > 0.12 }
        guard let main = sound.max(by: { $0.part.length < $1.part.length }) else { return [] }
        func outline(_ p: Reference.Part, _ f: PartFit) -> [Finding.Mark] { p.lines.filter { $0.pathLength > 0.02 }.map { l in mark(l.map { f($0) }, .right) } }
        // What was drawn is shown only where there is a line, and on that line. Too little of it says nothing, and is left out.
        func traced(_ p: Reference.Part, _ f: PartFit) -> [Finding.Mark] {
            let t = p.lines.filter { $0.pathLength > 0.02 }.map { l in (aligner.traced(l.map { f($0) }, placement), l.pathLength) }, all = t.reduce(0) { $0 + $1.1 }
            return t.reduce(0) { $0 + $1.0.share * $1.1 } > all * 0.5 ? t.flatMap(\.0.pieces).map { mark($0, .drawn) } : []
        }

        for (p, f) in sound {
            // Where the part belongs, given where the main part was drawn.
            var right = PartFit(centre: f.centre)
            let k = (main.fit.stretch.x * main.fit.stretch.y).squareRoot(), size = (f.stretch.x * f.stretch.y).squareRoot(), place = main.fit(f.centre)
            right.shift = place - f.centre
            right.stretch = V2(k, k)
            let own = traced(p, f), shown = own + outline(p, right)
            // What cannot be shown on the page is a guess. A form that seems to have twice its width was more likely mistaken for another.
            let trust = (own.isEmpty ? 0.45 : 1) * (abs(log(f.stretch.x / f.stretch.y)) > 0.4 || distance(f.centre + f.shift, place) > 0.18 ? 0.5 : 1)
            let ends = p.lines.joined(), lo = ends.reduce(V2(9, 9)) { simd_min($0, $1) }, hi = ends.reduce(V2(-9, -9)) { simd_max($0, $1) }
            // A line's width on a thin form is a large share of it.
            let thin = 0.0045 / max((hi - lo).min(), 0.02)
            if !p.isLimb {
                let wide = f.stretch.x / f.stretch.y - 1, percent = wide * 100
                // Wide against tall can only be seen when the outline has both.
                var same = PartFit(centre: f.centre)
                same.stretch = V2(size, size)
                same.shift = f.shift
                out.append(Finding(kind: .proportion, part: p.name, drawn: 100 + percent, expected: 100, error: abs(log(1 + wide)) / (0.07 + thin), sureness: f.found * trust, title: abs(percent) < 5 ? "Proportions are right" : percent > 0 ? "Too wide" : "Too narrow",
                    statement: abs(percent) < 5 ? "Width against height of \(p.name) is within \(max(Int(abs(percent).rounded(.up)), 1))%." : "\(start(p.name)) is \(whole(percent))% too \(percent > 0 ? "wide" : "narrow") for its height.",
                    advice: "Measure the width with your pencil at arm's length and count how often it goes into the height. Mark both before you draw the edges.", marks: own + outline(p, same)))
            } else {
                let lean = (f.turn / max(size, 0.1) - main.fit.turn / k).degrees
                out.append(Finding(kind: .lean, part: p.name, drawn: lean, expected: 0, error: abs(lean) / (4 + 0.006 / max(p.length / 2.5, 0.03) * 180 / .pi), sureness: f.found * 0.95 * trust, title: abs(lean) < 3.5 ? "The direction is right" : "The direction is off",
                    statement: abs(lean) < 3.5 ? "\(start(p.name)) points the right way, within \(max(Int(abs(lean).rounded(.up)), 1))°." : "\(start(p.name)) is turned \(whole(lean))° too far \(lean > 0 ? "clockwise" : "anticlockwise").",
                    advice: "Draw the limb as one straight line first and compare its angle with an upright.", marks: shown))
            }
            guard p.id != main.part.id else { continue }
            let percent = (size / k - 1) * 100
            out.append(Finding(kind: .size, part: p.name, drawn: 100 + percent, expected: 100, error: abs(log(size / k)) / (0.08 + thin / 2), sureness: min(f.found, main.fit.found) * trust, title: abs(percent) < 5.5 ? "Sizes agree" : percent > 0 ? "Too large" : "Too small",
                statement: abs(percent) < 5.5 ? "\(start(p.name)) has the right size next to \(main.part.name), within \(max(Int(abs(percent).rounded(.up)), 1))%." : "\(start(p.name)) is \(whole(percent))% too \(percent > 0 ? "large" : "small") next to \(main.part.name).",
                advice: "Take one part as your unit and compare every other part with it before you add detail.", marks: shown))
            let off = f.centre + f.shift - place, far = length(off) * 100
            let side = abs(off.x) > abs(off.y) ? (off.x > 0 ? "far to the right" : "far to the left") : (off.y > 0 ? "low" : "high")
            out.append(Finding(kind: .position, part: p.name, drawn: far, expected: 0, error: far / 2.6, sureness: min(f.found, main.fit.found) * trust, title: far < 1.9 ? "Everything is in its place" : "Out of place",
                statement: far < 1.9 ? "\(start(p.name)) sits in the right place next to \(main.part.name)." : "\(start(p.name)) sits too \(side) next to \(main.part.name), by \(whole(far))% of the picture's height.",
                advice: "Look at the empty shape between the two and draw that shape. Check with a level and an upright line which points lie on one line.", marks: shown))
        }
        return out
    }

    // MARK: Values

    func values(_ remarks: inout [String]) -> [Finding] {
        let field = reference.field, w = field.width, h = field.height
        guard reference.hasLight else { return [] }
        func isDark(_ i: Int) -> Bool { field.facing[i] <= 0.02 || field.visibility[i] < 0.35 }
        var light: [Double] = [], dark: [Double] = [], lightRight: [Double] = [], darkRight: [Double] = []
        let r = 3, fitted = fitOfForm
        for y in stride(from: r, to: h - r, by: 2) { for x in stride(from: r, to: w - r, by: 2) {
            let i = y * w + x, form = field.form[i]
            guard form >= 0 else { continue }
            let own = isDark(i)
            // Soft edges and lines belong to neither side.
            guard (-1...1).allSatisfy({ v in (-1...1).allSatisfy { u in let j = (y + v * r) * w + x + u * r; return field.form[j] == form && isDark(j) == own } }) else { continue }
            let p = V2((Double(x) + 0.5) / Double(h), (Double(y) + 0.5) / Double(h)), part = fitted[Int(form)]
            let v = map.tone(at: placement(part.map { $0(p) } ?? p)), l = 1 - Double(field.lightness[i]) / 100
            if own { dark.append(v); darkRight.append(l) } else { light.append(v); lightRight.append(l) }
        } }
        guard dark.count > 60, light.count > 60 else { return [] }
        func at(_ a: [Double], _ q: Double) -> Double { a.sorted()[Int(q * Double(a.count - 1))] }
        let shade = at(dark, 0.5), bright = at(light, 0.5), gap = shade - bright, wanted = at(darkRight, 0.5) - at(lightRight, 0.5)
        // Some tone has to lie somewhere, in the right place or not.
        guard shade > 0.07 || Double(light.count { $0 > 0.09 } + dark.count { $0 > 0.09 }) > 0.03 * Double(light.count + dark.count) else {
            remarks.append("There is no tone in the shadows, so the values were not judged.")
            return []
        }
        guard wanted > 0.06 else { return [] }
        // Paper that should be light but is as dark as the lighter part of the shadow.
        let limit = at(dark, 0.3), mixed = Double(light.count { $0 > limit - 0.005 }) / Double(light.count), thin = Double(dark.count { $0 < bright + max(gap * 0.35, 0.02) }) / Double(dark.count)
        var out: [Finding] = []
        let edges = reference.shadows.map { mark($0, .right) }
        let sure = min(Double(min(dark.count, light.count)) / 200, 1) * 0.9
        out.append(Finding(kind: .values, part: "light and shadow", drawn: mixed * 100, expected: 0, error: mixed / 0.2, sureness: sure, title: mixed < 0.12 ? "Light and shadow stay apart" : "Light and shadow mix",
            statement: mixed < 0.12 ? "Nearly every tone in the light is lighter than the shadow." : "\(whole(mixed * 100))% of the light side is as dark as the shadow.",
            advice: "Squint. Give the whole shadow one even tone first, then keep every halftone lighter than that.", marks: edges))
        out.append(Finding(kind: .values, part: "the shadow", drawn: thin * 100, expected: 0, error: thin / 0.25, sureness: sure, title: thin < 0.15 ? "The shadow is one mass" : "The shadow has holes",
            statement: thin < 0.15 ? "The shadow holds together as one tone." : "\(whole(thin * 100))% of the shadow is nearly as light as the lit side.",
            advice: "Join form shadow and cast shadow into one shape and fill it without gaps. Reflected light stays darker than any light.", marks: edges))
        // Graphite covers less than the full range, so half of the true step is already good.
        let share = max(gap, 0) / wanted
        out.append(Finding(kind: .values, part: "contrast", drawn: share * 100, expected: 100, error: share < 0.45 ? (0.45 / max(share, 0.05)).squareRoot() : 0.45 / share * 0.7, sureness: sure, title: share < 0.45 ? "The shadow is too light" : "The contrast is strong enough",
            statement: share < 0.45 ? "The step from light to shadow is \(whole(share * 100))% of the step in the subject." : "The step from light to shadow is clear.",
            advice: "Put your darkest accent down early and judge all other tones against it. A softer pencil helps.", marks: edges))
        return out
    }

    /// The fit of the form that covers a place, so that a box drawn too far left is judged where it was drawn.
    private var fitOfForm: [PartFit?] {
        reference.formIDs.map { id in
            let own = reference.parts.filter { $0.formID == id }
            return own.count == 1 ? fits[own[0].id] : nil
        }
    }
}
