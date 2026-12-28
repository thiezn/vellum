import Figure
import Geometry
import Foundation
import simd
import Synchronization

extension FormShape {
    /// Builds the mesh in local space. `detail` is the number of segments around a full circle.
    public func mesh(detail: Int = 96) -> Mesh {
        var m = Mesh()
        switch self {
        case .box(let s): m.addBox(s)

        case .sphere(let r): m.addEllipsoid(V3(r, r, r), detail)
        case .ellipsoid(let radii): m.addEllipsoid(radii, detail)

        case .cylinder(let r, let h): m.addTurned([ProfilePoint(0, -h / 2), ProfilePoint(r, -h / 2, corner: true), ProfilePoint(r, h / 2, corner: true), ProfilePoint(0, h / 2)], detail)

        case .cone(let r, let top, let h):
            var profile = [ProfilePoint(0, -h / 2), ProfilePoint(r, -h / 2, corner: true)]
            profile += top > 1e-6 ? [ProfilePoint(top, h / 2, corner: true), ProfilePoint(0, h / 2)] : [ProfilePoint(0, h / 2)]
            m.addTurned(profile, detail)

        case .lathe(let profile): m.addTurned(profile.rounded(steps: max(2, detail / 16)), detail)
        case .prop(let kind): return kind.mesh
        case .mass(let f, let id): 
            return f.cuts.reduce(f.solids().first { $0.id == id }?.mesh ?? Mesh()) { $0.cut(by: $1) }
        case .mannequin(let m): return m.mesh(detail: detail)
        case .cloth(let c): return c.mesh(detail: detail)
        case .blendedFigure(let f): return ResolvedFigure(f).blended()
        case .figure(let f): return ResolvedFigure(f).mesh(smoothing: detail > 64 ? 1 : 0)

        case .bevelledBox(let s, let bevel):
            // A box with its twelve edges planed off by `b` along each face. Built corner by corner, because the
            // planed faces meet in exact points.
            let h = s / 2, b = min(bevel, min(s.x, min(s.y, s.z)) * 0.45)
            for axis in 0..<3 {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                for side in [-1.0, 1] {
                    var n = V3.zero
                    n[axis] = side
                    m.addConvexFace([(-1.0, -1.0), (-1, 1), (1, 1), (1, -1)].map { a, c in
                        var p = V3.zero
                        p[axis] = side * h[axis]
                        p[u] = a * (h[u] - b)
                        p[v] = c * (h[v] - b)
                        return p
                    }, normal: n)
                    // The planed edge between this axis and the next, running along the third.
                    for other in [-1.0, 1] {
                        var n = V3.zero
                        n[axis] = side
                        n[u] = other
                        m.addConvexFace([-1.0, 1].flatMap { end in
                            [(0.0, b, b), (b, 0, b), (b / 2, b / 2, b / 2)].map { da, du, dv in
                                var p = V3.zero
                                p[axis] = side * (h[axis] - da)
                                p[u] = other * (h[u] - du)
                                p[v] = end * (h[v] - dv)
                                return p
                            }
                        }, normal: normalize(n))
                    }
                }
            }

        case .wedge(let s):
            let h = s / 2
            let a = V3(-h.x, -h.y, h.z), b = V3(h.x, -h.y, h.z), c = V3(h.x, -h.y, -h.z), d = V3(-h.x, -h.y, -h.z)
            let e = V3(h.x, h.y, -h.z), f = V3(-h.x, h.y, -h.z)
            m.addPolygon([a, b, e, f], normal: normalize(V3(0, s.z, s.y)))
            m.addPolygon([d, c, b, a], normal: -.yAxis)
            m.addPolygon([c, d, f, e], normal: -.zAxis)
            m.addPolygon([b, c, e], normal: .xAxis)
            m.addPolygon([d, a, f], normal: -.xAxis)

        case .bentBox(let s, let degrees):
            m.addBox(s, segments: max(8, Int(Double(detail) * abs(degrees) / 360 + 8)))
            m.bend(length: s.y, degrees: degrees)

        case .bentCylinder(let r, let h, let degrees):
            let steps = max(8, Int(Double(detail) * abs(degrees) / 360 + 8))
            m.addPatch(detail, steps) { u, v in
                let a = turn(u), n = V3(a.sin, 0, a.cos)
                return (n * r + V3(0, (v - 0.5) * h, 0), n)
            }
            m.addDisc(radius: r, height: h / 2, up: true, detail)
            m.addDisc(radius: r, height: -h / 2, up: false, detail)
            m.bend(length: h, degrees: degrees)

        case .torus(let r, let tube, let degrees):
            let sweep = degrees.radians
            func ring(_ u: Double) -> V3 {
                let a = turn(degrees / 360 * (u - 0.5))
                return V3(a.cos, 0, -a.sin)
            }
            m.addPatch(max(12, Int(Double(detail) * degrees / 360)), max(16, detail / 2)) { u, v in
                let out = ring(u), a = turn(v), n = out * a.cos + V3(0, a.sin, 0)
                return (out * r + n * tube, n)
            }
            if degrees < 359.9 {
                for (u, sign) in [(0.0, -1.0), (1.0, 1.0)] {
                    let out = ring(u), tangent = V3(-sin(sweep * (u - 0.5)), 0, -cos(sweep * (u - 0.5))) * sign
                    let points = (0..<max(16, detail / 2)).map { i -> V3 in
                        let a = turn(Double(i) / Double(max(16, detail / 2)))
                        return out * r + (out * a.cos + V3(0, a.sin, 0)) * tube
                    }
                    var area = V3.zero
                    for i in points.indices { area += cross(points[i] - out * r, points[(i + 1) % points.count] - out * r) }
                    m.addPolygon(dot(area, tangent) > 0 ? points : points.reversed(), normal: tangent)
                }
            }
        }
        return m
    }

