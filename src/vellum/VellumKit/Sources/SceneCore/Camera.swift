import Foundation
import simd

public struct CameraSpec: Codable, Hashable, Sendable {
    public enum Projection: String, Codable, Hashable, Sendable, CaseIterable { case perspective, orthographic }

    /// How the picture plane may sit relative to the scene's axes. This is what separates 1-, 2- and 3-point views.
    public enum PicturePlane: String, Codable, Hashable, Sendable, CaseIterable {
        /// Tilts and turns freely: three vanishing points for a box in general position.
        case free
        /// Stays vertical: verticals remain parallel, so a box has two vanishing points.
        case vertical
        /// Stays parallel to the scene's X and Y axes: only depth converges, to one vanishing point.
        case frontal
    }

    public var position: V3
    /// The point the camera orbits, kept in the middle of the picture.
    public var target: V3
    public var roll: Double
    /// Millimetres on a 43.27 mm film diagonal (a full-frame equivalent at any aspect ratio).
    public var focalLength: Double
    public var projection: Projection
    public var picturePlane: PicturePlane
    /// Radial distortion at the corner of the picture: negative is barrel, positive is pincushion.
    public var distortion: Double
    public var frame: FrameSpec

    public init(position: V3 = V3(2.2, 1.6, 3.2), target: V3 = V3(0, 0.4, 0), roll: Double = 0, focalLength: Double = 50, projection: Projection = .perspective, picturePlane: PicturePlane = .free, distortion: Double = 0, frame: FrameSpec = FrameSpec()) {
        self.position = position
        self.target = target
        self.roll = roll
        self.focalLength = focalLength
        self.projection = projection
        self.picturePlane = picturePlane
        self.distortion = distortion
        self.frame = frame
    }

    public static let filmDiagonal = 43.2666
    public static let focalRange = 14.0...200.0

    public var distance: Double { length(target - position) }

    /// Diagonal field of view in degrees.
    public var fieldOfView: Double { (2 * atan(Self.filmDiagonal / 2 / focalLength)).degrees }
}

/// The picture's shape, and a viewfinder that crops into the full view.
public struct FrameSpec: Codable, Hashable, Sendable {
    /// Width divided by height.
    public var aspect: Double
    /// Middle of the crop relative to the middle of the full view, in picture heights.
    public var offset: V2
    /// Size of the crop: 1 shows the full view, 0.5 shows half of it.
    public var scale: Double

    public init(aspect: Double = 4.0 / 3.0, offset: V2 = .zero, scale: Double = 1) {
        self.aspect = aspect
        self.offset = offset
        self.scale = scale
    }

    /// Multiplies widths and spacings of marks, so that they suit the sheet's narrow side. They are given for a sheet at least as wide as it is high.
    public static func markScale(aspect: Double) -> Double { min(1, aspect) }
}

extension CameraSpec {
    /// The same view on a sheet of paper: a window much taller or wider than paper loses its empty ends, nothing is enlarged.
    /// `middle` is the subject's place in the picture.
    public func trimmedToPaper(around middle: V2) -> CameraSpec {
        let goal = frame.aspect.clamped(0.75, 1.6)
        guard abs(goal - frame.aspect) > 1e-6 else { return self }
        var c = self
        c.frame.aspect = goal
        // Size of the part that is kept, in heights of the old picture.
        let kept = goal > frame.aspect ? V2(frame.aspect, frame.aspect / goal) : V2(goal, 1), old = V2(frame.aspect, 1)
        let centre = simd_clamp(middle, kept / 2, old - kept / 2)
        // The lens is defined on the picture's diagonal, so a new shape has a new height on film.
        let height = ((1 + goal * goal) / (1 + frame.aspect * frame.aspect)).squareRoot()
        c.frame.offset = (frame.offset + (centre - old / 2) * frame.scale) * height
        c.frame.scale *= kept.y * height
        return c
    }
}

// MARK: - Moving the camera

extension CameraSpec {
    private static let maxPitch = 88.0.radians

