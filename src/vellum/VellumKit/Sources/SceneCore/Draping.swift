import Figure
import Foundation
import Geometry
import simd

/// A cloth before it falls: its pattern, where it starts, what holds it and what it can touch. In world space.
public struct Draping: Sendable {
    public enum Problem: LocalizedError, Equatable {
        case noFigure, noForm, notSeated, blocked
        public var errorDescription: String? {
            switch self {
            case .noFigure: "Choose a figure first."
            case .noForm: "There is nothing here to lay the cloth over."
            case .notSeated: "This needs a seated figure."
            case .blocked: "Something is in the way of the cloth. Try another pose or a smaller cloth."
            }
        }
    }
    public struct Pin: Sendable { public var index: Int, from: V3, to: V3 }

    public var columns: Int, rows: Int, isTube: Bool
    /// The flat pattern. Threads keep these distances.
    public var pattern: [V2]
    public var start: [V3]
    public var pins: [Pin]
    public var style: DrapeStyle, fabric: Fabric
    /// What the cloth cannot pass, closed forms only.
    public var obstacles: [Mesh]
    public var hasGround: Bool
    /// Small forms that show what holds the cloth.
    public var pegs: [V3] = []

    /// `size` is the length of a sheet, or the drop of a skirt or cape, in metres. Cloths that are in the scene already are
    /// in the way like everything else, so this one falls over them.
    public init(_ style: DrapeStyle, in scene: SceneSpec, on id: Int? = nil, size: Double, fabric: Fabric = .linen, seed: UInt64 = 0, threads: Int = 72) throws {
        (columns, rows, isTube, pattern, start, pins) = (0, 0, false, [], [], [])
        self.style = style
        self.fabric = fabric
        hasGround = scene.environment.hasGround
        var rng = SeededRandom(seed: seed)
        let solid = scene.forms.filter { if case .cloth = $0.shape { false } else { true } }
        var bodies: [(form: FormSpec, figure: ResolvedFigure)] = []
        for f in solid { if case .figure(let s) = f.shape, s.part == .body { bodies.append((f, ResolvedFigure(s))) } }
        let body = bodies.first { $0.form.id == id } ?? bodies.first
        obstacles = solid.map { f in
            // Arms and hands hang where a skirt has to pass, and rest on what covers the lap, so the cloth goes under them.
            if style == .skirt || style == .lap, let b = body, b.form.id == f.id { return b.figure.withoutArms().transformed(by: f.transform) }
            return f.localMesh(detail: 48).transformed(by: f.transform)
        }
        for f in scene.forms { if case .cloth(let c) = f.shape { obstacles.append(FormShape.cloth(c.thickened(to: 0.012)).mesh(detail: 48).transformed(by: f.transform)) } }
        let all = obstacles.flatMap { $0.positions.map(\.double) }

        /// A sheet with its pattern: `place` gives the start of each place from (0, 0) to (1, 1).
        func sheet(_ w: Double, _ h: Double, _ place: (V2) -> V3) -> (Int, Int, [V2], [V3]) {
            let c = max(Int((Double(threads) * min(w / h, 1)).rounded()), 8) + 1, r = max(Int((Double(threads) * min(h / w, 1)).rounded()), 8) + 1
            var pattern: [V2] = [], start: [V3] = []
            for y in 0..<r { for x in 0..<c { let u = V2(Double(x) / Double(c - 1), Double(y) / Double(r - 1)); pattern.append(u * V2(w, h)); start.append(place(u)) } }
            return (c, r, pattern, start)
        }
        // Nothing real is laid perfectly flat, and perfect symmetry cannot fold.
        let a = rng.value(0...6), b = rng.value(0...6), turn = Transform.yaw(rng.value(-14...14))
        func ripple(_ u: V2) -> Double { 0.004 * (sin(u.x * 17 + a) * cos(u.y * 13 + b) + 0.5 * sin(u.x * 31 + b) * sin(u.y * 29 + a)) }

        switch style {
        case .cover:
            guard let target = solid.first(where: { $0.id == id }) ?? solid.first else { throw Problem.noForm }
            let own = target.localMesh(detail: 24).transformed(by: target.transform).bounds, middle = (own.min + own.max).double / 2
            let reach = size * 0.75, top = all.filter { abs($0.x - middle.x) < reach && abs($0.z - middle.z) < reach }.map(\.y).max() ?? 0
            (columns, rows, pattern, start) = sheet(size, size) { u in V3(middle.x, top + 0.03 + ripple(u), middle.z) + turn.act(V3((u.x - 0.5) * size, 0, (u.y - 0.5) * size)) }
            (isTube, pins) = (false, [])
        case .onePoint:
            // Held a little off the middle, like a cloth on a hook.
            let hook = V3(0, size * 0.78 + 0.12, 0)
            (columns, rows, pattern, start) = sheet(size, size) { u in hook + turn.act(V3((u.x - 0.5) * size, ripple(u), (u.y - 0.36) * size)) }
            isTube = false
            let i = Int((0.36 * Double(rows - 1)).rounded()) * columns + columns / 2
            let first = start
            pins = [i, i - 1, i + 1, i - columns, i + columns].map { Pin(index: $0, from: first[$0], to: hook + (first[$0] - first[i]) * 0.6) }
            pegs = [hook]
        case .twoPoints:
            let w = size * 1.25, h = size, y = h + 0.16, slack = rng.value(0.6...0.72)
            (columns, rows, pattern, start) = sheet(w, h) { u in V3((u.x - 0.5) * w, y - u.y * h, ripple(u) * 4) }
            isTube = false
            let c = columns, first = start
            pins = [0, 1, c, c - 1, c - 2, 2 * c - 1].map { i in let left = i == 0 || i == 1 || i == c, k = left ? 0 : c - 1, goal = V3((left ? -0.5 : 0.5) * w * slack, y, 0); return Pin(index: i, from: first[i], to: goal + (first[i] - first[k]) * 0.6) }
            pegs = [V3(-0.5 * w * slack, y, 0), V3(0.5 * w * slack, y, 0)]
        case .skirt, .cape:
            guard let body else { throw Problem.noFigure }
            let ring = style == .skirt ? body.figure.waistRing(count: 180) : body.figure.neckRing(count: 180), t = body.form.transform
            let world = ring.points.map { t.point($0) }, centre = t.point(ring.centre), axis = t.direction(ring.up), perimeter = zip(world, world.dropFirst() + [world[0]]).reduce(0) { $0 + distance($1.0, $1.1) }
            // A full circle of cloth hangs in folds; the pattern is a flat ring, and a cape leaves out the front.
            let r0 = perimeter / (2 * .pi), arc = style == .skirt ? 1.0 : 0.66, span = arc * 2 * .pi
            isTube = style == .skirt
            columns = isTube ? threads * 3 / 2 : threads * 5 / 4
            rows = max(Int(size / (perimeter * 2.2 / Double(columns))), 16)
            (pattern, start, pins) = ([], [], [])
            for y in 0..<rows { for x in 0..<columns {
                let v = Double(y) / Double(rows - 1), u = Double(x) / Double(isTube ? columns : columns - 1), angle = (isTube ? u : (1 - arc) / 2 + u * arc) * Double(world.count)
                let i = Int(angle) % world.count, f = angle - angle.rounded(.down), edge = world[i] + (world[(i + 1) % world.count] - world[i]) * f
                var out = edge - centre
                out -= axis * dot(out, axis)
                pattern.append(V2(cos(u * span), sin(u * span)) * (r0 + v * size))
                // Slightly raised to the outside, clear of hips and shoulders.
                start.append(edge + normalize(out) * (v * size) + axis * (0.004 + v * size * (style == .cape ? 0.3 : 0.12) + ripple(V2(u * 3, v)) * v))
            } }
            for x in 0..<columns { pins.append(Pin(index: x, from: start[x], to: start[x])) }
        case .lap:
            guard let body else { throw Problem.noFigure }
            let t = body.form.transform, f = body.figure
            let hip = (t.point(f.segment("upperleg01.L").origin) + t.point(f.segment("upperleg01.R").origin)) / 2, knee = (t.point(f.segment("lowerleg01.L").origin) + t.point(f.segment("lowerleg01.R").origin)) / 2
            var ahead = knee - hip
            guard hypot(ahead.x, ahead.z) > 0.2, abs(ahead.y) < 0.3 else { throw Problem.notSeated }
            ahead.y = 0
            ahead = normalize(ahead)
            let side = cross(.yAxis, ahead), w = size * 1.1, long = distance(hip, knee)
            // Just above the thighs, and just in front of the belly at that height.
            let near = all.map { $0 - hip }.filter { abs(dot($0, side)) < w / 2 }
            let top = hip.y + (near.filter { $0.y < 0.2 && dot($0, ahead) > long * 0.5 && dot($0, ahead) < size }.map(\.y).max() ?? 0.1)
            let belly = near.filter { $0.y > top - hip.y + 0.01 && $0.y < top - hip.y + 0.09 }.map { dot($0, ahead) }.max() ?? 0.1
            let from = hip + ahead * (belly + 0.015)
            (columns, rows, pattern, start) = sheet(w, size) { u in from * V3(1, 0, 1) + V3(0, top + 0.02 + ripple(u), 0) + side * ((u.x - 0.5) * w) + ahead * (u.y * size) }
            // Tucked in at the waist, or it would slide off the knees.
            (isTube, pins) = (false, [])
            let crease = near.filter { $0.y < 0.16 && abs(dot($0, ahead) - belly) < 0.05 && abs(dot($0, side)) < 0.17 }.map(\.y).max() ?? 0.09
            let lower = V3(0, hip.y + crease + 0.01 - top - 0.02, 0)
            for x in 0..<columns where abs(Double(x) / Double(columns - 1) - 0.5) * w < 0.17 { pins.append(Pin(index: x, from: start[x], to: start[x] + lower)) }
        }
    }

