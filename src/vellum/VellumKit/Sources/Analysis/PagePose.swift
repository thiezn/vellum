import CoreGraphics
import Foundation
import Geometry
import simd

/// Sizes of paper, in metres, upright.
public enum Sheet: String, CaseIterable, Codable, Sendable, Identifiable {
    case a5, a4, a3, letter, tabloid
    public var id: Self { self }
    public var name: String { switch self { case .a5: "A5"; case .a4: "A4"; case .a3: "A3"; case .letter: "Letter"; case .tabloid: "Tabloid" } }
    public var size: V2 { switch self { case .a5: V2(0.148, 0.21); case .a4: V2(0.21, 0.297); case .a3: V2(0.297, 0.42); case .letter: V2(0.2159, 0.2794); case .tabloid: V2(0.2794, 0.4318) } }

    /// The standard sheet that measures about this much, whichever way it lies.
    public static func nearest(to size: V2, within tolerance: Double = 0.08) -> Sheet? {
        let s = V2(size.min(), size.max())
        func off(_ p: Sheet) -> Double { max(abs(log(s.x / p.size.x)), abs(log(s.y / p.size.y))) }
        return allCases.min { off($0) < off($1) }.flatMap { off($0) < tolerance ? $0 : nil }
    }
}

/// How a camera turns directions into pixels.
public struct Lens: Sendable, Hashable {
    /// In pixels, y down.
    public var focal: V2, centre: V2
    public init(focal: V2, centre: V2) { (self.focal, self.centre) = (focal, centre) }

    /// Direction of a pixel with the camera looking along -z and y up.
    public func ray(_ p: V2) -> V3 { V3((p.x - centre.x) / focal.x, -(p.y - centre.y) / focal.y, -1) }
    /// Pixel of a point in front of the camera.
    public func pixel(_ p: V3) -> V2? { p.z < -1e-6 ? V2(centre.x - focal.x * p.x / p.z, centre.y + focal.y * p.y / p.z) : nil }
}

/// Where a sheet of paper lies: its middle, its directions and its size.
public struct PagePose: Sendable, Hashable {
    public var centre: V3
    /// x runs along the lines of a text, y stands on the sheet, z runs down the page.
    public var rotation: simd_quatd
    /// Width and height in metres.
    public var size: V2
    public init(centre: V3, rotation: simd_quatd, size: V2) { (self.centre, self.rotation, self.size) = (centre, rotation, size) }

    public var right: V3 { rotation.act(.xAxis) }
    public var normal: V3 { rotation.act(.yAxis) }
    public var down: V3 { rotation.act(.zAxis) }
    /// A place on the page, from (0, 0) at the top left to (1, 1).
    public func point(_ p: V2) -> V3 { centre + right * ((p.x - 0.5) * size.x) + down * ((p.y - 0.5) * size.y) }
    public var corners: [V3] { Quad.unit.corners.map(point) }

