import CoreGraphics
import Dispatch
import Foundation
import Geometry
import SceneCore
import simd

/// Which form is seen where, sharp enough to lay a mask over the picture.
public struct FormMap: Sendable {
    public let width: Int
    public let height: Int
    /// Form ids; `ResolvedScene.groundID` for the ground and `Int32.min` for the backdrop.
    private let ids: [Int32]

    public init(_ spec: SceneSpec, height h: Int = 1000) {
        let scene = ResolvedScene(spec), w = max(8, Int((Double(h) * scene.projector.aspect).rounded()))
        let names = scene.forms.map { Int32($0.id) }
        var found = [Int32](repeating: .min, count: w * h)
        struct Out: @unchecked Sendable { var p: UnsafeMutablePointer<Int32> }
        found.withUnsafeMutableBufferPointer { b in
            let out = Out(p: b.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: h) { y in
                for x in 0..<w {
                    let ray = scene.projector.ray(through: V2((Double(x) + 0.5) / Double(h), (Double(y) + 0.5) / Double(h)))
                    if let hit = scene.bvh.closestHit(origin: ray.origin.float, direction: ray.direction.float, minDistance: 0.001) { out.p[y * w + x] = names[Int(scene.formOfTriangle[hit.triangle])] }
                }
            }
        }
        width = w
        height = h
        ids = found
    }

    /// The form at a place on the plate. Nil for ground and backdrop.
    public func form(at p: V2) -> Int? {
        let x = Int(p.x * Double(height)), y = Int(p.y * Double(height))
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let id = ids[y * width + x]
        return id == .min || Int(id) == ResolvedScene.groundID ? nil : Int(id)
    }

    /// The nearest form within reach, so that a thin one can be tapped too.
    public func form(near p: V2, reach: Double = 0.025) -> Int? {
        if let id = form(at: p) { return id }
        for r in [0.35, 0.7, 1.0] {
            for k in 0..<12 { let a = Double(k) * 30.0.radians; if let id = form(at: p + V2(cos(a), sin(a)) * reach * r) { return id } }
        }
        return nil
    }

    /// Opaque where these forms are seen, clear elsewhere.
    public func mask(of forms: Set<Int>) -> CGImage? {
        let wanted = Set(forms.map(Int32.init))
        guard !wanted.isEmpty else { return nil }
        // White with the coverage as its alpha, premultiplied.
        let bytes = ids.flatMap { id -> [UInt8] in let v: UInt8 = wanted.contains(id) ? 255 : 0; return [v, v, v, v] }
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension [Stroke] {
    /// The same strokes with some forms set back: a trace of their outline stays, their guides and tone go.
    /// No stroke is taken out, so that the drawing keeps its timing.
    public func settingBack(_ forms: Set<Int>) -> [Stroke] {
        guard !forms.isEmpty else { return self }
        return map { s in
            guard let id = s.formID, forms.contains(id) else { return s }
            var t = s
            t.strength = [.contour, .crease].contains(s.role) ? s.strength * 0.16 : 0
            return t
        }
    }
}
