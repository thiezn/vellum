import Figure
import Foundation
import Geometry
import SceneCore
import StageEngine
import simd

/// Turns a drill and a seed into a scene. The same pair gives the same scene on every device.
public enum Generator {
    public static func scene(_ drill: Drill, seed: UInt64) -> SceneSpec {
        // A page to fill has nothing to look at in space.
        if drill.page != nil { var s = SceneSpec.basicForms; s.forms = []; s.seed = seed; return s }
        var rng = SeededRandom(seed: seed ^ fingerprint(drill.id))
        var best: (cost: Double, scene: SceneSpec)?
        // Draw candidates until one meets every limit. The best one stands if luck runs out.
        for _ in 0..<80 {
            var d = Draft(drill: drill, rng: rng)
            let s = d.make()
            rng = d.rng
            let cost = Check(s, drill).cost
            if cost < best?.cost ?? .infinity { best = (cost, s) }
            if cost == 0 { break }
        }
        var out = best!.scene
        out.seed = seed
        return out
    }

    /// FNV-1a: unlike `hashValue`, the same on every run.
    static func fingerprint(_ s: String) -> UInt64 { s.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } }
}

// MARK: - Checking

/// How far a scene is from what its drill allows.
public struct Check: Sendable {
    public var hidden = 0.0
    public var problems: [String] = []
    public private(set) var cost = 0.0

    public init(_ s: SceneSpec, _ drill: Drill) {
        let l = drill.limits, p = Projector(s.camera)
        func fail(_ what: String, _ by: Double) { if by > 1e-6 { problems.append(what); cost += by } }
        let outlines = s.forms.map { f in (f, convexHull(f.samplePoints.compactMap(p.project))) }

        if drill.setup.isArranged {
            // Share of each form behind nearer ones, by their outlines.
            let order = outlines.sorted { p.depth($0.0.transform.position) < p.depth($1.0.transform.position) }
            for (i, item) in order.enumerated() {
                let lo = item.1.reduce(V2(9, 9), simd_min), hi = item.1.reduce(V2(-9, -9), simd_max), n = 24
                var inside = 0, covered = 0
                for y in 0..<n { for x in 0..<n {
                    let q = lo + (hi - lo) * V2((Double(x) + 0.5) / Double(n), (Double(y) + 0.5) / Double(n))
                    guard contains(item.1, q) else { continue }
                    inside += 1
                    if order[..<i].contains(where: { contains($0.1, q) }) { covered += 1 }
                } }
                if inside > 0 { hidden = max(hidden, Double(covered) / Double(inside)) }
            }
            fail("too much overlap", hidden - l.overlap.upperBound)
            fail("too little overlap", l.overlap.lowerBound - hidden)
            // Outlines that nearly touch flatten the space between forms.
            for (i, a) in outlines.enumerated() { for b in outlines[(i + 1)...] {
                let gap = separation(a.1, b.1)
                if gap > 0 { fail("outlines almost touch", 0.02 - gap) }
            } }
            // The group itself, without shadows, must not end up as a stamp on the sheet.
            let all = outlines.flatMap(\.1), size = (all.reduce(V2(-9, -9), simd_max) - all.reduce(V2(9, 9), simd_min)) / V2(p.aspect, 1)
            fail("group too small", 0.42 - size.max())
            // Every form large enough to draw.
            for o in outlines { let e = o.1.reduce(V2(-9, -9), simd_max) - o.1.reduce(V2(9, 9), simd_min); fail("too small", 0.09 - max(e.x, e.y)) }
        }
        if case .joined = drill.setup {
            // Enough inside for a seam, enough outside to recognise each form.
            for i in s.forms.indices.dropFirst() {
                let p = s.forms[i].samplePoints, inside = Double(p.count { s.forms[0].encloses($0) }) / Double(p.count)
                fail("hardly touching", 0.1 - inside)
                fail("swallowed", inside - 0.5)
                let toEye = normalize(s.camera.position - s.camera.target), out = s.forms[i].transform.position - s.forms[0].transform.position
                fail("behind the first form", 0.02 - dot(out, toEye))
            }
            if cost == 0 {
                let seam = LineExtractor(ResolvedScene(s, detail: 32)).intersections().filter(\.isVisible).reduce(0) { $0 + $1.points.pathLength }
                fail("seam out of sight", 0.25 - seam)
            }
        }
        if drill.setup.staysInside {
            for o in outlines { for q in o.1 { fail("off the sheet", max(max(0.02 - q.x, q.x - p.aspect + 0.02), max(0.02 - q.y, q.y - 0.98))) } }
        }
        if case .solids = drill.setup, l.plane == .vertical, !l.isOrthographic {
            // A turned box that shows one side almost square, or only edge on, does not teach two vanishing points.
            for f in s.forms where f.hasStraightEdges && l.turn.lowerBound >= 15 {
                let sides = [0, 2].map { abs(dot(f.transform.axes[$0], p.toEye(from: f.transform.position))) }
                fail("side seen edge on", 0.27 - sides.min()!)
            }
        }
        if let sun = s.lights.first, case .sun(let time, _, _) = sun.kind {
            fail("sun too low", 8 - time.altitudeDegrees)
            let side = lightSide(time.direction, camera: s.camera)
            fail("light from the wrong side", max(l.lightSide.lowerBound - side, side - l.lightSide.upperBound) / 90)
        }
    }
}