    public func moved(by m: simd_double4x4) -> PagePose {
        let c = m * SIMD4(centre, 1), r = simd_double3x3(V3(m.columns.0.x, m.columns.0.y, m.columns.0.z), V3(m.columns.1.x, m.columns.1.y, m.columns.1.z), V3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        return PagePose(centre: V3(c.x, c.y, c.z), rotation: simd_normalize(simd_quatd(r) * rotation), size: size)
    }

    /// The same sheet with its top at another side, `n` quarter turns on.
    public func turned(_ n: Int) -> PagePose {
        let k = ((n % 4) + 4) % 4
        return PagePose(centre: centre, rotation: rotation * simd_quatd(angle: -Double(k) * .pi / 2, axis: .yAxis), size: k % 2 == 0 ? size : V2(size.y, size.x))
    }

    /// The quarter turns after which the top of the page points most in this direction.
    public func turnsToFace(_ up: V3) -> Int { (0..<4).max { dot(-turned($0).down, up) < dot(-turned($1).down, up) } ?? 0 }

    /// Finds the sheet from the picture of its corners, in the camera's own space. When the table is known to be level,
    /// `up` steadies the answer: the four corners alone say little about a sheet seen from straight above.
    public static func solve(corners: Quad, size: V2, lens: Lens, up: V3? = nil) -> PagePose? {
        guard corners.isConvex, size.min() > 0 else { return nil }
        let half = size / 2, flat = Quad(-half, V2(half.x, -half.y), half, V2(-half.x, half.y))
        let seen = Quad(corners.corners.map { let r = lens.ray($0); return V2(r.x, r.y) })
        // The picture has y up here and the page has y down, so the corners turn the other way; the formula does not mind.
        guard let seen, let h = Homography(from: flat, to: seen) else { return nil }
        let m = h.matrix
        // Third row for a camera that looks along -z.
        func column(_ c: V3) -> V3 { V3(c.x, c.y, -c.z) }
        var x = column(m.columns.0), z = column(m.columns.1), t = column(m.columns.2)
        let k = 2 / (length(x) + length(z)) * (t.z < 0 ? 1 : -1)
        (x, z, t) = (x * k, z * k, t * k)
        let y = normalize(cross(z, x)), middle = normalize(normalize(x) + normalize(z)), side = normalize(cross(y, middle))
        // Two directions at right angles, equally far from the two found.
        let r = simd_double3x3(normalize(middle + side), y, normalize(middle - side)), right = dot(r.columns.0, x) > dot(r.columns.2, x) ? r : simd_double3x3(r.columns.2, y, r.columns.0)
        guard right.determinant > 0 else { return nil }
        var pose = PagePose(centre: t, rotation: simd_quatd(right), size: size)

        // Least error in the picture, in six steps of Newton's method.
        let unit = (lens.focal.x + lens.focal.y) / 2
        func errors(_ p: PagePose) -> [Double]? {
            var e: [Double] = []
            for (i, c) in p.corners.enumerated() { guard let q = lens.pixel(c) else { return nil }; e += [(q.x - corners[i].x) / unit, (q.y - corners[i].y) / unit] }
            if let up { let d = (p.normal - up) * 0.06; e += [d.x, d.y, d.z] }
            return e
        }
        func shifted(_ p: PagePose, _ d: [Double]) -> PagePose {
            let w = V3(d[0], d[1], d[2]), a = length(w), q = a > 1e-12 ? simd_quatd(angle: a, axis: w / a) : simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
            return PagePose(centre: p.centre + V3(d[3], d[4], d[5]), rotation: simd_normalize(q * p.rotation), size: p.size)
        }
        guard var now = errors(pose) else { return nil }
        for _ in 0..<6 {
            var a = [[Double]](repeating: [Double](repeating: 0, count: 7), count: 6), slopes: [[Double]] = []
            for i in 0..<6 {
                var d = [Double](repeating: 0, count: 6)
                d[i] = 1e-6
                guard let e = errors(shifted(pose, d)) else { return pose }
                slopes.append(zip(e, now).map { ($0 - $1) / 1e-6 })
            }
            for i in 0..<6 { for j in 0..<6 { a[i][j] = zip(slopes[i], slopes[j]).reduce(0) { $0 + $1.0 * $1.1 } }; a[i][i] += 1e-10; a[i][6] = -zip(slopes[i], now).reduce(0) { $0 + $1.0 * $1.1 } }
            guard let d = solved(a) else { break }
            let next = shifted(pose, d)
            guard let e = errors(next), e.reduce(0, { $0 + $1 * $1 }) < now.reduce(0, { $0 + $1 * $1 }) else { break }
            (pose, now) = (next, e)
        }
        return pose
    }

    /// Where a sheet lies whose corners, or marks, show at these pixels. `ground` gives the distance to a level surface along a
    /// direction in camera space; with it the sheet is measured, without it the size of the paper has to tell the distance.
    public static func locate(_ corners: Quad, lens: Lens, paper: Sheet? = nil, isMarks: Bool = false, up: V3, ground: (V3) -> Double?) -> PagePose? {
        guard let aspect = corners.rectangleAspect(centre: lens.centre, focalLength: (lens.focal.x + lens.focal.y) / 2, assuming: lens.focal.x) else { return nil }
        func known(_ s: Sheet) -> V2 { let v = isMarks ? Marks.area(on: s) : s.size; return (aspect > 1) == (v.x > v.y) ? v : V2(v.y, v.x) }
        if let paper { return solve(corners: corners, size: known(paper), lens: lens, up: ground(normalize(lens.ray(corners.centre))) != nil ? up : nil) }
        let unit = V2(0.297 * aspect.squareRoot(), 0.297 / aspect.squareRoot())
        guard let rough = solve(corners: corners, size: unit, lens: lens) else { return nil }
        let far = length(rough.centre)
        // No table known yet: A4 is the best guess, and later looks will tell.
        guard let d = ground(rough.centre / far), d > 0.08, d < 3 else { return solve(corners: corners, size: known(.a4), lens: lens) }
        let measured = unit * (d / far)
        func off(_ s: Sheet) -> Double { let k = known(s); return max(abs(log(k.x / measured.x)), abs(log(k.y / measured.y))) }
        let sheet = Sheet.allCases.min { off($0) < off($1) }.flatMap { off($0) < 0.09 ? known($0) : nil }
        return solve(corners: corners, size: sheet ?? measured, lens: lens, up: up)
    }

    private static func solved(_ rows: [[Double]]) -> [Double]? {
        var a = rows
        let n = a.count
        for i in 0..<n {
            guard let p = (i..<n).max(by: { abs(a[$0][i]) < abs(a[$1][i]) }), abs(a[p][i]) > 1e-16 else { return nil }
            a.swapAt(i, p)
            for r in 0..<n where r != i { let k = a[r][i] / a[i][i]; for c in i...n { a[r][c] -= k * a[i][c] } }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }

    /// Where a line from `origin` meets the plane of the page, as a place on the page.
    public func hit(origin: V3, direction: V3) -> V2? {
        let k = dot(direction, normal)
        guard abs(k) > 1e-6 else { return nil }
        let s = dot(centre - origin, normal) / k
        guard s > 0 else { return nil }
        let d = origin + direction * s - centre
        return V2(dot(d, right) / size.x, dot(d, down) / size.y) + 0.5
    }
}

/// Joins many sightings of a page into one that does not tremble. The page lies still in the room, so its place gets better
/// with every look; when it is really moved, all newer looks agree on another place, and that becomes the page.
public struct PageTracker: Sendable {
    public private(set) var pose: PagePose?
    /// Looks that agree with `pose`.
    public private(set) var agreeing: [PagePose] = []
    private var others: [PagePose] = []
    public static let memory = 24
    public init() {}

    /// Seen often enough to draw on.
    public var isSure: Bool { agreeing.count >= 3 }

    static func agree(_ a: PagePose, _ b: PagePose) -> Bool {
        distance(a.centre, b.centre) < 0.018 && dot(a.normal, b.normal) > 0.993 && dot(a.right, b.right) > 0.995 && abs(log(a.size.x / b.size.x)) < 0.05 && abs(log(a.size.y / b.size.y)) < 0.05
    }

    /// `seen` may have its top at any side; the side that fits what is known is taken.
    /// With `isUpright` the sides are certain, because a mark tells them.
    public mutating func add(_ seen: PagePose, viewerUp: V3, isUpright: Bool = false) {
        guard let known = pose else {
            agreeing = [isUpright ? seen : seen.turned(seen.turnsToFace(viewerUp))]
            pose = agreeing[0]
            return
        }
        let s = isUpright ? seen : seen.turned(seen.turnsToFace(-known.down))
        if Self.agree(s, known) {
            agreeing.append(s)
            others = []
        } else {
            others = others.filter { Self.agree($0, s) } + [s]
            guard others.count >= 4 else { return }
            agreeing = others.map { $0 }
            others = []
        }
        if agreeing.count > Self.memory { agreeing.removeFirst() }
        pose = Self.mean(agreeing)
    }

    public mutating func reset() { self = PageTracker() }
    /// A pose that the learner set by hand.
    public mutating func set(_ p: PagePose) { (pose, agreeing, others) = (p, [p, p, p], []) }
    public mutating func turn(_ n: Int) {
        pose = pose?.turned(n)
        agreeing = agreeing.map { $0.turned(n) }
        others = []
    }

    static func mean(_ p: [PagePose]) -> PagePose? {
        guard let first = p.first else { return nil }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2 }
        let centre = V3(median(p.map(\.centre.x)), median(p.map(\.centre.y)), median(p.map(\.centre.z))), size = V2(median(p.map(\.size.x)), median(p.map(\.size.y)))
        let sum = p.reduce(SIMD4<Double>.zero) { a, q in let v = q.rotation.vector; return a + (dot(v, first.rotation.vector) < 0 ? -v : v) }
        return PagePose(centre: centre, rotation: simd_quatd(vector: simd_normalize(sum)), size: size)
    }
}