    /// A person, or part of one.
    public var isFigure: Bool { if case .figure = self { true } else { false } }

    /// Lowest and highest corner in local space. A figure's origin is its pelvis, so its box is not centred there.
    public var bounds: (V3, V3) { if case .figure(let f) = self { FigureSizes.shared.bounds(f) } else { (-size / 2, size / 2) } }

    /// Size of the shape's bounding box in local space.
    public var size: V3 {
        switch self {
        case .box(let s), .bevelledBox(let s, _), .wedge(let s): s
        case .sphere(let r): V3(2 * r, 2 * r, 2 * r)
        case .ellipsoid(let r): r * 2
        case .cylinder(let r, let h): V3(2 * r, h, 2 * r)
        case .cone(let r, let top, let h): V3(2 * max(r, top), h, 2 * max(r, top))
        case .figure(let f): { let b = FigureSizes.shared.bounds(f); return b.1 - b.0 }()
        case .lathe, .bentBox, .bentCylinder, .torus, .prop, .mass, .blendedFigure, .mannequin, .cloth:
            { let b = mesh(detail: 24).bounds; return (b.max - b.min).double }()
        }
    }

    public var displayName: String {
        switch self {
        case .box: "Box"
        case .sphere: "Sphere"
        case .ellipsoid: "Ellipsoid"
        case .cylinder: "Cylinder"
        case .cone(_, let top, _): top > 0 ? "Truncated cone" : "Cone"
        case .bevelledBox: "Bevelled box"
        case .wedge: "Ramp"
        case .bentBox: "Bent box"
        case .bentCylinder: "Bent cylinder"
        case .torus: "Ring"
        case .lathe: "Turned form"
        case .prop(let kind): kind.title
        case .mass(_, let id): Anatomy.shared.mass(id)?.name ?? "Form"
        case .blendedFigure: "Simplified body"
        case .mannequin(let m): m.name
        case .cloth: "Cloth"
        case .figure(let f): switch f.part { case .body: "Figure"; case .hand: "Hand"; case .bust: "Head" }
        }
    }
}