func lightSide(_ toLight: V3, camera: CameraSpec) -> Double {
    let v = camera.position - camera.target, a = normalize(V2(v.x, v.z)), b = normalize(V2(toLight.x, toLight.z))
    return acos(dot(a, b).clamped(-1, 1)).degrees
}

func contains(_ hull: [V2], _ p: V2) -> Bool {
    guard hull.count > 2 else { return false }
    return hull.indices.allSatisfy { cross2(hull[($0 + 1) % hull.count] - hull[$0], p - hull[$0]) >= 0 }
}

/// Gap between two convex outlines, or 0 when they overlap.
func separation(_ a: [V2], _ b: [V2]) -> Double {
    guard a.count > 2, b.count > 2 else { return 1 }
    var gap = 0.0
    for (h, o) in [(a, b), (b, a)] {
        for i in h.indices {
            let e = h[(i + 1) % h.count] - h[i]
            guard length(e) > 1e-9 else { continue }
            let n = V2(e.y, -e.x) / length(e)
            gap = max(gap, o.map { dot($0 - h[i], n) }.min()!)
        }
    }
    return gap
}

extension Drill {
    /// Whether any stage draws light, so that shadows need room on the sheet.
    public var showsShadows: Bool { !Set(stages).isDisjoint(with: [.shadowPlot, .shadowShapes, .masses, .planes, .fullValue, .zones, .edges, .colours, .focus, .balance]) }
}

extension Setup {
    /// Forms are free to be placed, so overlap and size are worth checking.
    var isArranged: Bool { switch self { case .solids, .objects: true; default: false } }
    var staysInside: Bool { switch self { case .room, .street, .boards: false; default: true } }
}

extension FormSpec {
    /// Whether a point lies inside. Exact for the plain solids that are joined, by the bounding box for others.
    func encloses(_ world: V3) -> Bool {
        let p = transform.inversePoint(world), h = shape.size / 2
        switch shape {
        case .sphere(let r): return length(p) < r
        case .ellipsoid(let r): return length(p / r) < 1
        case .cylinder(let r, _): return length(V2(p.x, p.z)) < r && abs(p.y) < h.y
        case .cone(let r, let t, let height): return abs(p.y) < h.y && length(V2(p.x, p.z)) < r + (t - r) * (p.y / height + 0.5)
        default: return (h - abs(p)).min() > 0
        }
    }

    /// Points on the surface, enough for an outline.
    var samplePoints: [V3] {
        let m = localMesh(detail: 24).positions, step = max(1, m.count / 250)
        return stride(from: 0, to: m.count, by: step).map { transform.point(m[$0].double) }
    }
}

// MARK: - Making

private struct Draft {
    let drill: Drill
    var rng: SeededRandom
    var forms: [FormSpec] = []
    var l: Limits { drill.limits }

    init(drill: Drill, rng: SeededRandom) {
        self.drill = drill
        self.rng = rng
    }

