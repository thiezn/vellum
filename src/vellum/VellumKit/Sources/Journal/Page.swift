import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Geometry
import Vision
import simd

/// Finds the sheet in a photograph.
public enum PageFinder {
    /// Corners from 0 to 1, y down, or nil when no sheet stands out.
    @concurrent public static func find(in image: CGImage) async -> Quad? {
        func quad(_ q: some QuadrilateralProviding) -> Quad { Quad(corner(q.topLeft), corner(q.topRight), corner(q.bottomRight), corner(q.bottomLeft)) }
        var candidates: [Quad] = []
        // The document detector knows paper on a table. The rectangle detector helps with a sketchbook on a dark cloth.
        if let d = try? await DetectDocumentSegmentationRequest().perform(on: image), d.confidence > 0.5 { candidates.append(quad(d)) }
        var r = DetectRectanglesRequest()
        r.minimumAspectRatio = 0.4
        r.maximumAspectRatio = 1
        r.quadratureToleranceDegrees = 35
        r.minimumSize = 0.3
        r.maximumObservations = 4
        candidates += ((try? await r.perform(on: image)) ?? []).map(quad)
        guard let light = LightMap(image) else { return candidates.first { $0.isConvex && $0.area > 0.08 } }
        if let q = light.brightSheet() { candidates.append(q) }
        // Whatever the method says: a sheet is lighter than what it lies on, along all of its edges.
        let judged = candidates.enumerated().filter { $1.isConvex && $1.area > 0.08 }.map { (quad: $1, score: light.edgeContrast($1) - Double($0) * 0.004) }
        guard let best = judged.filter({ $0.score > 0.04 }).max(by: { $0.score < $1.score })?.quad else { return nil }
        return LightMap(image, side: 1100)?.sharpened(best) ?? best
    }

    private static func corner(_ p: NormalizedPoint) -> V2 { V2(p.x, 1 - p.y) }
}

/// How white a photograph is, small, to judge where the paper lies. It takes the weakest of red, green and blue: paper is
/// neutral and keeps all three also in half shade, while a table of wood in full light lacks blue.
struct LightMap {
    let width: Int, height: Int
    private let grey: [Double]

    init?(_ image: CGImage, side: Int = 240) {
        let k = Double(side) / Double(max(image.width, image.height)), w = max(Int(Double(image.width) * k), 8), h = max(Int(Double(image.height) * k), 8)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        (width, height, grey) = (w, h, (0..<(w * h)).map { Double(min(bytes[$0 * 4], bytes[$0 * 4 + 1], bytes[$0 * 4 + 2])) / 255 })
    }

    private func value(_ p: V2) -> Double? {
        let x = Int(p.x * Double(width)), y = Int(p.y * Double(height))
        return x >= 0 && y >= 0 && x < width && y < height ? grey[y * width + x] : nil
    }

    /// Lightness just inside the edges minus just outside. The weakest edge counts double, because a wrong corner spoils one or two edges.
    func edgeContrast(_ q: Quad) -> Double {
        let c = q.centre
        let edges = (0..<4).compactMap { i -> Double? in
            let a = q[i], b = q[(i + 1) % 4]
            let steps = stride(from: 0.08, through: 0.92, by: 0.04).compactMap { t -> Double? in
                let p = a + (b - a) * t, inward = normalize(c - p) * 0.022
                guard let i = value(p + inward), let o = value(p - inward) else { return nil }
                return i - o
            }.sorted()
            // An edge that lies outside the picture says nothing.
            return steps.count > 5 ? steps[steps.count / 2] : nil
        }
        guard edges.count > 1, let low = edges.min() else { return 0 }
        return (edges.reduce(0, +) + low) / Double(edges.count + 1)
    }