/// Sine and cosine of a whole turn times `t`, exact at the quarter turns so that seams and poles close perfectly.
private func turn(_ t: Double) -> (sin: Double, cos: Double) {
    let q = (t - t.rounded(.down)) * 4
    switch q {
    case 0: return (0, 1)
    case 1: return (1, 0)
    case 2: return (0, -1)
    case 3: return (-1, 0)
    default: return (sin(q * .pi / 2), cos(q * .pi / 2))
    }
}

/// The bounds of the last few figures: asked for on every frame, and a body takes milliseconds to work out.
private final class FigureSizes: Sendable {
    static let shared = FigureSizes()
    private let kept = Mutex<[(FigureSpec, (V3, V3))]>([])
    func bounds(_ f: FigureSpec) -> (V3, V3) {
        if let hit = kept.withLock({ $0.first { $0.0 == f }?.1 }) { return hit }
        let b = ResolvedFigure(f).mesh(smoothing: 0).bounds, size = (b.min.double, b.max.double)
        kept.withLock { k in k.append((f, size)); if k.count > 8 { k.removeFirst() } }
        return size
    }
}

extension Mesh {
    mutating func addBox(_ s: V3, segments: Int = 1) {
        let h = s / 2
        let faces: [(V3, V3, V3)] = [
            (.xAxis, -.zAxis, .yAxis), (-.xAxis, .zAxis, .yAxis),
            (.zAxis, .xAxis, .yAxis), (-.zAxis, -.xAxis, .yAxis),
            (.yAxis, .xAxis, -.zAxis), (-.yAxis, .xAxis, .zAxis),
        ]
        for (n, u, v) in faces {
            addPatch(1, abs(v.y) > 0.5 ? segments : 1) { a, b in ((n + u * (2 * a - 1) + v * (2 * b - 1)) * h, n) }
        }
    }

    /// A flat convex face with its corners in any order.
    mutating func addConvexFace(_ corners: [V3], normal: V3) {
        let centre = corners.reduce(.zero, +) / Double(corners.count), u = anyPerpendicular(to: normal), v = cross(normal, u)
        addPolygon(corners.sorted { atan2(dot($0 - centre, v), dot($0 - centre, u)) < atan2(dot($1 - centre, v), dot($1 - centre, u)) }, normal: normal)
    }

    mutating func addEllipsoid(_ r: V3, _ detail: Int) {
        addPatch(detail, detail / 2) { u, v in
            let a = turn(u), b = turn(v / 2 - 0.25)
            let n = V3(b.cos * a.sin, b.sin, b.cos * a.cos)
            return (n * r, normalize(n / r))
        }
    }

    mutating func addDisc(radius: Double, height: Double, up: Bool, _ detail: Int) {
        let n: V3 = up ? .yAxis : -.yAxis
        let centre = addVertex(V3(0, height, 0), n)
        for i in 0...detail {
            let a = turn(Double(i) / Double(detail))
            _ = addVertex(V3(a.sin * radius, height, a.cos * radius), n)
        }
        for i in 1...detail { up ? addTriangle(centre, centre + i, centre + i + 1) : addTriangle(centre, centre + i + 1, centre + i) }
    }

    /// Turns a profile around Y. The profile runs from the bottom up along the outside.
    mutating func addTurned(_ profile: [ProfilePoint], _ detail: Int) {
        guard profile.count > 1 else { return }
        func normal(_ i: Int) -> V2 {
            let d = V2(profile[i + 1].radius - profile[i].radius, profile[i + 1].height - profile[i].height)
            return normalize(V2(d.y, -d.x))
        }
        for i in 0..<(profile.count - 1) {
            let a = profile[i], b = profile[i + 1]
            guard hypot(b.radius - a.radius, b.height - a.height) > 1e-9 else { continue }
            let own = normal(i)
            var na = own, nb = own
            if !a.isCorner && i > 0 { na = normalize(own + normal(i - 1)) }
            if !b.isCorner && i + 2 < profile.count { nb = normalize(own + normal(i + 1)) }
            // Long smooth walls need rows so that bends and cuts stay accurate; flat caps do not.
            addPatch(detail, 1) { u, v in
                let t = turn(u), r = a.radius + (b.radius - a.radius) * v
                let n = normalize(na + (nb - na) * v)
                return (V3(t.sin * r, a.height + (b.height - a.height) * v, t.cos * r), V3(t.sin * n.x, n.y, t.cos * n.x))
            }
        }
    }