    /// The settled cloth as a form of the scene.
    public func form(id: Int, points: [V3], material: MaterialSpec, owner: Int? = nil) -> FormSpec {
        let lo = points.reduce(points[0]) { simd_min($0, $1) }, hi = points.reduce(points[0]) { simd_max($0, $1) }, middle = (lo + hi) / 2
        var held = pins.map { $0.to - middle }
        if held.count > 12 { held = stride(from: 0, to: held.count, by: held.count / 8).map { held[$0] } } else if !pegs.isEmpty { held = pegs.map { $0 - middle } }
        var c = ClothSpec(columns: columns, rows: rows, isTube: isTube, thickness: fabric.thickness, points: points.map { $0 - middle }, anchors: held, style: style)
        c.owner = owner
        return FormSpec(id: id, name: "Cloth", shape: .cloth(c), transform: Transform(position: middle), material: material)
    }
}

extension ResolvedFigure {
    struct Ring { var points: [V3], centre: V3, up: V3 }

    /// Skin whose weight hangs mostly on these bones.
    private func belongs(_ starts: [String]) -> [Bool] {
        let own = model.boneNames.map { n in starts.contains { n.hasPrefix($0) } }
        return (0..<vertices.count).map { v in
            var sum: Float = 0
            for k in Int(model.skinStart[v])..<Int(model.skinStart[v + 1]) where own[Int(model.skinBones[k])] { sum += model.skinWeights[k] }
            return sum > 0.5
        }
    }
    private static let arms = ["upperarm", "lowerarm", "wrist", "finger", "metacarpal"]