    mutating func make() -> SceneSpec {
        var s = SceneSpec()
        s.camera.focalLength = rng.value(l.focal).rounded()
        s.camera.projection = l.isOrthographic ? .orthographic : .perspective
        s.camera.picturePlane = l.plane
        s.camera.distortion = rng.value(l.distortion)
        s.camera.frame.aspect = rng.pick(l.aspects)
        s.environment.ground = l.ground
        s.environment.ambientLux = drill.showsShadows ? l.ambient : max(l.ambient, 9)
        // Direction from the group to the eye. Frontal views look straight along -Z.
        var azimuth = 0.0
        let time = l.hours.map { SunTime(hour: rng.value($0), dayOfYear: rng.integer(80...265)) }
        if let time, l.plane != .frontal {
            let sun = atan2(time.direction.x, time.direction.z).degrees
            azimuth = sun + rng.value(l.lightSide) * (rng.chance(0.5) ? 1 : -1)
        }
        let eye = rng.value(l.eye)
        switch drill.setup {
        case .solids(let kinds):
            var items: [(String, FormShape, [CutPlane])] = []
            for k in pick(kinds) { items.append(solid(k)) }
            place(items, facing: azimuth)
        case .objects(let kinds):
            var items: [(String, FormShape, [CutPlane])] = []
            for k in pick(kinds) { items.append((k.title, .prop(k), [])) }
            place(items, facing: azimuth)
        case .joined(let kinds): join(kinds, facing: azimuth)
        case .boards: boards()
        case .page: break
        case .sticks: sticks()
        case .discs: discs()
        case .posts: posts()
        case .tiles: tiles()
        case .room: room()
        case .street: street()
        case .stairs: stairs()
        case .figures(let c): figures(c)
        case .ages(let ids): ages(ids)
        case .drapery(let ids): drapery(ids)
        }
        s.forms = forms
        switch drill.setup {
        case .room:
            s.camera.target = V3(rng.value(-0.5...0.5), 1.2, -1)
            s.camera.position = V3(s.camera.target.x + (l.plane == .frontal ? rng.value(-0.4...0.4) : rng.value(-1.6 ... -0.9)), rng.value(1.25...1.65), 3.1)
        case .street:
            let x = rng.value(-1.6...1.6)
            s.camera.target = V3(l.plane == .frontal ? x * 0.4 : 0, 2.4, -14)
            s.camera.position = V3(x, rng.value(1.5...1.75), 6)
        case .posts:
            s.camera.target = V3(0, 0.45, -1.4)
            s.camera.position = V3(rng.value(1.9...2.8) * (rng.chance(0.5) ? 1 : -1), rng.value(1.2...1.6), 2.4)
            frame(&s, shadows: false, moves: false)
        default:
            let a = azimuth.radians, e = eye.radians
            s.camera.position = V3(cos(e) * sin(a), sin(e), cos(e) * cos(a)) * 5
            s.camera.target = .zero
            light(&s, azimuth: azimuth, time: time)
            frame(&s, shadows: l.framesShadows && drill.showsShadows, moves: true)
        }
        light(&s, azimuth: azimuth, time: time)
        return s
    }

    // MARK: Forms

    private mutating func pick<T>(_ kinds: [T]) -> [T] {
        let n = rng.integer(l.forms)
        var out: [T] = []
        while out.count < n { out += kinds.shuffled(using: &rng).prefix(n - out.count) }
        return out
    }

    private mutating func add(_ name: String, _ shape: FormShape, _ at: V3 = .zero, _ turn: simd_quatd = Transform.yaw(0), cuts: [CutPlane] = [], material: MaterialSpec? = nil) {
        let m = material ?? l.materials[forms.count % l.materials.count]
        forms.append(FormSpec(id: forms.count + 1, name: name, shape: shape, transform: Transform(position: at, rotation: turn), material: m, cuts: cuts))
    }