    /// Bends the Y axis into an arc towards +X, keeping the length of the centre line.
    mutating func bend(length: Double, degrees: Double) {
        guard abs(degrees) > 0.1 else { return }
        let radius = length / degrees.radians
        for i in positions.indices {
            let p = positions[i].double, n = normals[i].double
            let a = p.y / radius, c = cos(a), s = sin(a)
            positions[i] = V3(radius - (radius - p.x) * c, (radius - p.x) * s, p.z).float
            normals[i] = normalize(V3(n.x * c + n.y * s, -n.x * s + n.y * c, n.z)).float
        }
    }
}

extension FormShape {
    /// Place and direction along the centre line of a bent form, `t` from 0 at the foot to 1 at the top. Nil for straight forms.
    public func centreLine(at t: Double) -> (place: V3, direction: V3)? {
        let (length, degrees): (Double, Double)
        switch self {
        case .bentBox(let s, let d): (length, degrees) = (s.y, d)
        case .bentCylinder(_, let h, let d): (length, degrees) = (h, d)
        default: return nil
        }
        guard abs(degrees) > 0.1 else { return (V3(0, (t - 0.5) * length, 0), .yAxis) }
        let radius = length / degrees.radians, a = (t - 0.5) * length / radius
        return (V3(radius - radius * cos(a), radius * sin(a), 0), V3(sin(a), cos(a), 0))
    }
}

extension FormSpec {
    public func localMesh(detail: Int = 96) -> Mesh { cuts.reduce(shape.mesh(detail: detail)) { $0.cut(by: $1) } }

    /// Moves the form so that its lowest point touches the ground.
    public mutating func restOnGround() {
        transform.position.y -= Double(localMesh(detail: 48).transformed(by: transform).bounds.min.y)
    }
}

extension [ProfilePoint] {
    /// Runs a smooth curve through the points between corners (centripetal Catmull-Rom, which never loops).
    func rounded(steps: Int) -> [ProfilePoint] {
        guard count > 2 else { return self }
        func at(_ i: Int) -> V2 { V2(self[i].radius, self[i].height) }
        /// The curve ends at corners and where it meets the axis.
        func stops(_ i: Int) -> Bool { i == 0 || i == count - 1 || self[i].isCorner || self[i].radius == 0 }
        var out = [self[0]]
        for i in 0..<(count - 1) {
            let b = at(i), c = at(i + 1)
            let isFlat = self[i].radius == 0 || self[i + 1].radius == 0 || (stops(i) && stops(i + 1))
            if !isFlat && simd.distance(b, c) > 1e-9 {
                // Past an end, carry on in a straight line.
                let a = stops(i) ? b * 2 - c : at(i - 1), d = stops(i + 1) ? c * 2 - b : at(i + 2)
                let t1 = simd.distance(a, b).squareRoot(), t2 = t1 + simd.distance(b, c).squareRoot(), t3 = t2 + simd.distance(c, d).squareRoot()
                for k in 1..<steps {
                    let t = t1 + (t2 - t1) * Double(k) / Double(steps)
                    let p = mix(a, b, t: t / t1), q = mix(b, c, t: (t - t1) / (t2 - t1)), r = mix(c, d, t: (t - t2) / (t3 - t2))
                    let v = mix(mix(p, q, t: t / t2), mix(q, r, t: (t - t1) / (t3 - t1)), t: (t - t1) / (t2 - t1))
                    out.append(ProfilePoint(Swift.max(v.x, 0), v.y))
                }
            }
            out.append(self[i + 1])
        }
        return out
    }
}
