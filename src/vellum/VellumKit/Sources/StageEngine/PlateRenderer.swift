import CoreGraphics
import Foundation
import SceneCore
import simd

/// Draws marks as vector shapes. Used for thumbnails, PDF and anywhere Metal is not needed.
public enum PlateRenderer {
    public static let paper = CGColor(srgbRed: 0.975, green: 0.965, blue: 0.94, alpha: 1)
    public static let graphite = CGColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1)

    /// `rect` is where the plate goes. The context's origin must be top left with y down.
    public static func draw(_ strokes: [Stroke], in context: CGContext, rect: CGRect, ink: CGColor = graphite, opacity: Double = 1) {
        let s = rect.height
        for stroke in strokes where stroke.points.count > 1 {
            let tone = (stroke.role.tone * stroke.strength * opacity).clamped(0, 1)
            context.setFillColor(ink.copy(alpha: tone) ?? ink)
            context.addPath(outline(stroke, scale: s, origin: rect.origin, markScale: FrameSpec.markScale(aspect: rect.width / rect.height)))
            context.fillPath()
        }
    }

    /// The mark as a filled shape whose width follows the pressure.
    public static func outline(_ stroke: Stroke, scale: Double, origin: CGPoint = .zero, markScale: Double = 1) -> CGPath {
        let p = stroke.points.map { $0.position * scale + V2(origin.x, origin.y) }
        let half = stroke.points.map { max(stroke.role.width * stroke.weight * $0.pressure * markScale * scale / 2, 0.15) }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in p.indices {
            let before = p[max(i - 1, 0)], after = p[min(i + 1, p.count - 1)]
            let d = after - before, l = length(d)
            let n = l > 1e-12 ? V2(-d.y, d.x) / l : V2(0, 1)
            left.append(CGPoint(x: p[i].x + n.x * half[i], y: p[i].y + n.y * half[i]))
            right.append(CGPoint(x: p[i].x - n.x * half[i], y: p[i].y - n.y * half[i]))
        }
        let path = CGMutablePath()
        path.addLines(between: left + right.reversed())
        path.closeSubpath()
        return path
    }

    public static func image(_ strokes: [Stroke], aspect: Double, height: Int, background: CGImage? = nil) -> CGImage? {
        let w = Int((Double(height) * aspect).rounded())
        guard let c = CGContext(data: nil, width: w, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: height)
        c.setFillColor(paper)
        c.fill(rect)
        if let background { c.draw(background, in: rect) }
        c.translateBy(x: 0, y: Double(height))
        c.scaleBy(x: 1, y: -1)
        draw(strokes, in: c, rect: rect)
        return c.makeImage()
    }
}
