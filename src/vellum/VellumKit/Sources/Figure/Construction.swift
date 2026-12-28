import Foundation
import Geometry
import simd

/// One simple form of a figure's construction: a row of rings, carried by the bones.
public struct Solid: Sendable, Identifiable {
    /// A cross-section: a centre and two half axes.
    public struct Ring: Sendable {
        public var centre: V3, u: V3, v: V3
        /// Width at the +v side compared with the -v side, for wedges.
        public var front = 1.0
        public init(_ centre: V3, _ u: V3, _ v: V3, front: Double = 1) {
            self.centre = centre
            self.u = u
            self.v = v
            self.front = front
        }
        func moved(_ q: simd_quatd, _ o: V3) -> Ring { Ring(o + q.act(centre), q.act(u), q.act(v), front: front) }
    }
    public enum Kind: Sendable { case round, square, ball }

    /// The mass, with its side: "thigh.L". Fingers add the number of the phalanx: "index.L.2".
    public var id: String
    public var mass: String
    public var kind: Kind
    public var rings: [Ring]
    /// How far the ends bulge, as a share of the end ring's smaller radius.
    public var dome: SIMD2<Double> = .zero
    /// Distance from the middle to the flat sides of the skull.
    public var slice: Double?
    var bones: [Int] = []

    public var axis: V3 {
        let d = rings[rings.count - 1].centre - rings[0].centre
        return length(d) > 1e-9 ? normalize(d) : normalize(cross(rings[0].u, rings[0].v))
    }
    public var centre: V3 { rings.reduce(.zero) { $0 + $1.centre } / Double(rings.count) }

    // MARK: Mesh

    public var mesh: Mesh {
        var m = Mesh()
        switch kind {
        case .ball:
            let r = rings[0], w = normalize(cross(r.u, r.v)) * -dome.x
            m.addPatch(64, 32) { s, t in
                let a = s * 2 * .pi, b = (t - 0.5) * .pi
                let p = r.u * cos(b) * cos(a) + r.v * cos(b) * sin(a) - w * sin(b)
                let n = r.u / dot(r.u, r.u) * cos(b) * cos(a) + r.v / dot(r.v, r.v) * cos(b) * sin(a) - w / dot(w, w) * sin(b)
                return (r.centre + p, normalize(n))
            }
            m = m.outward(from: r.centre)
            if let slice {
                let x = normalize(r.u)
                for s in [1.0, -1.0] { m = m.cut(by: CutPlane(normal: x * s, offset: dot(x * s, r.centre) + slice)) }
            }
            return m
        case .round:
            let n = 48
            var rows: [(ring: Ring, lean: Double)] = rings.map { ($0, 0) }
            // Rounded ends are more rings, getting smaller.
            func cap(_ r: Ring, _ next: Ring, _ k: Double) -> [(ring: Ring, lean: Double)] {
                guard k > 0 else { return [] }
                let out = normalize(r.centre - next.centre) * min(length(r.u), length(r.v)) * k
                return (1...6).map { i in let a = Double(i) / 6 * .pi / 2; return (Ring(r.centre + out * sin(a), r.u * max(cos(a), 1e-4), r.v * max(cos(a), 1e-4)), a) }
            }
            rows = cap(rings[0], rings[min(1, rings.count - 1)], dome.x).reversed() + rows + cap(rings[rings.count - 1], rings[max(0, rings.count - 2)], dome.y)
            var points: [[V3]] = rows.map { r in (0..<n).map { i in let a = Double(i) / Double(n) * 2 * .pi; return r.ring.centre + r.ring.u * cos(a) + r.ring.v * sin(a) } }
            if dot(cross(rows[0].ring.u, rows[0].ring.v), axis) < 0 { points = points.map { $0.reversed() } }
            var index: [[Int]] = []
            for (j, row) in points.enumerated() {
                index.append((0..<n).map { i in
                    let along = points[min(j + 1, points.count - 1)][i] - points[max(j - 1, 0)][i], around = row[(i + 1) % n] - row[(i + n - 1) % n]
                    let c = cross(around, along)
                    return m.addVertex(row[i], length(c) > 1e-14 ? normalize(c) : normalize(row[i] - centre))
                })
            }
            for j in 1..<points.count { for i in 0..<n {
                let k = (i + 1) % n
                m.addTriangle(index[j - 1][i], index[j - 1][k], index[j][k])
                m.addTriangle(index[j - 1][i], index[j][k], index[j][i])
            } }
            if dome.x == 0 { m.addPolygon(points[0].reversed(), normal: Self.normal(points[0].reversed())) }
            if dome.y == 0 { m.addPolygon(points[points.count - 1], normal: Self.normal(points[points.count - 1])) }
            return m
        case .square:
            var points = rings.map(Self.corners)
            if dot(Self.normal(points[0]), axis) < 0 { points = points.map { $0.reversed() } }
            for j in 1..<points.count { for i in 0..<4 {
                let k = (i + 1) % 4, q = [points[j - 1][i], points[j - 1][k], points[j][k], points[j][i]]
                m.addPolygon(q, normal: Self.normal(q))
            } }
            m.addPolygon(points[0].reversed(), normal: Self.normal(points[0].reversed()))
            m.addPolygon(points[points.count - 1], normal: Self.normal(points[points.count - 1]))
            return m
        }
    }