    private mutating func solid(_ k: Solid) -> (String, FormShape, [CutPlane]) {
        let u = { (r: inout SeededRandom, a: Double, b: Double) in (r.value(a...b) * 100).rounded() / 100 }
        func diagonal(_ size: V3) -> CutPlane {
            let n = V3(rng.chance(0.5) ? 1 : -1, rng.value(0.7...1.3), 1)
            return CutPlane(normal: n, offset: dot(abs(normalize(n)), size / 2) * rng.value(0.5...0.68))
        }
        switch k {
        case .box: return ("Box", .box(size: V3(u(&rng, 0.4, 0.7), u(&rng, 0.35, 0.65), u(&rng, 0.4, 0.7))), [])
        case .slab: return ("Slab", .box(size: V3(u(&rng, 0.7, 0.95), u(&rng, 0.12, 0.22), u(&rng, 0.45, 0.65))), [])
        case .tower: return ("Tower", .box(size: V3(u(&rng, 0.3, 0.45), u(&rng, 0.9, 1.3), u(&rng, 0.3, 0.45))), [])
        case .sphere: return ("Sphere", .sphere(radius: u(&rng, 0.24, 0.34)), [])
        case .egg: return ("Egg", .ellipsoid(radii: V3(0.24, u(&rng, 0.32, 0.4), 0.24)), [])
        case .cylinder: return ("Cylinder", .cylinder(radius: u(&rng, 0.18, 0.28), height: u(&rng, 0.5, 0.8)), [])
        case .disc: return ("Disc", .cylinder(radius: u(&rng, 0.3, 0.42), height: u(&rng, 0.08, 0.14)), [])
        case .cone: return ("Cone", .cone(radius: u(&rng, 0.24, 0.33), topRadius: 0, height: u(&rng, 0.55, 0.8)), [])
        case .cutCone: return ("Cut cone", .cone(radius: u(&rng, 0.28, 0.35), topRadius: u(&rng, 0.12, 0.18), height: u(&rng, 0.4, 0.6)), [])
        case .bevelled: return ("Bevelled box", .bevelledBox(size: V3(u(&rng, 0.5, 0.7), u(&rng, 0.4, 0.55), u(&rng, 0.45, 0.6)), bevel: u(&rng, 0.06, 0.1)), [])
        case .wedge: return ("Wedge", .wedge(size: V3(u(&rng, 0.4, 0.55), u(&rng, 0.35, 0.5), u(&rng, 0.6, 0.85))), [])
        case .cutBox:
            let size = V3(u(&rng, 0.5, 0.7), u(&rng, 0.45, 0.65), u(&rng, 0.5, 0.65))
            return ("Cut box", .box(size: size), [diagonal(size)])
        case .cutSphere: return ("Cut sphere", .sphere(radius: 0.32), [CutPlane(normal: V3(rng.value(-0.5...0.5), 0.7, 0.8), offset: rng.value(0.08...0.16))])
        case .cutCylinder: return ("Cut cylinder", .cylinder(radius: 0.25, height: 0.75), [CutPlane(normal: V3(rng.value(-0.3...0.3), 1, rng.value(0.5...0.8)), offset: rng.value(0.12...0.2))])
        case .bentBox: return ("Bent box", .bentBox(size: V3(0.3, 0.95, 0.24), degrees: rng.value(45...85)), [])
        case .bentCylinder: return ("Bent cylinder", .bentCylinder(radius: 0.15, height: 1, degrees: rng.value(45...90)), [])
        case .ring: return ("Ring", .torus(radius: 0.28, tube: u(&rng, 0.07, 0.11), degrees: 360), [])
        }
    }

    private mutating func turned(facing azimuth: Double) -> simd_quatd {
        // Turn within the limits, to either side; a quarter turn more shows the other face.
        let yaw = azimuth + rng.value(l.turn) * (rng.chance(0.5) ? 1 : -1)
        let lean = rng.value(l.tilt), around = rng.unit() * 2 * .pi
        return simd_quatd(angle: lean.radians, axis: V3(cos(around), 0, sin(around))) * Transform.yaw(yaw)
    }

    /// Sets forms on the ground, close together but never through each other.
    private mutating func place(_ items: [(String, FormShape, [CutPlane])], facing azimuth: Double) {
        let a = azimuth.radians, right = V3(cos(a), 0, -sin(a)), back = V3(-sin(a), 0, -cos(a))
        var spots: [(V3, Double)] = []
        for (name, shape, cuts) in items {
            let r = (V2(shape.size.x, shape.size.z) / 2).max() * 1.12
            var at = V3.zero
            if !spots.isEmpty {
                let scale = spots.map(\.1).max()!
                var nearest = Double.infinity
                // Of several free places take the one nearest the middle, so that a group forms.
                for _ in 0..<24 {
                    let q = right * rng.value(-3...3) * scale + back * rng.value(-1.8...1.8) * scale
                    guard spots.allSatisfy({ distance($0.0, q) > $0.1 + r }) else { continue }
                    let d = length(q - spots.map(\.0).reduce(.zero, +) / Double(spots.count)) * rng.value(0.75...1.3)
                    if d < nearest { nearest = d; at = q }
                }
                if nearest == .infinity { at = right * (spots.map { dot($0.0, right) + $0.1 }.max()! + r) }
            }
            spots.append((at, r))
            add(name, shape, at, turned(facing: azimuth), cuts: cuts)
            forms[forms.count - 1].restOnGround()
        }
    }

