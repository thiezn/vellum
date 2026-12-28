import Geometry
import Foundation
import simd

/// A movable frame over the picture. Position and size are in heights of the picture it lies on.
public struct Viewfinder: Codable, Hashable, Sendable {
    public var centre: V2
    public var height: Double
    /// Width over height.
    public var aspect: Double

    public init(centre: V2, height: Double, aspect: Double) {
        self.centre = centre
        self.height = height
        self.aspect = aspect
    }

    public var size: V2 { V2(aspect, 1) * height }
    public var low: V2 { centre - size / 2 }
    public var high: V2 { centre + size / 2 }

    /// The same frame, kept within a picture of the given shape.
    public func inside(_ picture: Double) -> Viewfinder {
        var v = self
        v.height = v.height.clamped(0.12, min(1, picture / aspect))
        v.centre = simd_clamp(v.centre, v.size / 2, V2(picture, 1) - v.size / 2)
        return v
    }

    /// Another shape with the same area, as when a sheet is turned.
    public func reshaped(_ aspect: Double, in picture: Double) -> Viewfinder {
        Viewfinder(centre: centre, height: height * (self.aspect / aspect).squareRoot(), aspect: aspect).inside(picture)
    }

    public static let shapes: [(name: String, aspect: Double)] = [("Upright", 0.75), ("Square", 1), ("Wide", 4.0 / 3), ("Panorama", 2)]
}

extension CameraSpec {
    /// The same view, cut to a frame. Nothing moves and the perspective stays as it is.
    public func cropped(to v: Viewfinder) -> CameraSpec {
        var c = self
        c.frame.aspect = v.aspect
        // The lens is defined on the picture's diagonal, so a new shape has a new height on film.
        let film = ((1 + v.aspect * v.aspect) / (1 + frame.aspect * frame.aspect)).squareRoot()
        c.frame.offset = (frame.offset + (v.centre - V2(frame.aspect, 1) / 2) * frame.scale) * film
        c.frame.scale *= v.height * film
        return c
    }
}