    static func corners(_ r: Ring) -> [V3] { [r.centre - r.u - r.v, r.centre + r.u - r.v, r.centre + r.u * r.front + r.v, r.centre - r.u * r.front + r.v] }
    private static func normal(_ p: [V3]) -> V3 {
        var a = V3.zero
        for i in p.indices { a += cross(p[i] - p[0], p[(i + 1) % p.count] - p[0]) }
        return length(a) > 1e-14 ? normalize(a) : .yAxis
    }

    // MARK: Distance

    /// Roughly how far a point lies outside the form.
    public func distance(_ p: F3) -> Float {
        if kind == .ball {
            let r = rings[0], d = p - r.centre.float, w = Float(dome.x)
            let ru = Float(length(r.u)), rv = Float(length(r.v)), ew = simd_normalize(simd_cross(r.u.float, r.v.float))
            let a = dot(d, r.u.float) / ru, b = dot(d, r.v.float) / rv, c = dot(d, ew)
            let k0 = length(F3(a / ru, b / rv, c / w)), k1 = length(F3(a / (ru * ru), b / (rv * rv), c / (w * w)))
            let round = k1 > 1e-9 ? k0 * (k0 - 1) / k1 : -min(ru, rv, w)
            return slice.map { max(round, abs(a) - Float($0)) } ?? round
        }
        var best = Float.infinity
        for i in 0..<(rings.count - 1) {
            let a = rings[i], b = rings[i + 1], ca = a.centre.float, along = b.centre.float - ca, l = length(along)
            guard l > 1e-6 else { continue }
            let w = along / l, s = dot(p - ca, w), t = simd_clamp(s / l, 0, 1), over = s < 0 ? -s : max(s - l, 0)
            let u = simd_mix(a.u.float, b.u.float, F3(repeating: t)), v = simd_mix(a.v.float, b.v.float, F3(repeating: t)), d = p - (ca + along * t)
            let ru = length(u), rv = length(v), x = dot(d, u) / ru, y = dot(d, v) / rv
            var f: Float
            if kind == .square {
                let front = Float(a.front) + Float(b.front - a.front) * t, half = ru * (1 + (front - 1) * simd_clamp(y / rv * 0.5 + 0.5, 0, 1)), soft = min(half, rv) * 0.45
                let q = F3(abs(x) - half + soft, abs(y) - rv + soft, over)
                f = length(simd_max(q, .zero)) + min(max(q.x, q.y), 0) - soft
            } else {
                // The end of a limb is rounded so that joints blend well.
                let r = min(ru, rv) * 0.8, k0 = length(F3(x / ru, y / rv, over / r)), k1 = length(F3(x / (ru * ru), y / (rv * rv), over / (r * r)))
                f = k1 > 1e-9 ? k0 * (k0 - 1) / k1 : -min(ru, rv)
            }
            if f.isNaN { f = .infinity }
            best = min(best, f)
        }
        return best
    }