    private mutating func join(_ kinds: [Solid], facing azimuth: Double) {
        let picked = pick(kinds)
        for (i, k) in picked.enumerated() {
            let (name, shape, cuts) = solid(k)
            let toEye = V3(sin(azimuth.radians), 0, cos(azimuth.radians)), side = V3(toEye.z, 0, -toEye.x) * (rng.chance(0.5) ? 1 : -1)
            // Later forms enter the first from the front, so that the seam can be seen.
            let at = i == 0 ? .zero : (toEye * rng.value(0.05...0.35) + side * rng.value(0.2...0.45)) + (i == 2 ? side * -0.5 : .zero)
            add(name, shape, at, turned(facing: azimuth), cuts: cuts)
            forms[i].restOnGround()
            if i > 0 { forms[i].transform.position.y += rng.value(0...0.18) }
        }
    }

    private mutating func boards() {
        let n = rng.integer(l.forms), yaw = rng.value(l.turn) * (rng.chance(0.5) ? 1 : -1), q = Transform.yaw(yaw)
        /// Boards side by side from `x`, starting around `z`. Returns where the next one could start.
        func row(_ count: Int, x: Double, length: ClosedRange<Double>, slide: Double, across: Bool, z: Double) -> Double {
            var at = x
            let isEven = rng.chance(0.35), width = rng.value(0.08...0.22), gap = rng.value(0.06...0.14), step = rng.value(-slide...slide)
            for i in 0..<count {
                let w = isEven ? width : rng.value(0.07...0.26), long = rng.value(length)
                let along = z + (isEven ? step * (Double(i) - Double(count - 1) / 2) : rng.value(-slide...slide)), middle = at + w / 2
                let place = across ? V3(along + long / 2, 0.012, middle) : V3(middle, 0.012, along)
                add("Board \(forms.count + 1)", .box(size: across ? V3(long, 0.024, w) : V3(w, 0.024, long)), q.act(place), q)
                at += w + (isEven ? gap : rng.value(0.05...0.18))
            }
            return at
        }
        // Two sets at a right angle would have two far points, so in perspective all boards run one way.
        if l.isOrthographic, n > 4, rng.chance(0.5) {
            let first = rng.integer(2...(n - 2)), end = row(first, x: 0, length: 1.1...1.5, slide: 0.08, across: false, z: 0)
            _ = row(n - first, x: rng.value(-0.6 ... -0.3), length: 0.7...1.3, slide: 0.06, across: true, z: end + 0.08)
        } else {
            _ = row(n, x: 0, length: rng.chance(0.4) ? 0.7...1.7 : 1.25...1.65, slide: rng.value(0.04...0.32), across: false, z: 0)
        }
    }

    private mutating func sticks() {
        for i in 0..<rng.integer(l.forms) {
            let at = V3(rng.value(-0.35...0.35), 0.03 + Double(i) * 0.055, rng.value(-0.3...0.3))
            add("Stick", .box(size: V3(0.05, 0.05, rng.value(0.9...1.4))), at, Transform.yaw(rng.value(0...180)))
        }
    }

    private mutating func discs() {
        let n = rng.integer(l.forms), lean = simd_quatd(angle: rng.value(l.tilt).radians * (rng.chance(0.5) ? 1 : -1), axis: .zAxis), gap = 0.34, h = gap * Double(n - 1)
        for i in 0..<n {
            add("Disc \(i + 1)", .cylinder(radius: (rng.value(0.24...0.36) * 100).rounded() / 100, height: 0.02), lean.act(V3(0, gap * Double(i) - h / 2, 0)) + V3(0, h / 2 + 0.3, 0), lean)
        }
    }

    private mutating func posts() {
        let n = rng.integer(l.forms), gap = rng.value(0.75...0.95)
        for i in 0..<n { add("Post \(i + 1)", .box(size: V3(0.09, 0.9, 0.09)), V3(0, 0.45, 0.9 - gap * Double(i))) }
    }

    private mutating func tiles() {
        let n = rng.integer(l.forms), lightest = 84.0, darkest = 24.0
        for i in 0..<n {
            // Even steps in lightness, not in reflectance: that is how the eye counts them.
            let y = pow(((lightest + (darkest - lightest) * Double(i) / Double(n - 1)) + 16) / 116, 3)
            add("Block \(i + 1)", .box(size: V3(0.3, 0.42, 0.3)), V3((Double(i) - Double(n - 1) / 2) * 0.33, 0.21, 0), material: MaterialSpec(name: "Grey \(i + 1)", albedo: V3(y, y, y)))
        }
    }