    func withoutArms() -> Mesh {
        let isArm = belongs(Self.arms), whole = mesh(smoothing: 0)
        guard whole.positions.count == vertices.count else { return whole }
        var out = whole
        out.indices = []
        for t in stride(from: 0, to: whole.indices.count, by: 3) { let c = whole.indices[t..<(t + 3)]; if !c.contains(where: { isArm[Int($0)] }) { out.indices += c } }
        return out
    }

    /// The outline of the trunk in a plane, taken in to a convex belt, `count` points from the front turning to the figure's left.
    private func belt(at o: V3, up: V3, front: V3, gap: Double, reach: Double, count: Int) -> Ring {
        let isArm = belongs(Self.arms), side = normalize(cross(up, front)), ahead = cross(side, up)
        var cut: [V2] = []
        for q in model.quads {
            let c = [Int(q.x), Int(q.y), Int(q.z), Int(q.w)]
            if c.contains(where: { isArm[$0] }) { continue }
            for k in 0..<4 {
                let a = vertices[c[k]].double - o, b = vertices[c[(k + 1) % 4]].double - o, da = dot(a, up), db = dot(b, up)
                guard (da < 0) != (db < 0) else { continue }
                let p = a + (b - a) * (da / (da - db)), flat = V2(dot(p, side), dot(p, ahead))
                if length(flat) < reach { cut.append(flat) }
            }
        }
        // Farthest reach in every direction gives the convex outline; a belt spans the hollows.
        let middle = cut.isEmpty ? .zero : (cut.reduce(cut[0]) { simd_min($0, $1) } + cut.reduce(cut[0]) { simd_max($0, $1) }) / 2
        let hull = Self.hull(cut.map { $0 - middle })
        let points = (0..<count).map { i -> V3 in
            let a = Double(i) / Double(count) * 2 * .pi, d = V2(sin(a), cos(a))
            var far = 0.05
            for k in hull.indices { let p = hull[k], e = hull[(k + 1) % hull.count] - p, det = cross2(d, e); if abs(det) > 1e-12 { let s = cross2(p, e) / det, u = cross2(p, d) / det; if s > 0, u >= -1e-9, u <= 1 + 1e-9 { far = max(far, s) } } }
            let f = middle + d * (far + gap)
            return o + side * f.x + ahead * f.y
        }
        return Ring(points: points, centre: o + side * middle.x + ahead * middle.y, up: up)
    }
    private static func hull(_ p: [V2]) -> [V2] {
        let s = p.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard s.count > 2 else { return s }
        func half(_ q: [V2]) -> [V2] { var h: [V2] = []; for v in q { while h.count > 1, cross2(h[h.count - 1] - h[h.count - 2], v - h[h.count - 1]) <= 0 { h.removeLast() }; h.append(v) }; return Array(h.dropLast()) }
        return half(s) + half(s.reversed())
    }

    func waistRing(count: Int) -> Ring {
        let root = segment("spine04"), spine = segment("spine03"), up = normalize(segment("spine02").origin - root.origin)
        return belt(at: spine.origin, up: up, front: spine.axes.act(.zAxis), gap: 0.01, reach: 0.4, count: count)
    }
    func neckRing(count: Int) -> Ring {
        let neck = segment("neck01"), up = normalize(segment("head").origin - neck.origin)
        return belt(at: neck.origin + up * 0.025, up: up, front: neck.axes.act(.zAxis), gap: 0.01, reach: 0.16, count: count)
    }
}