    var box: (lo: F3, hi: F3) {
        var lo = F3(repeating: .infinity), hi = -lo
        for r in rings {
            var e = V3(abs(r.u.x) + abs(r.v.x), abs(r.u.y) + abs(r.v.y), abs(r.u.z) + abs(r.v.z))
            if kind == .ball { e = simd_max(e, V3(repeating: dome.x)) }
            lo = simd_min(lo, (r.centre - e).float)
            hi = simd_max(hi, (r.centre + e).float)
        }
        return (lo, hi)
    }
}

extension Mesh {
    /// Turns all triangles and normals away from a point inside a convex form.
    fileprivate func outward(from c: V3) -> Mesh {
        var m = self
        for i in m.positions.indices where dot(m.normals[i], m.positions[i] - c.float) < 0 { m.normals[i] = -m.normals[i] }
        for t in 0..<triangleCount {
            let a = positions[Int(indices[t * 3])], b = positions[Int(indices[t * 3 + 1])], d = positions[Int(indices[t * 3 + 2])]
            if dot(cross(b - a, d - a), a - c.float) < 0 { m.indices.swapAt(t * 3 + 1, t * 3 + 2) }
        }
        return m
    }
}

/// The construction forms of one body at rest, measured on its skin.
struct SolidSet: Sendable {
    /// Rings are kept in the space of their bones.
    let solids: [Solid]