    private mutating func room() {
        let w = rng.value(3.6...4.6), d = rng.value(3.6...4.6), h = 2.6, back = 1.2 - d
        add("Back wall", .box(size: V3(w + 0.2, h, 0.1)), V3(0, h / 2, back - 0.05))
        add("Left wall", .box(size: V3(0.1, h, d)), V3(-w / 2 - 0.05, h / 2, back + d / 2))
        add("Right wall", .box(size: V3(0.1, h, d)), V3(w / 2 + 0.05, h / 2, back + d / 2))
        let window = V3(rng.value(-0.9 ... -0.3), 1.55, back + 0.02)
        add("Window", .box(size: V3(1.1, 1.1, 0.04)), window, material: .paper)
        add("Door", .box(size: V3(0.04, 2.05, 0.9)), V3(w / 2 - 0.02, 1.025, back + d * 0.45))
        if drill.level > 1 {
            add("Cupboard", .box(size: V3(0.5, 1.7, 0.95)), V3(-w / 2 + 0.27, 0.85, back + d * 0.4))
            add("Rug", .box(size: V3(1.7, 0.02, 1.2)), V3(0.3, 0.01, back + d * 0.45))
        }
        if drill.level > 2 {
            // A table: top and legs.
            let at = V3(0.35, 0, back + d * 0.42), q = Transform.yaw(l.plane == .frontal ? 0 : rng.value(-25...25))
            add("Table top", .box(size: V3(1.2, 0.05, 0.75)), at + V3(0, 0.74, 0), q)
            for (x, z) in [(-0.54, -0.31), (0.54, -0.31), (-0.54, 0.31), (0.54, 0.31)] { add("Table leg", .box(size: V3(0.06, 0.715, 0.06)), at + q.act(V3(x, 0.3575, z)), q) }
        }
    }

    private mutating func street() {
        for side in [-1.0, 1] {
            var z = 1.5
            for _ in 0..<rng.integer(l.forms) {
                let depth = rng.value(4...6.5), h = rng.value(4.5...8), w = 4.0, x = side * (4.6 + w / 2)
                add("House", .box(size: V3(w, h, depth)), V3(x, h / 2, z - depth / 2))
                let face = x - side * (w / 2 + 0.02)
                add("Door", .box(size: V3(0.08, 2.2, 1)), V3(face, 1.1, z - depth * rng.value(0.25...0.4)))
                add("Window", .box(size: V3(0.08, 1.3, depth * 0.4)), V3(face, h - 1.6, z - depth * 0.55))
                z -= depth + (drill.level > 2 ? rng.value(0...1.2) : 0)
            }
            add("Pavement", .box(size: V3(1.3, 0.15, 30)), V3(side * 3.95, 0.075, -13))
        }
    }

    // MARK: People

    /// Small differences, so that no two variations of a preset are the same. The joints keep to their limits.
    private mutating func varied(_ pose: Pose, _ part: Cast.Part) -> Pose {
        var p = pose
        func nudge(_ j: Joint.Part, _ side: Side?, _ by: Double) {
            var a = p[j, side]
            a.bend += rng.value(-by...by)
            a.spread += rng.value(-by...by) * 0.6
            a.twist += rng.value(-by...by) * 0.6
            p[j, side] = a
        }
        switch part {
        case .body:
            for j in [Joint.Part.lumbar, .chest, .neck, .head] { nudge(j, nil, 5) }
            for s in Side.allCases { nudge(.shoulder, s, 7); nudge(.elbow, s, 8) }
        case .hand:
            for j in [Joint.Part.wrist, .index1, .middle1, .ring1, .little1] { nudge(j, .right, 3) }
        case .head:
            for j in [Joint.Part.neck, .head] { nudge(j, nil, 4) }
        }
        return p
    }

