import simd

/// Four corners in order: top left, top right, bottom right, bottom left, with y down.
public struct Quad: Codable, Hashable, Sendable {
    public var corners: [V2]
    public init(_ a: V2, _ b: V2, _ c: V2, _ d: V2) { corners = [a, b, c, d] }
    public init?(_ corners: [V2]) {
        guard corners.count == 4 else { return nil }
        self.corners = corners
    }
    /// The whole unit square.
    public static let unit = Quad(V2(0, 0), V2(1, 0), V2(1, 1), V2(0, 1))
    public subscript(_ i: Int) -> V2 { get { corners[i] } set { corners[i] = newValue } }

    public func scaled(by s: V2) -> Quad { Quad(corners[0] * s, corners[1] * s, corners[2] * s, corners[3] * s) }
    public var area: Double { (0..<4).reduce(0) { $0 + cross2(corners[$1], corners[($1 + 1) % 4]) } / 2 }
    public var centre: V2 { corners.reduce(.zero, +) / 4 }

    /// Turns the same way at every corner, and not back to front: only then it can be the picture of a sheet.
    public var isConvex: Bool {
        (0..<4).allSatisfy { i in cross2(corners[(i + 1) % 4] - corners[i], corners[(i + 2) % 4] - corners[(i + 1) % 4]) > 1e-9 }
    }

    /// The same corners, sorted so that the first lies at the top left of the picture.
    public static func sorted(_ p: [V2]) -> Quad? {
        guard p.count == 4 else { return nil }
        let c = p.reduce(.zero, +) / 4, round = p.sorted { atan2($0.y - c.y, $0.x - c.x) < atan2($1.y - c.y, $1.x - c.x) }
        guard let first = round.indices.min(by: { round[$0].x + round[$0].y < round[$1].x + round[$1].y }) else { return nil }
        return Quad((0..<4).map { round[(first + $0) % 4] })
    }

    /// Width over height of the flat rectangle whose picture this is, seen by a camera that looks at `centre`.
    /// `focalLength` is in the same units as the corners. Without it, it is worked out from the convergence of the sides,
    /// which needs both pairs of sides to converge.
    /// After Zhang and He, Whiteboard scanning and image enhancement, Digital Signal Processing 17, 2007.
    public func rectangleAspect(centre: V2, focalLength: Double? = nil, assuming usual: Double) -> Double? {
        guard isConvex, let h = Homography(from: .unit, to: Quad(corners[0] - centre, corners[1] - centre, corners[2] - centre, corners[3] - centre)) else { return nil }
        let m = h.matrix, a = m.columns.0, b = m.columns.1
        let found = -(a.x * b.x + a.y * b.y) / (a.z * b.z), own = found.isFinite && found > 0 ? found.squareRoot() : 0
        let f = focalLength ?? (own > usual * 0.6 && own < usual * 2.5 ? own : usual), f2 = f * f
        let across = (a.x * a.x + a.y * a.y) / f2 + a.z * a.z, down = (b.x * b.x + b.y * b.y) / f2 + b.z * b.z
        guard across > 0, down > 0 else { return nil }
        return (across / down).squareRoot()
    }
}

/// How one flat surface looks from another place: four points fix it.
public struct Homography: Sendable, Equatable {
    public var matrix: simd_double3x3
    public init(_ matrix: simd_double3x3) { self.matrix = matrix }

    public init?(from: Quad, to: Quad) {
        guard let a = Self.fromUnit(from), let b = Self.fromUnit(to), abs(a.determinant) > 1e-14 else { return nil }
        matrix = b * a.inverse
        let s = matrix[2][2]
        if abs(s) > 1e-14 { matrix = matrix * (1 / s) }
    }

    /// Heckbert's closed form for the unit square.
    private static func fromUnit(_ q: Quad) -> simd_double3x3? {
        let p = q.corners, s = p[0] - p[1] + p[2] - p[3], d1 = p[1] - p[2], d2 = p[3] - p[2], det = cross2(d1, d2)
        guard abs(det) > 1e-14 else { return nil }
        let g = cross2(s, d2) / det, h = cross2(d1, s) / det
        let x = p[1] - p[0] + g * p[1], y = p[3] - p[0] + h * p[3]
        return simd_double3x3(columns: (V3(x.x, x.y, g), V3(y.x, y.y, h), V3(p[0].x, p[0].y, 1)))
    }

    public func callAsFunction(_ p: V2) -> V2 {
        let q = matrix * V3(p.x, p.y, 1)
        return V2(q.x, q.y) / q.z
    }
    public var inverse: Homography { Homography(matrix.inverse) }
}