    init(_ skeleton: Skeleton, vertices: [F3], map: AnatomyMap = .shared, anatomy: Anatomy = .shared) {
        let model = skeleton.model, rest = skeleton.posed(atRest: true)
        func seg(_ n: String) -> Segment { skeleton.segment(n, in: rest) }
        func bone(_ n: String) -> Int { skeleton.boneIndex(n) }
        func mark(_ id: String, _ side: Side? = nil) -> V3 { map.marks.first { $0.id == id && (side == nil || $0.side == side || $0.side == nil) }!.point.on(vertices).double }
        let big = seg("head").origin.y - seg("root").origin.y, unit = big / 0.69

        /// Extent of the skin of some bones in one bone's space, in a slab across one axis.
        func extent(_ bones: [String], _ s: Segment, axis: Int, at c: Double, half: Double, share: Float = 0.5, side: String = "") -> (lo: V3, hi: V3) {
            let patch = model.patch(bones, side: side, share: share)
            var lo = V3(repeating: .infinity), hi = -lo
            // Where the edges of the mesh cross the middle of the slab: vertices alone can miss the widest place.
            let local = patch.vertices.map { s.inverse(vertices[$0].double) }
            for e in patch.edges {
                let a = local[e.x], b = local[e.y]
                guard (a[axis] < c) != (b[axis] < c), abs(a[axis] - c) < 0.1 else { continue }
                let p = a + (b - a) * ((c - a[axis]) / (b[axis] - a[axis]))
                lo = simd_min(lo, p)
                hi = simd_max(hi, p)
            }
            for wide in [1.0, 2, 4, 10] where !(lo.x < hi.x) {
                for p in local {
                    guard abs(p[axis] - c) < half * unit * wide else { continue }
                    lo = simd_min(lo, p)
                    hi = simd_max(hi, p)
                }
            }
            return lo.x < hi.x ? (lo, hi) : (V3(repeating: -0.02), V3(repeating: 0.02))
        }
        /// Front and back of the trunk on the middle line.
        func middle(_ y: Double) -> (front: Double, back: Double) {
            var f = -Double.infinity, b = Double.infinity
            for v in vertices where abs(v.x) < 0.012 && abs(Double(v.y) - y) < 0.015 * unit { f = max(f, Double(v.z)); b = min(b, Double(v.z)) }
            return f > b ? (f, b) : (0.1, -0.08)
        }
        var out: [Solid] = []
        func add(_ mass: String, part id: String? = nil, _ kind: Solid.Kind, dome: SIMD2<Double> = .zero, slice: Double? = nil, _ rings: [(String, Solid.Ring)]) {
            out.append(Solid(id: id ?? mass, mass: mass, kind: kind, rings: rings.map(\.1), dome: dome, slice: slice, bones: rings.map { bone($0.0) }))
        }
        /// A ring given in the figure's space at rest.
        func own(_ b: String, _ r: Solid.Ring) -> (String, Solid.Ring) { let s = seg(b), q = s.axes.inverse; return (b, Solid.Ring(q.act(r.centre - s.origin), q.act(r.u), q.act(r.v), front: r.front)) }

        for part in anatomy.parts { for m in part.masses { for side in m.paired == true ? [Side.left, .right] : [nil] as [Side?] {
            let s = side.map { "." + $0.rawValue } ?? "", id = m.id + s, x = side?.sign ?? 1, p = m.primitive, w = p.width ?? 1, d = p.depth ?? 1
            switch p.kind {
            case "ball":
                let crown = mark("crown"), brow = mark("brow"), back = mark("skullback"), up = crown.y - brow.y, deep = (brow.z - back.z) / 2 * d
                let e = extent(["head"], seg("head"), axis: 1, at: brow.y - seg("head").origin.y + 0.03 * unit, half: 0.02)
                add(id, .ball, dome: SIMD2(up, up), slice: (e.hi.x - e.lo.x) / 2 * w, [own("head", Solid.Ring(V3(0, brow.y, (brow.z + back.z) / 2), V3((up + deep) / 2 * 0.96, 0, 0), V3(0, 0, deep)))])
            case "jaw":
                let brow = mark("brow"), nose = mark("nosebase"), mouth = mark("mouth"), chin = mark("chin"), ear = mark("ear", .left), corner = mark("jawcorner", .left)
                let e = extent(["head"], seg("head"), axis: 1, at: brow.y - seg("head").origin.y - 0.01 * unit, half: 0.012), half = min(e.hi.x, ear.x) * w
                // The upper corners of the face lie on the ball, so that the jaw grows out of it at the brow.
                let back = mark("skullback"), deep = (brow.z - back.z) / 2 * 0.95, round = (mark("crown").y - brow.y + deep) / 2 * 0.96
                let turn = min(half * 0.62 / round, 0.95), top = (brow.z + back.z) / 2 + deep * (1 - turn * turn).squareRoot()
                func ring(_ y: Double, _ back: Double, _ front: Double, _ hx: Double, _ k: Double) -> (String, Solid.Ring) {
                    own("head", Solid.Ring(V3(0, y, (back + front) / 2), V3(hx, 0, 0), V3(0, 0, (front - back) / 2), front: k))
                }
                add(id, .square, [
                    ring(brow.y, ear.z, top - 0.002 * unit, half, 0.62),
                    ring(nose.y + 0.024 * unit, ear.z + 0.002, chin.z - 0.001 * unit, half * 0.95, 0.62),
                    ring(mouth.y, corner.z, chin.z - 0.002 * unit, max(corner.x * 0.96, half * 0.7), 0.5),
                    ring(chin.y + 0.002, corner.z + (chin.z - corner.z) * 0.42, chin.z - 0.004 * unit, half * 0.44, 0.66)])
            case "neck":
                let pit = mark("pit"), c7 = mark("c7"), neck = seg("neck02"), e = extent(["neck"], neck, axis: 1, at: 0.005, half: 0.01), mouth = mark("mouth")
                let hx = (e.hi.x - e.lo.x) / 2 * w, hz = (e.hi.z - e.lo.z) / 2 * d, zc = neck.origin.z + (e.hi.z + e.lo.z) / 2
                let base = (pit + c7) / 2, up = mouth.y + 0.01 * unit, lean = (zc - base.z) / max(neck.origin.y - base.y, 0.01)
                add(id, .round, [
                    own("spine01", Solid.Ring(V3(0, base.y, base.z), V3(hx * 1.08, 0, 0), (pit - c7) / 2 * d)),
                    own("neck02", Solid.Ring(V3(0, neck.origin.y + 0.005, zc), V3(hx, 0, 0), V3(0, hz * 0.15, hz))),
                    own("head", Solid.Ring(V3(0, up, zc + min(lean, 0.6) * (up - neck.origin.y)), V3(hx * 0.96, 0, 0), V3(0, hz * 0.1, hz * 0.94)))])
            case "egg":
                let pit = mark("pit"), c7 = mark("c7"), end = mark("sternum")
                let top = (pit.y + c7.y) / 2 + 0.008 * unit, low = end.y - (pit.y - end.y) * 0.7, widest = p.widest ?? 0.42, wide = low + (top - low) * widest
                let e = extent(["spine01", "spine02", "spine03"], seg("spine01"), axis: 1, at: wide - seg("spine01").origin.y, half: 0.015, share: 0.6)
                let a = middle(low + (top - low) * 0.25), b = middle(low + (top - low) * 0.75), hx = (e.hi.x - e.lo.x) / 2 * w, hz = max(a.front - a.back, b.front - b.back) / 2 * d
                add(id, .round, dome: .zero, (0...16).map { k in
                    let t = Double(k) / 16, y = low + (top - low) * t, q = t < widest ? (widest - t) / widest : (t - widest) / (1 - widest)
                    // A fuller curve below, a more pointed one above.
                    let f = max(pow(max(1 - pow(q, t < widest ? 2.4 : 2.1), 0), 0.5), 0.02)
                    let z = simd_mix((a.front + a.back) / 2, (b.front + b.back) / 2, (t - 0.25) * 2)
                    return own("spine01", Solid.Ring(V3(0, y, z), V3(hx * f, 0, 0), V3(0, 0, hz * f)))
                })
            case "waist":
                let crest = mark("crest", .left), chest = seg("spine02"), mid = seg("spine03")
                let e2 = extent(["spine", "root", "pelvis"], mid, axis: 1, at: 0.005, half: 0.012), e3 = extent(["spine"], chest, axis: 1, at: 0, half: 0.012), e1 = extent(["spine", "root", "pelvis", "upperleg"], seg("root"), axis: 1, at: crest.y - 0.02 * unit, half: 0.012)
                func ring(_ b: String, _ e: (lo: V3, hi: V3), _ y: Double) -> (String, Solid.Ring) { (b, Solid.Ring(V3(0, y, (e.lo.z + e.hi.z) / 2), V3((e.hi.x - e.lo.x) / 2 * w, 0, 0), V3(0, 0, (e.hi.z - e.lo.z) / 2 * d))) }
                // It grows out of the top of the pelvis box, so its lower end is a little smaller than the box.
                var low = ring("root", e1, crest.y - 0.03 * unit)
                low.1.u *= 0.84
                low.1.v *= 0.84
                add(id, .round, [low, ring("spine03", e2, 0.005), ring("spine02", e3, 0.0)])
            case "pelvis":
                let crest = mark("crest", .left), pubis = mark("pubis"), top = crest.y + 0.002, low = pubis.y - 0.024 * unit, y = (top + low) / 2
                let a = middle(y), e = extent(["spine", "root", "pelvis", "upperleg"], seg("root"), axis: 1, at: top - 0.01 * unit, half: 0.015)
                let hx = (e.hi.x - e.lo.x) / 2 * w, hz = (a.front - a.back) / 2 * d, c = V3(0, y, (a.front + a.back) / 2), q = simd_quatd(angle: (p.tilt ?? 0).radians, axis: .xAxis), half = (top - low) / 2
                add(id, .square, [
                    own("root", Solid.Ring(c + q.act(V3(0, -half, 0)), V3(hx * 0.86, 0, 0), q.act(V3(0, 0, hz * 0.88)))),
                    own("root", Solid.Ring(c + q.act(V3(0, half, 0)), V3(hx * 1.06, 0, 0), q.act(V3(0, 0, hz))))])
            case "breast":
                let tip = mark("nipple", side), egg = out.first { $0.id == "ribcage" }!, spine = seg("spine01")
                // How far the skin stands out from the egg.
                let ring = egg.rings.min { abs($0.centre.y + spine.origin.y - tip.y) < abs($1.centre.y + spine.origin.y - tip.y) }!
                let k = (tip.x - spine.origin.x) / length(ring.u), front = spine.origin.z + ring.centre.z + length(ring.v) * max(1 - k * k, 0.1).squareRoot()
                let out1 = tip.z - front
                if out1 > 0.022 * unit {
                    let r = (out1 * 0.5 + 0.026 * unit).clamped(0.03, 0.08), towards = normalize(V3(0.38 * x, 0.02, 1))
                    let c = spine.inverse(tip - towards * r * 0.97 + V3(0, 0.004, 0))
                    add(id, .ball, dome: SIMD2(r, r), [("spine01", Solid.Ring(c, V3(r, 0, 0), V3(0, 0, r)))])
                }
            case "buttock":
                let hip = seg("upperleg01" + s), e = extent(["root", "pelvis", "upperleg01"].map { $0 == "root" ? $0 : $0 + s }, seg("root"), axis: 1, at: hip.origin.y - 0.03 * unit, half: 0.02)
                let r = min((hip.origin.z - e.lo.z) * 0.86, 0.12), c = V3(hip.origin.x * 0.72, hip.origin.y - 0.035 * unit, e.lo.z + r)
                add(id, .ball, dome: SIMD2(r, r), [own("root", Solid.Ring(c, V3(r * 0.95, 0, 0), V3(0, 0, r)))])
            case "shoulder":
                let arm = seg("upperarm02" + s), l = distance(arm.origin, seg("lowerarm01" + s).origin), total = distance(seg("upperarm01" + s).origin, seg("lowerarm01" + s).origin)
                let e = extent(["upperarm01" + s, "upperarm02" + s], arm, axis: 1, at: -l * 0.2, half: 0.012), r = ((e.hi.x - e.lo.x) + (e.hi.z - e.lo.z)) / 4 * 1.2 * w
                add(id, .ball, dome: SIMD2(r * 1.06, r * 1.06), [("upperarm01" + s, Solid.Ring(V3(0, -total * 0.07, (e.lo.z + e.hi.z) / 4), V3(r, 0, 0), V3(0, 0, r)))])
            case "limb":
                let from = p.from! + s, to = p.to! + s, tail = (p.tail ?? p.from!) + s, l = distance(seg(from).origin, seg(to).origin), own1 = m.bones.map { $0 + s }
                add(id, .round, p.stations!.enumerated().map { i, t in
                    // The lower half of a limb twists with its own bone.
                    let b = i == 0 && p.from!.hasPrefix("lower") ? from : tail, g = seg(b), skipped = l - distance(g.origin, seg(to).origin)
                    let e = extent(own1, g, axis: 1, at: -(l * t.y - skipped), half: 0.01, share: 0.45)
                    return (b, Solid.Ring(V3((e.lo.x + e.hi.x) / 2, -(l * t.x - skipped), (e.lo.z + e.hi.z) / 2), V3((e.hi.x - e.lo.x) / 2 * w, 0, 0), V3(0, 0, (e.hi.z - e.lo.z) / 2 * w)))
                })
            case "yoke":
                let pit = mark("pit"), c7 = mark("c7"), tip = mark("acromion", side), neck = extent(["neck"], seg("neck02"), axis: 1, at: 0.005, half: 0.01), hx = (neck.hi.x - neck.lo.x) / 2, r = 0.042 * unit
                add(id, .round, dome: SIMD2(0.8, 0.8), [
                    own("spine01", Solid.Ring(V3(x * hx * 0.45, (pit.y + c7.y) / 2 + 0.006 * unit, (pit.z + c7.z) / 2 - 0.008), V3(0, r * 0.95, 0), V3(0, 0, (pit.z - c7.z) / 2 * 0.85))),
                    own("shoulder01" + s, Solid.Ring(V3(tip.x * 0.88, tip.y - r * 0.95, seg("upperarm01" + s).origin.z - 0.004), V3(0, r * 0.95, 0), V3(0, 0, r * 1.15)))])
            case "palm", "mitten":
                let hand = seg("wrist" + s), k = distance(seg("finger3-1" + s).origin, hand.origin), skin = ["wrist" + s] + (1...4).map { "metacarpal\($0)" + s }
                let e1 = extent(skin + ["lowerarm02" + s], hand, axis: 1, at: -k * 0.08, half: 0.008), e2 = extent(skin + ["finger2-1" + s, "finger3-1" + s, "finger4-1" + s, "finger5-1" + s], hand, axis: 1, at: -k * 0.86, half: 0.008)
                func ring(_ e: (lo: V3, hi: V3), _ y: Double, _ kx: Double, _ kz: Double) -> Solid.Ring { Solid.Ring(V3((e.lo.x + e.hi.x) / 2, y, (e.lo.z + e.hi.z) / 2), V3(0, 0, (e.hi.z - e.lo.z) / 2 * kz), V3((e.hi.x - e.lo.x) / 2 * kx, 0, 0)) }
                let knuckles = ring(e2, -k * 1.02, d * 0.92, w)
                if p.kind == "palm" { add(id, .square, [("wrist" + s, ring(e1, 0, d, w)), ("wrist" + s, knuckles)]) } else {
                    let f2 = seg("finger3-2" + s), f3 = seg("finger3-3" + s), tip = distance(f2.origin, f3.origin) * 1.9, half = length(knuckles.u), thick = length(knuckles.v), z = knuckles.centre.z
                    add(id, .square, [("wrist" + s, knuckles), ("finger3-2" + s, Solid.Ring(V3(0, 0, z), V3(0, 0, half * 0.94), V3(thick * 0.72, 0, 0))), ("finger3-2" + s, Solid.Ring(V3(0, -distance(f2.origin, f3.origin), z * 0.9), V3(0, 0, half * 0.84), V3(thick * 0.6, 0, 0))), ("finger3-3" + s, Solid.Ring(V3(0, -tip * 0.52, z * 0.8), V3(0, 0, half * 0.62), V3(thick * 0.46, 0, 0)))])
                }
            case "finger":
                let f = ["thumb", "index", "middle", "ring", "little"].firstIndex(of: m.id)! + 1
                var lengths: [Double] = [], sizes: [(V2, V2)] = []
                for k in 1...3 {
                    let b = "finger\(f)-\(k)" + s, g = seg(b)
                    let l = k < 3 ? distance(g.origin, seg("finger\(f)-\(k + 1)" + s).origin) : -extent([b], g, axis: 1, at: -0.02, half: 0.05, share: 0.6).lo.y
                    // The base of a finger is hidden in the web, so it is measured further out.
                    let e = extent([b], g, axis: 1, at: -l * (k == 1 ? 0.72 : 0.5), half: 0.004, share: 0.55)
                    lengths.append(l)
                    sizes.append((V2(e.lo.x + e.hi.x, e.lo.z + e.hi.z) / 2, V2(e.hi.x - e.lo.x, e.hi.z - e.lo.z) / 2 * w))
                }
                for k in 1...3 {
                    let b = "finger\(f)-\(k)" + s, h = sizes[k - 1], n = k < 3 ? sizes[k] : (h.0, h.1 * 0.8), before = k > 1 ? sizes[k - 2] : (h.0, h.1 * 1.08)
                    let a = (before.1 + h.1) / 2, z = (h.1 + n.1) / 2, round = k == 3 ? min(z.x, z.y) * 0.8 : 0
                    // The thumb's base is a mass of its own that starts at the wrist.
                    let isBase = f == 1 && k == 1, back = isBase ? lengths[0] * 0.3 : 0
                    add(id, part: "\(id).\(k)", .round, dome: SIMD2(isBase ? 0.7 : 0, k == 3 ? 0.8 : 0), [(b, Solid.Ring(V3(h.0.x, back, h.0.y), V3(a.x, 0, 0), V3(0, 0, a.y))), (b, Solid.Ring(V3(h.0.x, -(lengths[k - 1] - round), h.0.y), V3(z.x, 0, 0), V3(0, 0, z.y)))])
                }
            case "foot", "toes":
                let foot = seg("foot" + s), toe = seg("toe3-1" + s), skin = ["foot" + s, "lowerleg02" + s], rear = extent(["foot" + s], foot, axis: 1, at: -0.03 * unit, half: 0.1, share: 0.5).lo.z
                let sole = extent(["foot" + s], foot, axis: 2, at: 0.02, half: 0.2).lo, front = foot.inverse(toe.origin).z
                func ring(_ z: Double, _ top: Double, _ bones: [String], k: Double = 1) -> Solid.Ring {
                    let e = extent(bones, foot, axis: 2, at: z, half: 0.008, share: 0.4, side: s), hy = (top - sole.y) / 2
                    return Solid.Ring(V3((e.lo.x + e.hi.x) / 2, sole.y + hy, z), V3((e.hi.x - e.lo.x) / 2 * w * k, 0, 0), V3(0, hy, 0), front: 0.8)
                }
                let ball = extent(["foot", "toe"], foot, axis: 2, at: front, half: 0.008, share: 0.4, side: s)
                if p.kind == "foot" {
                    add(id, .square, [("foot" + s, ring(rear + 0.008 * unit, sole.y + 0.045 * unit, skin, k: 0.95)), ("foot" + s, ring(0.012 * unit, 0.012 * unit, ["foot" + s])), ("foot" + s, ring(front, min(ball.hi.y, sole.y + 0.045 * unit), ["foot", "toe"]))])
                } else {
                    var a = ring(front, min(ball.hi.y, sole.y + 0.045 * unit), ["foot", "toe"]), b = a
                    let far = vertices.indices.filter { v in (Int(model.skinStart[v])..<Int(model.skinStart[v + 1])).contains { model.skinWeights[$0] > 0.5 && model.boneNames[Int(model.skinBones[$0])].hasPrefix("toe") && model.boneNames[Int(model.skinBones[$0])].hasSuffix(s) } }.map { foot.inverse(vertices[$0].double).z }.max() ?? front + 0.06
                    b.centre = V3(a.centre.x - x * 0.004, sole.y + 0.009 * unit, far - 0.004)
                    b.u *= 0.86
                    b.v = V3(0, 0.009 * unit, 0)
                    a.centre = foot.point(a.centre)
                    b.centre = foot.point(b.centre)
                    let move = foot.axes
                    a.u = move.act(a.u); a.v = move.act(a.v); b.u = move.act(b.u); b.v = move.act(b.v)
                    add(id, .square, [own("foot" + s, a), own("toe3-1" + s, b)])
                }
            default: break
            }
        } } }
        solids = out
    }