    private mutating func figures(_ c: Cast) {
        let n = rng.integer(l.forms), presets = c.part == .body ? PosePreset.bodies : c.part == .hand ? PosePreset.hands : PosePreset.heads
        let bodies = apart(c.bodies.shuffled(using: &rng).compactMap { id in BodyPreset.all.first { $0.id == id } }), poses = c.poses.shuffled(using: &rng).compactMap { id in presets.first { $0.id == id } }
        let turn = rng.value(l.turn) * (rng.chance(0.5) ? 1 : -1)
        let isMirrored = rng.chance(0.5)
        var edge = 0.0
        for i in 0..<n {
            let body = bodies[c.row == .bodies ? i % bodies.count : 0], preset = poses[c.row == .poses ? i % poses.count : 0]
            // Bodies are compared in exactly the same pose.
            var pose = n > 1 ? preset.pose : varied(preset.pose, c.part)
            if isMirrored { pose = pose.mirrored }
            var f = FormSpec(id: forms.count + 1, name: n > 1 ? (c.row == .bodies ? body.name : preset.name) : c.part == .body ? "Figure" : c.part == .hand ? "Hand" : "Head", shape: .box(size: V3(1, 1, 1)), transform: Transform(rotation: Transform.yaw(turn)), material: l.materials[0])
            switch c.part {
            case .body:
                let s = Poser(body.shape).settled(pose, on: isMirrored ? preset.contacts.map(\.mirrored) : preset.contacts)
                f.shape = .figure(FigureSpec(shape: body.shape, pose: s.pose))
                f.transform.position.y = s.pelvis.y
            case .hand: f.shape = .figure(FigureSpec(shape: body.shape, pose: pose, part: .hand(isMirrored ? .left : .right)))
            case .head: f.shape = .figure(FigureSpec(shape: body.shape, pose: pose, part: .bust))
            }
            if c.part != .body {
                if case .figure(let s) = f.shape, case .hand(let side) = s.part {
                    // Turned from the palm: at zero degrees it faces the viewer.
                    let palm = ResolvedFigure(s).segment("wrist.\(side.rawValue)").axes.act(.xAxis) * -side.sign
                    f.transform.quaternion = f.transform.quaternion * Transform.yaw(-atan2(palm.x, palm.z).degrees)
                }
                f.transform.quaternion = simd_quatd(angle: rng.value(l.tilt).radians * (rng.chance(0.5) ? 1 : -1), axis: .zAxis) * f.transform.quaternion
                f.restOnGround()
            }
            // Side by side with a little air.
            let x = f.localMesh(detail: 24).transformed(by: f.transform).positions.map { Double($0.x) }, lo = x.min() ?? 0, hi = x.max() ?? 0
            if i > 0 { f.transform.position.x += edge - lo + (hi - lo) * 0.12 + 0.02 }
            edge = f.transform.position.x + hi
            forms.append(f)
            if c.part == .body, let seat = preset.seat {
                let at = f.transform.position * V3(1, 0, 1) + f.transform.quaternion.act(V3(0, 0, -0.1))
                forms.append(FormSpec(id: forms.count + 1, name: "Seat", shape: .box(size: V3(0.46, seat, 0.42)), transform: Transform(position: at + V3(0, seat / 2, 0), rotation: f.transform.quaternion)))
            }
        }
    }

    private mutating func drapery(_ ids: [String]) {
        let turn = Transform.yaw(rng.value(l.turn) * (rng.chance(0.5) ? 1 : -1)), material = rng.pick(l.materials)
        for (i, f) in Drapes.forms(rng.pick(ids)).enumerated() {
            var g = f
            g.id = i + 1
            g.transform.position = turn.act(f.transform.position)
            g.transform.quaternion = turn * f.transform.quaternion
            if case .cloth = f.shape { g.material = material } else { g.material = .plaster }
            forms.append(g)
        }
    }

    /// Bodies next to each other should differ clearly: after the first, always the one that is furthest from those before.
    private func apart(_ bodies: [BodyPreset]) -> [BodyPreset] {
        guard var out = bodies.first.map({ [$0] }) else { return [] }
        func gap(_ a: BodyShape, _ b: BodyShape) -> Double { abs(a.sex - b.sex) * 0.6 + abs(a.build - b.build) + abs(a.height - b.height) + abs(a.muscle - b.muscle) * 0.5 + abs(a.age - b.age) * 0.4 }
        var rest = Array(bodies.dropFirst())
        while !rest.isEmpty {
            // Leave the very last ones out of the choice, so that the pairs vary.
            let i = rest.indices.prefix(max(3, rest.count - 2)).max { a, b in out.map { gap($0.shape, rest[a].shape) }.min()! < out.map { gap($0.shape, rest[b].shape) }.min()! }!
            out.append(rest.remove(at: i))
        }
        return out
    }

    private mutating func ages(_ ids: [String]) {
        let picked = ids.shuffled(using: &rng).prefix(rng.integer(l.forms)).map(Mannequin.age).sorted { $0.height < $1.height }, turn = Transform.yaw(rng.value(l.turn) * (rng.chance(0.5) ? 1 : -1))
        var x = 0.0
        for m in rng.chance(0.5) ? picked : picked.reversed() {
            let half = m.shoulders * m.head / 2 + 0.3 * m.head
            x += forms.isEmpty ? 0 : half
            add(m.name, .mannequin(m), V3(x, 0, 0), turn, material: l.materials[0])
            x += half + 0.12
        }
    }

