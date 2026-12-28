#if DEBUG
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Geometry
import simd

/// A made-up photograph of a sheet on a table with uneven light, for tests and screenshots of debug builds only.
public enum SamplePhoto {
    /// `sheet` is drawn on a page of its own proportions, which a camera with a 26 mm lens sees from `tilt` degrees off the vertical.
    /// Also gives the true corners.
    public static func make(_ sheet: CGImage, tilt: Double = 24, turn: Double = 8, seed: UInt64 = 1, width: Double = 1500, falloff: Double = 0.45) -> (photo: PagePhoto, page: Quad)? {
        var rng = SeededRandom(seed: seed)
        let height = width * 4 / 3, f = 26 / 43.2666 * hypot(width, height), aspect = Double(sheet.width) / Double(sheet.height), half = V2(aspect, 1) / 2 / max(aspect, 0.75) * 0.75
        // The page lies on the table; the camera looks at its middle from above, leaning back.
        let lean = simd_quatd(angle: tilt.radians, axis: .xAxis) * simd_quatd(angle: turn.radians, axis: .zAxis), closest = 1.02
        // Far enough back to have the whole sheet in the picture.
        var back = closest
        func see(_ x: Double, _ y: Double) -> V2 {
            let p = lean.act(V3(x, y, 0)) + V3(0, 0, back)
            return V2(width / 2 + p.x / p.z * f, height / 2 + p.y / p.z * f)
        }
        func page() -> Quad { Quad(see(-half.x, -half.y), see(half.x, -half.y), see(half.x, half.y), see(-half.x, half.y)) }
        while back < 3, page().corners.contains(where: { $0.x < width * 0.03 || $0.x > width * 0.97 || $0.y < height * 0.03 || $0.y > height * 0.97 }) { back += 0.03 }
        let q = page()
        func flip(_ p: V2) -> CGPoint { CGPoint(x: p.x, y: height - p.y) }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let warp = CIFilter.perspectiveTransform()
        warp.inputImage = CIImage(cgImage: sheet)
        (warp.topLeft, warp.topRight, warp.bottomRight, warp.bottomLeft) = (flip(q[0]), flip(q[1]), flip(q[2]), flip(q[3]))
        let grain = CIFilter.randomGenerator().outputImage?.transformed(by: CGAffineTransform(scaleX: 60, y: 2)).applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 2]).cropped(to: rect)
        let wood = CIImage(color: CIColor(red: 0.36, green: 0.24, blue: 0.16)).cropped(to: rect)
        guard let laid = warp.outputImage, let table = grain?.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.12, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.09, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0.06, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: wood]) else { return nil }
        // Lamp light from one side, warm, falling off over the table.
        let side = rng.chance(0.5) ? 0.0 : width, light = CIFilter.radialGradient()
        light.center = CGPoint(x: side, y: height * rng.value(0.7...1))
        light.radius0 = Float(width * 0.2)
        light.radius1 = Float(width * 1.7)
        light.color0 = CIColor(red: 0.98, green: 0.94, blue: 0.84)
        light.color1 = CIColor(red: 0.98 * falloff, green: 0.92 * falloff, blue: 0.8 * falloff)
        guard let lit = light.outputImage?.cropped(to: rect) else { return nil }
        let out = laid.composited(over: table).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: lit]).cropped(to: rect)
        guard let image = PageFlattener.context.createCGImage(out, from: rect) else { return nil }
        return (PagePhoto(image: image), q.scaled(by: V2(1 / width, 1 / height)))
    }
}
#endif
