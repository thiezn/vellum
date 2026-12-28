import CoreGraphics
import Foundation
import Geometry
import ImageIO
import UniformTypeIdentifiers

/// A photograph with what the camera wrote into it.
public struct PagePhoto: Sendable {
    /// Upright, whatever way the phone was held.
    public var image: CGImage
    public var taken: Date?
    public var latitude: Double?, longitude: Double?
    /// Focal length for a 35 mm film frame, which tells how strongly the picture converges.
    public var focalLength35: Double?

    public init(image: CGImage, taken: Date? = nil) {
        self.image = image
        self.taken = taken
    }

    public init?(data: Data, maxSide: Int = 3600) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), image.width > 100, image.height > 100 else { return nil }
        self.image = image
        let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], exif = all?[kCGImagePropertyExifDictionary] as? [CFString: Any], gps = all?[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        focalLength35 = exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? Double
        if let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String { taken = Self.date(text, offset: exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String) }
        if let y = gps?[kCGImagePropertyGPSLatitude] as? Double, let x = gps?[kCGImagePropertyGPSLongitude] as? Double {
            latitude = gps?[kCGImagePropertyGPSLatitudeRef] as? String == "S" ? -y : y
            longitude = gps?[kCGImagePropertyGPSLongitudeRef] as? String == "W" ? -x : x
        }
    }

    /// Exif writes "2026:12:28 16:30:05", with the time zone apart, if at all.
    static func date(_ text: String, offset: String?) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = offset == nil ? "yyyy:MM:dd HH:mm:ss" : "yyyy:MM:dd HH:mm:ssxxx"
        return f.date(from: text + (offset ?? ""))
    }

    /// Focal length in pixels of this image.
    public var focalLengthInPixels: Double? { focalLength35.flatMap { $0 > 5 ? $0 / 43.2666 * hypot(Double(image.width), Double(image.height)) : nil } }

    public static func encode(_ image: CGImage, quality: Double = 0.85) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }

    /// The stored picture, not larger than needed.
    public static func decode(_ data: Data, maxSide: Int? = nil) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        guard let maxSide else { return CGImageSourceCreateImageAtIndex(s, 0, nil) }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxSide] as [CFString: Any] as CFDictionary)
    }
}