    func posed(_ p: Skeleton.Posed) -> [Solid] {
        solids.map { s in
            var t = s
            t.rings = zip(s.rings, s.bones).map { $0.moved(p.axes[$1], p.heads[$1]) }
            return t
        }
    }
}

extension FigureSpec {
    /// The construction forms of a figure, without working out its skin. The last answer is kept: they are asked for one by one.
    public func solids() -> [Solid] {
        Self.last.get(self) {
            let rest = RestBody.of(shape, .shared)
            return ResolvedFigure.chosen(rest.construction.posed(rest.skeleton.posed(pose)), part)
        }
    }
    private final class Last: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: (FigureSpec, [Solid])?
        func get(_ s: FigureSpec, _ make: () -> [Solid]) -> [Solid] {
            lock.lock()
            defer { lock.unlock() }
            if let kept, kept.0 == s { return kept.1 }
            let new = make()
            kept = (s, new)
            return new
        }
    }
    private static let last = Last()
}

extension ResolvedFigure {
    /// The construction forms in this pose. A hand has all its fingers; a whole body has mittens.
    public func solids() -> [Solid] { Self.chosen(construction.posed(posed), spec.part) }

    static func chosen(_ all: [Solid], _ part: FigureSpec.Part) -> [Solid] {
        return all.filter { s in
            let base = s.mass.split(separator: ".")[0]
            let isFinger = ["index", "middle", "ring", "little"].contains(base)
            switch part {
            case .body: return !isFinger
            case .hand(let side): return s.mass.hasSuffix("." + side.rawValue) && (isFinger || ["thumb", "palm", "forearm"].contains(base))
            case .bust: return ["cranium", "jaw", "neck", "yoke", "ribcage", "shoulder"].contains(base)
            }
        }
    }
}