    private mutating func stairs() {
        let n = rng.integer(l.forms), rise = 0.17, going = 0.27, w = 0.95, q = Transform.yaw(rng.value(l.turn) * (rng.chance(0.5) ? 1 : -1))
        for i in 0..<n {
            let h = rise * Double(i + 1)
            add("Step \(i + 1)", .box(size: V3(w, h, going)), q.act(V3(0, 0, -going * (Double(i) - Double(n - 1) / 2))) + V3(0, h / 2, 0), q)
        }
        if drill.level > 2 {
            // A ramp of the same slope beside the steps.
            add("Ramp", .wedge(size: V3(0.45, rise * Double(n), going * Double(n))), q.act(V3(w / 2 + 0.235, 0, 0)) + V3(0, rise * Double(n) / 2, 0), q)
        }
    }

    // MARK: Light and framing

    private mutating func light(_ s: inout SceneSpec, azimuth: Double, time: SunTime?) {
        if let time {
            s.setDaylight(true)
            if let id = s.lights.first(where: { if case .sun = $0.kind { true } else { false } })?.id { s.setSun(time, id: id) }
            return
        }
        guard s.lights.isEmpty else { return }
        let reach = max(ResolvedScene(s, detail: 12).extent, 0.1)
        for i in 0..<max(l.lights, 1) {
            let side = (azimuth + rng.value(l.lightSide) * (i == 0 ? (rng.chance(0.5) ? 1 : -1) : (lastSide > 0 ? -1 : 1))).radians, up = rng.value(l.lightHeight).radians
            if i == 0 { lastSide = sin(side - azimuth.radians) }
            var d = reach * 4.6, middle = V3(0, reach * 0.2, 0)
            if case .room = drill.setup { d = 1.9; middle = V3(0.2, 0.6, -1) } else if case .street = drill.setup { d = 40 }
            // A drill in lines gets light like that of an overcast sky, so that no shadow asks to be drawn: a very large
            // lamp, far enough behind the viewer to stay out of the picture.
            if !drill.showsShadows { d *= 3 }
            let at = middle + V3(cos(up) * sin(side), sin(up), cos(up) * cos(side)) * d
            // Lit to the same level whatever its distance; a second light is weaker, so that one still leads.
            let lumens = 16 * 4 * Double.pi * d * d * (i == 0 ? 1 : 0.4) * (drill.showsShadows ? 1 : 0.8), size = rng.value(l.lampSize)
            s.lights.append(LightSpec(id: i + 1, name: i == 0 ? "Lamp" : "Second lamp", kind: .lamp(position: at, radius: d * (drill.showsShadows ? size : 0.34), lumens: lumens), kelvin: (i == 0 ? rng.value(l.kelvin) : l.lights > 1 ? 7000 : 4000).rounded()))
        }
    }
    private var lastSide = 1.0

    /// Walks the camera until the group fills its share of the sheet, then centres it.
    private func frame(_ s: inout SceneSpec, shadows: Bool, moves: Bool) {
        var points = s.forms.flatMap(\.samplePoints)
        let mid = (points.reduce(points[0], simd_min) + points.reduce(points[0], simd_max)) / 2
        if shadows, let key = s.keyLight {
            points += points.compactMap { p in
                let d = key.isSun ? -key.place : p - key.place
                return d.y < -1e-3 ? p - d * (p.y / d.y) : nil
            }.filter { distance($0, mid) < 2.6 * ResolvedSize(s.forms).reach }
        }
        if moves {
            let direction = normalize(s.camera.position - s.camera.target)
            s.camera.target = mid
            s.camera.position = mid + direction * max(ResolvedSize(s.forms).reach * 6, 0.3)
        }
        for _ in 0..<(moves ? 14 : 1) {
            let p = Projector(s.camera), q = points.compactMap(p.project)
            guard let first = q.first else { return }
            let lo = q.reduce(first, simd_min), hi = q.reduce(first, simd_max), size = (hi - lo) / V2(p.aspect, 1)
            if moves {
                let r = s.camera.position - s.camera.target
                s.camera.position = s.camera.target + r * (size.max() / l.fill).clamped(0.6, 1.8)
            }
            s.camera.frame.offset += ((lo + hi) / 2 - V2(p.aspect, 1) / 2) * s.camera.frame.scale
        }
    }
}

private struct ResolvedSize {
    let reach: Double
    init(_ forms: [FormSpec]) {
        let p = forms.flatMap(\.samplePoints)
        reach = p.isEmpty ? 1 : max(length(p.reduce(p[0], simd_max) - p.reduce(p[0], simd_min)) / 2, 0.02)
    }
}