    /// Moves every side to where the paper really ends, and takes the crossings of the sides as corners. A corner itself can be
    /// round, bent or under a thumb; the sides are long and give a better answer.
    func sharpened(_ q: Quad) -> Quad {
        let size = V2(Double(width), Double(height)), p = q.scaled(by: size), c = p.centre, reach = (0.02 * max(size.x, size.y)).rounded()
        func light(_ a: V2) -> Double? {
            let x = a.x - 0.5, y = a.y - 0.5, i = Int(x.rounded(.down)), j = Int(y.rounded(.down))
            guard i >= 0, j >= 0, i + 1 < width, j + 1 < height else { return nil }
            let u = x - Double(i), v = y - Double(j), k = j * width + i
            return (grey[k] * (1 - u) + grey[k + 1] * u) * (1 - v) + (grey[k + width] * (1 - u) + grey[k + width + 1] * u) * v
        }
        let lines = (0..<4).map { i -> (V2, V2) in
            let a = p[i], b = p[(i + 1) % 4], along = normalize(b - a), n0 = V2(-along.y, along.x), inward = dot(c - a, n0) > 0 ? n0 : -n0
            var found: [V2] = []
            for t in stride(from: 0.05, through: 0.95, by: 0.02) {
                let m = a + (b - a) * t
                var best = (step: 0.09, at: 0.0), isOutside = false
                for s in stride(from: -reach, through: reach, by: 0.5) {
                    var inside = 0.0, outside = 0.0
                    for k in [1.0, 2, 3] {
                        guard let u = light(m + inward * (s + k)), let v = light(m + inward * (s - k)) else { isOutside = true; break }
                        inside += u / 3
                        outside += v / 3
                    }
                    if isOutside { isOutside = false; continue }
                    if inside - outside > best.step { best = (inside - outside, s) }
                }
                if best.step > 0.09 { found.append(m + inward * best.at) }
            }
            guard found.count > 14 else { return (a, along) }
            // Straight line through the points, leaving out what lies far off, such as a pencil on the edge.
            var kept = found, line = (a, along)
            for _ in 0..<5 {
                let mean = kept.reduce(.zero, +) / Double(kept.count)
                var xx = 0.0, xy = 0.0, yy = 0.0
                for q in kept { let d = q - mean; xx += d.x * d.x; xy += d.x * d.y; yy += d.y * d.y }
                let angle = 0.5 * atan2(2 * xy, xx - yy)
                line = (mean, V2(cos(angle), sin(angle)))
                let off = kept.map { abs(cross2($0 - line.0, line.1)) }.sorted(), limit = max(off[off.count / 2] * 2.5, 0.8)
                let next = found.filter { abs(cross2($0 - line.0, line.1)) <= limit }
                if next.count < 12 { break }
                kept = next
            }
            return line
        }
        let corners = (0..<4).compactMap { i -> V2? in
            let (a, d) = lines[(i + 3) % 4], (b, e) = lines[i], k = cross2(d, e)
            return abs(k) > 0.05 ? a + d * (cross2(b - a, e) / k) : nil
        }
        guard corners.count == 4, let out = Quad(corners)?.scaled(by: 1 / size), out.isConvex, (0..<4).allSatisfy({ distance(out[$0], q[$0]) < 0.05 }) else { return q }
        return out
    }

    /// The largest light area that is not cut off by thin dark lines, as four corners.
    func brightSheet() -> Quad? {
        // Otsu's threshold: the grey level that parts the picture best in light and dark.
        var counts = [Double](repeating: 0, count: 64)
        for g in grey { counts[min(Int(g * 64), 63)] += 1 }
        let total = Double(grey.count), sum = counts.enumerated().reduce(0) { $0 + Double($1.offset) * $1.element }
        var below = 0.0, sumBelow = 0.0, best = (0.0, 32)
        for t in 0..<63 {
            below += counts[t]
            sumBelow += Double(t) * counts[t]
            guard below > 0, below < total else { continue }
            let d = sumBelow / below - (sum - sumBelow) / (total - below), v = below * (total - below) * d * d
            if v > best.0 { best = (v, t) }
        }
        let limit = Double(best.1 + 1) / 64
        var seen = [Bool](repeating: false, count: grey.count), largest: [Int] = []
        for s in grey.indices where !seen[s] && grey[s] > limit {
            var part = [s], k = 0
            seen[s] = true
            while k < part.count {
                let i = part[k], x = i % width, y = i / width
                k += 1
                for (a, b) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where a >= 0 && b >= 0 && a < width && b < height {
                    let j = b * width + a
                    if !seen[j], grey[j] > limit { seen[j] = true; part.append(j) }
                }
            }
            if part.count > largest.count { largest = part }
        }
        guard Double(largest.count) > total * 0.08, Double(largest.count) < total * 0.97 else { return nil }
        let points = largest.map { V2((Double($0 % width) + 0.5) / Double(width), (Double($0 / width) + 0.5) / Double(height)) }
        // The four hull points that span the largest area.
        let hull = Self.hull(points)
        guard hull.count >= 4 else { return nil }
        let step = max(hull.count / 40, 1), h = stride(from: 0, to: hull.count, by: step).map { hull[$0] }
        var top: (Double, [V2]) = (0, [])
        for i in h.indices { for k in h.indices where k > i + 1 {
            let a = h[i], c = h[k]
            guard let b = h[(i + 1)..<k].max(by: { abs(cross2($0 - a, c - a)) < abs(cross2($1 - a, c - a)) }) else { continue }
            let rest = h[(k + 1)...] + h[..<i]
            guard let d = rest.max(by: { abs(cross2($0 - a, c - a)) < abs(cross2($1 - a, c - a)) }) else { continue }
            let area = (abs(cross2(b - a, c - a)) + abs(cross2(d - a, c - a))) / 2
            if area > top.0 { top = (area, [a, b, c, d]) }
        } }
        // A sheet fills its four corners; a lamp's glow on a table does not.
        guard top.1.count == 4, Double(largest.count) / total > top.0 * 0.86 else { return nil }
        return Quad.sorted(top.1)
    }

