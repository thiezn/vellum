import CoreGraphics
import CoreText
import Foundation
import Geometry
import simd

/// Four small marks around the drawing: a ring at the top left and a dot at each other corner. They are easy to draw by hand,
/// and the ring tells which way is up.
public enum Marks {
    /// Diameter, and the distance of the middle of a mark from the edges of a printed sheet, in metres.
    public static let diameter = 0.008, inset = 0.012

    /// Size of the rectangle between the marks on a printed sheet.
    public static func area(on sheet: Sheet) -> V2 { sheet.size - 2 * inset }

    /// Middles of the marks, from the ring clockwise, from 0 to 1 with y down.
    @concurrent public static func find(in image: CGImage) async -> Quad? { LightMap(image, side: 900)?.marks() }

    static func draw(_ c: CGContext, at p: CGPoint, diameter d: Double, isRing: Bool) {
        let r = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.setStrokeColor(CGColor(gray: 0, alpha: 1))
        if isRing { c.setLineWidth(d * 0.22); c.strokeEllipse(in: r.insetBy(dx: d * 0.11, dy: d * 0.11)) } else { c.fillEllipse(in: r) }
    }

    /// A page to print, in true size.
    public static func pdf(_ sheet: Sheet, isWide: Bool = false) -> Data? {
        let k = 72 / 0.0254, s = isWide ? V2(sheet.size.y, sheet.size.x) : sheet.size
        var box = CGRect(x: 0, y: 0, width: s.x * k, height: s.y * k)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let c = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        c.beginPDFPage(nil)
        let a = inset * k
        for (i, p) in [CGPoint(x: a, y: box.height - a), CGPoint(x: box.width - a, y: box.height - a), CGPoint(x: box.width - a, y: a), CGPoint(x: a, y: a)].enumerated() { draw(c, at: p, diameter: diameter * k, isRing: i == 0) }
        let font = CTFontCreateUIFontForLanguage(.system, 7, nil) ?? CTFontCreateWithName("Helvetica" as CFString, 7, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Vellum, \(sheet.name). Print at 100%.", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.65, alpha: 1)]))
        c.textPosition = CGPoint(x: (box.width - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: a - 2)
        CTLineDraw(line, c)
        c.endPDFPage()
        c.closePDF()
        return data as Data
    }
}

extension LightMap {
    func marks() -> Quad? {
        let n = width * height
        // Darker than the neighbourhood: sums over a square with the help of a running total.
        var total = [Double](repeating: 0, count: (width + 1) * (height + 1))
        for y in 0..<height { var row = 0.0; for x in 0..<width { row += grey[y * width + x]; total[(y + 1) * (width + 1) + x + 1] = total[y * (width + 1) + x + 1] + row } }
        let r = max(width, height) / 22
        var dark = [Bool](repeating: false, count: n)
        for y in 0..<height {
            let a = max(y - r, 0), b = min(y + r + 1, height)
            for x in 0..<width {
                let c = max(x - r, 0), d = min(x + r + 1, width)
                let mean = (total[b * (width + 1) + d] - total[a * (width + 1) + d] - total[b * (width + 1) + c] + total[a * (width + 1) + c]) / Double((b - a) * (d - c))
                dark[y * width + x] = grey[y * width + x] < mean * 0.66 && mean > 0.12
            }
        }
        struct Spot { var place: V2, across: Double, isRing: Bool, paper: Double }
        var spots: [Spot] = [], seen = [Bool](repeating: false, count: n)
        let side = Double(max(width, height)), least = side * 0.0055, most = side * 0.06
        for s in 0..<n where dark[s] && !seen[s] {
            var part = [s], k = 0, lo = SIMD2(s % width, s / width), hi = lo
            seen[s] = true
            while k < part.count {
                let i = part[k], x = i % width, y = i / width
                k += 1
                lo = SIMD2(min(lo.x, x), min(lo.y, y))
                hi = SIMD2(max(hi.x, x), max(hi.y, y))
                for v in max(y - 1, 0)...min(y + 1, height - 1) { for u in max(x - 1, 0)...min(x + 1, width - 1) { let j = v * width + u; if dark[j], !seen[j] { seen[j] = true; part.append(j) } } }
            }
            let w = Double(hi.x - lo.x + 1), h = Double(hi.y - lo.y + 1)
            guard max(w, h) < most, min(w, h) > least, w / h < 2.6, h / w < 2.6, lo.x > 0, lo.y > 0, hi.x < width - 1, hi.y < height - 1 else { continue }
            // Light that is shut in by the mark: flood from outside its box and see what stays dry.
            let bw = hi.x - lo.x + 3, bh = hi.y - lo.y + 3
            var wet = [Bool](repeating: false, count: bw * bh)
            for i in part { wet[(i / width - lo.y + 1) * bw + i % width - lo.x + 1] = true }
            let ink = wet
            var line = [0]
            wet[0] = true
            while let i = line.popLast() {
                let x = i % bw, y = i / bw
                for (u, v) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where u >= 0 && v >= 0 && u < bw && v < bh { let j = v * bw + u; if !wet[j] { wet[j] = true; line.append(j) } }
            }
            let hole = Double(wet.count { !$0 }), filled = Double(part.count) + hole, round = filled / (.pi / 4 * w * h)
            // A round spot, tilted or not, fills its box like an ellipse does. Its middle is ink or, in a ring, paper.
            guard round > 0.72, round < 1.2, hole < filled * 0.75 else { continue }
            var sum = V2.zero
            for y in 0..<bh { for x in 0..<bw where ink[y * bw + x] || !wet[y * bw + x] { sum += V2(Double(x + lo.x) - 0.5, Double(y + lo.y) - 0.5) } }
            // How light it is close around the mark, on the darkest side.
            let m = (sum / filled), reachX = w * 0.95, reachY = h * 0.95
            let around = stride(from: 0.0, to: 2 * .pi, by: .pi / 6).map { t in grey[Int((m.y + sin(t) * reachY).clamped(0, Double(height - 1))) * width + Int((m.x + cos(t) * reachX).clamped(0, Double(width - 1)))] }.sorted()
            spots.append(Spot(place: m, across: (w * h).squareRoot(), isRing: hole > filled * 0.1, paper: around[2]))
        }
        let rings = spots.filter(\.isRing).sorted { $0.across > $1.across }.prefix(10), dots = Array(spots.filter { !$0.isRing }.sorted { $0.across > $1.across }.prefix(22))
        guard dots.count > 2 else { return nil }
        var best: (area: Double, quad: Quad)?
        for ring in rings {
            for i in dots.indices { for j in dots.indices where j > i { for k in dots.indices where k > j {
                let four = [dots[i], dots[j], dots[k]], all = four + [ring], sizes = all.map(\.across)
                guard (sizes.max() ?? 0) < (sizes.min() ?? 0) * 2.4, let light = all.map(\.paper).max(), all.allSatisfy({ $0.paper > light * 0.62 }) else { continue }
                let c = all.reduce(V2.zero) { $0 + $1.place } / 4, start = atan2(ring.place.y - c.y, ring.place.x - c.x)
                func after(_ p: V2) -> Double { let a = atan2(p.y - c.y, p.x - c.x) - start; return a < 0 ? a + 2 * .pi : a }
                let round = four.map(\.place).sorted { after($0) < after($1) }, q = Quad(ring.place, round[0], round[1], round[2])
                // Opposite sides of a sheet do not differ much, however it is seen.
                func ratio(_ a: Int, _ b: Int) -> Double { let u = distance(q[a], q[(a + 1) % 4]), v = distance(q[b], q[(b + 1) % 4]); return max(u, v) / min(u, v) }
                guard q.isConvex, q.area > side * side * 0.03, ratio(0, 2) < 2, ratio(1, 3) < 2 else { continue }
                if q.area > best?.area ?? 0 { best = (q.area, q) }
            } } }
        }
        return best?.quad.scaled(by: V2(1 / Double(width), 1 / Double(height)))
    }
}