    /// Swing around the target. Angles in radians.
    public mutating func orbit(yaw: Double, pitch: Double) {
        let offset = position - target
        let r = length(offset)
        guard r > 0 else { return }
        var azimuth = atan2(offset.x, offset.z) + yaw
        var elevation = asin((offset.y / r).clamped(-1, 1)) + pitch
        elevation = elevation.clamped(-Self.maxPitch, Self.maxPitch)
        switch picturePlane {
        case .free: break
        // The picture plane shears rather than tilts here, so keep the shear within what still reads as a view.
        case .vertical: elevation = elevation.clamped(-0.7, 0.7)
        case .frontal:
            elevation = elevation.clamped(-0.6, 0.6)
            azimuth = azimuth.clamped(-0.6, 0.6)
        }
        position = target + r * V3(cos(elevation) * sin(azimuth), sin(elevation), cos(elevation) * cos(azimuth))
    }

    /// Slide camera and target together, parallel to the picture plane. `delta` is in picture heights.
    public mutating func pan(_ delta: V2) {
        let p = Projector(self)
        let scale = p.worldHeight(atDepth: max(dot(target - position, p.forward), 0.05))
        let move = (p.right * -delta.x + p.up * delta.y) * scale
        position += move
        target += move
    }

    /// Walk towards (factor < 1) or away from the target. Perspective changes.
    public mutating func dolly(_ factor: Double) {
        let offset = position - target
        let r = (length(offset) * factor).clamped(0.25, 60)
        position = target + normalize(offset) * r
    }

    /// Change the lens and walk so that the target keeps its size: only the perspective changes.
    public mutating func dollyZoom(to focal: Double) {
        let f = focal.clamped(Self.focalRange.lowerBound, Self.focalRange.upperBound)
        dolly(f / focalLength)
        focalLength = f
    }

    /// Apply the limits of a picture-plane setting to the current position.
    public mutating func constrain(to plane: PicturePlane) {
        picturePlane = plane
        if plane != .free { roll = 0 }
        orbit(yaw: 0, pitch: 0)
    }
}

// MARK: - Projection

/// Where parallel lines meet in the picture.
public enum VanishingPoint: Hashable, Sendable {
    case finite(V2)
    /// The direction is parallel to the picture plane: lines stay parallel, along this direction.
    case parallel(V2)

    public var point: V2? { if case .finite(let p) = self { p } else { nil } }
}

public struct Ray: Sendable {
    public var origin: V3
    public var direction: V3
    public init(origin: V3, direction: V3) {
        self.origin = origin
        self.direction = direction
    }
}

/// A camera ready to project. Plate coordinates: height 1, width `aspect`, origin top left, y down.
public struct Projector: Sendable {
    public static let near = 0.02

    public let origin: V3
    public let right: V3
    public let up: V3
    public let forward: V3
    public let aspect: Double
    public let isOrthographic: Bool
    /// Focal length in picture heights (perspective), or 1 / world height (orthographic).
    public let scale: Double
    /// Lens shift in film coordinates, y up.
    public let shift: V2
    public let distortion: Double
    public let frame: FrameSpec

    public init(_ c: CameraSpec) {
        origin = c.position
        aspect = c.frame.aspect
        frame = c.frame
        isOrthographic = c.projection == .orthographic
        distortion = c.projection == .orthographic ? 0 : c.distortion

        let toTarget = c.target - c.position
        let distance = max(length(toTarget), 1e-6)
        var f = toTarget / distance
        switch c.picturePlane {
        case .free: break
        case .vertical:
            let flat = V3(f.x, 0, f.z)
            f = length(flat) > 1e-9 ? normalize(flat) : V3(0, 0, -1)
        case .frontal: f = V3(0, 0, -1)
        }
        var r = cross(f, .yAxis)
        r = length(r) > 1e-9 ? normalize(r) : .xAxis
        var u = cross(r, f)
        if c.roll != 0 {
            let q = simd_quatd(angle: c.roll, axis: f)
            r = q.act(r)
            u = q.act(u)
        }
        right = r
        up = u
        forward = f

        let filmHeight = CameraSpec.filmDiagonal / (1 + aspect * aspect).squareRoot()
        let perspectiveScale = c.focalLength / filmHeight
        let depth = max(dot(toTarget, f), Self.near)
        // Orthographic keeps the size that the target has in perspective, so toggling does not jump.
        scale = isOrthographic ? perspectiveScale / depth : perspectiveScale
        let k = isOrthographic ? scale : scale / depth
        shift = c.picturePlane == .free ? .zero : V2(dot(toTarget, r), dot(toTarget, u)) * k
    }

    private var halfDiagonal: Double { (1 + aspect * aspect).squareRoot() / 2 }