    private static func hull(_ p: [V2]) -> [V2] {
        let s = p.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ q: [V2]) -> [V2] {
            var o: [V2] = []
            for p in q { while o.count > 1, cross2(o[o.count - 1] - o[o.count - 2], p - o[o.count - 2]) <= 0 { o.removeLast() }; o.append(p) }
            return Array(o.dropLast())
        }
        return half(s) + half(s.reversed())
    }
}

/// Turns the photograph of a sheet into the sheet itself.
public enum PageFlattener {
    static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) as Any, .workingFormat: CIFormat.RGBAh.rawValue])

    /// Width over height of the real sheet. Close to a common paper size it takes that size.
    public static func aspect(of page: Quad, in photo: PagePhoto) -> Double {
        let size = V2(Double(photo.image.width), Double(photo.image.height)), q = page.scaled(by: size)
        // Phone main cameras are near 26 mm.
        let usual = 26 / 43.2666 * length(size)
        let measured = q.rectangleAspect(centre: size / 2, focalLength: photo.focalLengthInPixels, assuming: usual) ?? size.x / size.y
        let sheets: [Double] = [2.squareRoot(), 11 / 8.5, 4.0 / 3, 1.5, 1.25, 1], nearest = (sheets + sheets.map { 1 / $0 }).min { abs(log($0 / measured)) < abs(log($1 / measured)) } ?? measured
        return abs(log(nearest / measured)) < 0.025 ? nearest : measured.clamped(0.3, 3.3)
    }

    /// The page seen straight on. With `evensLight` the fall-off of the room light over the sheet is taken out and the paper made neutral;
    /// the tones of the drawing keep their relation to the paper around them.
    @concurrent public static func flatten(_ photo: PagePhoto, page: Quad, evensLight: Bool = true, maxSide: Double = 2400) async -> CGImage? {
        flat(photo, page: page, evensLight: evensLight, maxSide: maxSide)
    }

    static func flat(_ photo: PagePhoto, page: Quad, evensLight: Bool, maxSide: Double) -> CGImage? {
        guard page.isConvex else { return nil }
        let source = CIImage(cgImage: photo.image), size = V2(source.extent.width, source.extent.height), ratio = aspect(of: page, in: photo)
        func point(_ i: Int) -> CGPoint { CGPoint(x: page[i].x * size.x, y: (1 - page[i].y) * size.y) }
        let f = CIFilter.perspectiveCorrection()
        f.inputImage = source
        f.topLeft = point(0)
        f.topRight = point(1)
        f.bottomRight = point(2)
        f.bottomLeft = point(3)
        guard let out = f.outputImage, out.extent.width > 8, out.extent.height > 8, !out.extent.isInfinite else { return nil }
        // No more pixels than the photograph has.
        let long = min(maxSide, max(out.extent.width, out.extent.height)), width = (ratio >= 1 ? long : long * ratio).rounded(), height = (ratio >= 1 ? long / ratio : long).rounded()
        var image = out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY)).transformed(by: CGAffineTransform(scaleX: width / out.extent.width, y: height / out.extent.height))
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        image = image.clampedToExtent().cropped(to: rect)
        if evensLight, let gain = lightGain(image, rect) {
            image = image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: gain]).cropped(to: rect)
        }
        return CGColorSpace(name: CGColorSpace.sRGB).flatMap { context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: $0) }
    }

    /// What to multiply with to make the bare paper the same everywhere. The light on a sheet changes slowly, so a smooth
    /// surface is fitted through the brightest places, and dark areas, which are drawing, are left out of it.
    private static func lightGain(_ image: CIImage, _ rect: CGRect) -> CIImage? {
        let n = 24, cell = 8, w = n * cell
        let small = image.transformed(by: CGAffineTransform(scaleX: Double(w) / rect.width, y: Double(w) / rect.height))
        var pixels = [Float](repeating: 0, count: w * w * 4)
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        pixels.withUnsafeMutableBytes { b in if let p = b.baseAddress { context.render(small, toBitmap: p, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: w), format: .RGBAf, colorSpace: space) } }
        var cells: [(place: V2, colour: V3)] = []
        for y in 0..<n {
            for x in 0..<n {
                // The paper between the marks: the bright end of the cell.
                var c: [V3] = []
                for j in 0..<cell { for i in 0..<cell { let k = ((y * cell + j) * w + x * cell + i) * 4; c.append(V3(Double(pixels[k]), Double(pixels[k + 1]), Double(pixels[k + 2]))) } }
                c.sort { $0.y < $1.y }
                let top = c[(c.count * 7 / 10)..<(c.count * 19 / 20)], mean = top.reduce(.zero, +) / Double(top.count)
                if mean.min() > 0.002 { cells.append((V2(Double(x) + 0.5, Double(y) + 0.5) / Double(n) * 2 - 1, mean)) }
            }
        }
        guard cells.count > n * n / 3 else { return nil }
        func basis(_ p: V2) -> [Double] { [1, p.x, p.y, p.x * p.x, p.x * p.y, p.y * p.y] }
        func value(_ f: [Double], _ p: V2) -> Double { zip(f, basis(p)).reduce(0) { $0 + $1.0 * $1.1 } }
        var used = cells, green: [Double] = []
        for round in 0..<8 {
            guard let f = fit(used.map { (basis($0.place), log($0.colour.y)) }) else { return nil }
            green = f
            // Darker than the paper around it: that is drawing.
            let limit = round < 4 ? 0.0 : -0.04
            let kept = cells.filter { log($0.colour.y) - value(f, $0.place) > limit }
            if kept.count < n * n / 12 { break }
            used = kept
        }
        guard let red = fit(used.map { (basis($0.place), log($0.colour.x)) }), let blue = fit(used.map { (basis($0.place), log($0.colour.z)) }) else { return nil }
        let m = 64
        var gain = [Float](repeating: 1, count: m * m * 4)
        for y in 0..<m {
            for x in 0..<m {
                // Rows of a bitmap run from the top, as they did when the cells were read.
                let p = V2(Double(x) + 0.5, Double(y) + 0.5) / Double(m) * 2 - 1
                for (c, f) in [red, green, blue].enumerated() { gain[(y * m + x) * 4 + c] = Float((0.86 / exp(value(f, p))).clamped(0.4, 12)) }
            }
        }
        let map = CIImage(bitmapData: gain.withUnsafeBytes { Data($0) }, bytesPerRow: m * 16, size: CGSize(width: m, height: m), format: .RGBAf, colorSpace: space)
        return map.clampedToExtent().transformed(by: CGAffineTransform(scaleX: rect.width / Double(m), y: rect.height / Double(m))).cropped(to: rect)
    }

    /// Least squares for six unknowns.
    private static func fit(_ rows: [([Double], Double)]) -> [Double]? {
        let n = 6
        var a = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for (b, y) in rows { for i in 0..<n { for j in 0..<n { a[i][j] += b[i] * b[j] }; a[i][n] += b[i] * y } }
        // A little stiffness keeps corners without paper from running away.
        for i in 1..<n { a[i][i] += Double(rows.count) * 0.002 }
        for i in 0..<n {
            guard let p = (i..<n).max(by: { abs(a[$0][i]) < abs(a[$1][i]) }), abs(a[p][i]) > 1e-10 else { return nil }
            a.swapAt(i, p)
            for r in 0..<n where r != i { let k = a[r][i] / a[i][i]; for c in i...n { a[r][c] -= k * a[i][c] } }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }
}