    private func distort(_ p: V2) -> V2 {
        guard distortion != 0 else { return p }
        let q = p / halfDiagonal
        return p * (1 + distortion * dot(q, q))
    }

    private func undistort(_ p: V2) -> V2 {
        guard distortion != 0 else { return p }
        let rd = length(p) / halfDiagonal
        guard rd > 1e-9 else { return p }
        var r = rd
        for _ in 0..<8 {
            let slope = 1 + 3 * distortion * r * r
            if abs(slope) < 1e-4 { break }
            r -= (r * (1 + distortion * r * r) - rd) / slope
        }
        return p * (r / rd)
    }

    /// Film (y up, origin on the optical axis) to plate.
    public func plate(fromFilm film: V2) -> V2 {
        let p = distort(film - shift)
        let q = (V2(p.x, -p.y) - frame.offset) / frame.scale
        return q + V2(aspect / 2, 0.5)
    }

    public func film(fromPlate plate: V2) -> V2 {
        let q = (plate - V2(aspect / 2, 0.5)) * frame.scale + frame.offset
        return undistort(V2(q.x, -q.y)) + shift
    }

    /// Distance along the viewing direction.
    public func depth(_ p: V3) -> Double { dot(p - origin, forward) }

    /// The picture position of a point, or nil if it is behind the camera.
    public func project(_ p: V3) -> V2? {
        let d = p - origin
        let z = dot(d, forward)
        if isOrthographic { return plate(fromFilm: V2(dot(d, right), dot(d, up)) * scale) }
        guard z >= Self.near else { return nil }
        return plate(fromFilm: V2(dot(d, right), dot(d, up)) * (scale / z))
    }

    /// Project a segment, clipped to the part in front of the camera.
    public func project(_ a: V3, _ b: V3) -> (V2, V2)? {
        var a = a, b = b
        if !isOrthographic {
            let za = depth(a), zb = depth(b), n = Self.near * 1.0001
            if za < n && zb < n { return nil }
            if za < n { a = mix(a, b, t: (n - za) / (zb - za)) }
            if zb < n { b = mix(b, a, t: (n - zb) / (za - zb)) }
        }
        guard let p = project(a), let q = project(b) else { return nil }
        return (p, q)
    }

    public func ray(through plate: V2) -> Ray {
        let f = film(fromPlate: plate) / scale
        if isOrthographic { return Ray(origin: origin + right * f.x + up * f.y - forward * 50, direction: forward) }
        return Ray(origin: origin, direction: normalize(forward + right * f.x + up * f.y))
    }

    /// Unit vector from a surface point towards the eye.
    public func toEye(from p: V3) -> V3 { isOrthographic ? -forward : normalize(origin - p) }

    /// How much of the world fits in the picture height at a depth.
    public func worldHeight(atDepth z: Double) -> Double { (isOrthographic ? 1 / scale : z / scale) * frame.scale }

    /// Where all lines along `direction` converge.
    public func vanishingPoint(of direction: V3) -> VanishingPoint {
        let d = normalize(direction)
        let c = V3(dot(d, right), dot(d, up), dot(d, forward))
        if isOrthographic || abs(c.z) < 1e-7 { return .parallel(normalize(V2(c.x, -c.y))) }
        return .finite(plate(fromFilm: V2(c.x, c.y) * (scale / c.z)))
    }

    /// The vanishing line of all planes with this normal, as two points far apart. The horizon is the one for level planes.
    /// Nil when those planes are parallel to the picture plane, or in an orthographic view.
    public func vanishingLine(ofPlanesWithNormal normal: V3) -> [V2]? {
        guard !isOrthographic else { return nil }
        let n = V3(dot(normal, right), dot(normal, up), dot(normal, forward))
        let inPlane = V2(n.x, n.y)
        let m = length(inPlane)
        guard m > 1e-7 else { return nil }
        // Film points satisfy n.x·x + n.y·y + scale·n.z = 0.
        let nearest = -inPlane / (m * m) * (scale * n.z)
        let along = V2(inPlane.y, -inPlane.x) / m
        let start = nearest + along * dot(shift - nearest, along)
        let reach = distortion == 0 ? 4 * (aspect + 1) : 1.2 * halfDiagonal
        // Sample, because lens distortion bends the line.
        let count = distortion == 0 ? 1 : 64
        return (0...count).map { plate(fromFilm: start + along * reach * (2 * Double($0) / Double(count) - 1)) }
    }
}
