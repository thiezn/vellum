import CoreGraphics
import Foundation
import Geometry
import simd

/// How dark the pencil made every place of a page. Places are in page units: the height is 1, y runs down.
struct InkMap: Sendable {
    let width: Int, height: Int
    /// 0 is bare paper, 1 is black.
    let ink: [Double]
    /// The same, blurred: tone without lines.
    let tone: [Double]
    var aspect: Double { Double(width) / Double(height) }

    init?(_ image: CGImage, side: Int = 1100) {
        guard let m = LightMap(image, side: side) else { return nil }
        let (w, h) = (m.width, m.height)
        // The colour of the bare paper, place by place: the light end of what is found in each field of a coarse grid.
        let n = 12, all = stride(from: 0, to: m.grey.count, by: 7).map { m.grey[$0] }.sorted(), white = max(all[all.count * 9 / 10], 0.05)
        var paper = [Double](repeating: white, count: n * n)
        for j in 0..<n { for i in 0..<n {
            var v: [Double] = []
            for y in stride(from: j * h / n, to: (j + 1) * h / n, by: 3) { for x in stride(from: i * w / n, to: (i + 1) * w / n, by: 3) { v.append(m.grey[y * w + x]) } }
            v.sort()
            // A field full of tone says nothing about the paper below it.
            if let p = v.isEmpty ? nil : v[v.count * 9 / 10] { paper[j * n + i] = max(p, white * 0.93) }
        } }
        var out = [Double](repeating: 0, count: w * h)
        for y in 0..<h {
            let v = ((Double(y) + 0.5) / Double(h) * Double(n) - 0.5).clamped(0, Double(n - 1)), j = min(Int(v), n - 2), t = v - Double(j)
            for x in 0..<w {
                let u = ((Double(x) + 0.5) / Double(w) * Double(n) - 0.5).clamped(0, Double(n - 1)), i = min(Int(u), n - 2), s = u - Double(i), k = j * n + i
                let p = (paper[k] * (1 - s) + paper[k + 1] * s) * (1 - t) + (paper[k + n] * (1 - s) + paper[k + n + 1] * s) * t
                out[y * w + x] = max((p - m.grey[y * w + x]) / p - 0.025, 0)
            }
        }
        (width, height, ink) = (w, h, out)
        tone = Self.blurred(Self.blurred(out, w, h, h / 90), w, h, h / 90)
    }

    /// Mean over a square, in one pass per direction.
    private static func blurred(_ a: [Double], _ w: Int, _ h: Int, _ r: Int) -> [Double] {
        func pass(_ a: [Double], _ n: Int, _ rows: Int, _ at: (Int, Int) -> Int) -> [Double] {
            var out = a
            for j in 0..<rows {
                var sum = 0.0, count = 0
                for i in 0..<min(r, n) { sum += a[at(i, j)]; count += 1 }
                for i in 0..<n {
                    if i + r < n { sum += a[at(i + r, j)]; count += 1 }
                    if i - r - 1 >= 0 { sum -= a[at(i - r - 1, j)]; count -= 1 }
                    out[at(i, j)] = sum / Double(count)
                }
            }
            return out
        }
        return pass(pass(a, w, h) { $1 * w + $0 }, h, w) { $0 * w + $1 }
    }

    private func value(_ a: [Double], _ p: V2) -> Double {
        let x = p.x * Double(height) - 0.5, y = p.y * Double(height) - 0.5
        guard x >= 0, y >= 0, x < Double(width - 1), y < Double(height - 1) else { return 0 }
        let i = Int(x), j = Int(y), u = x - Double(i), v = y - Double(j), k = j * width + i
        return (a[k] * (1 - u) + a[k + 1] * u) * (1 - v) + (a[k + width] * (1 - u) + a[k + width + 1] * u) * v
    }
    func ink(at p: V2) -> Double { value(ink, p) }
    func tone(at p: V2) -> Double { value(tone, p) }

    /// How much a place looks like a line across the direction `n`: darker than both of its sides.
    func line(at p: V2, across n: V2) -> Double {
        let c = value(ink, p)
        guard c > 0.01 else { return 0 }
        let d = n * 0.0065
        return max(c - 0.5 * (value(ink, p + d) + value(ink, p - d)), 0)
    }

    /// The box that holds nearly all strong marks, or nil for an empty page.
    var extent: (lo: V2, hi: V2)? {
        var columns = [Double](repeating: 0, count: width), rows = [Double](repeating: 0, count: height), total = 0.0
        // The very edge of a page often shows a sliver of table or shadow.
        let m = height / 60
        for y in m..<(height - m) { for x in m..<(width - m) { let v = ink[y * width + x], s = v * v; columns[x] += s; rows[y] += s; total += s } }
        guard total / Double(width * height) > 2e-5 else { return nil }
        func ends(_ a: [Double]) -> (Double, Double) {
            var sum = 0.0, lo = 0, hi = a.count - 1
            for i in a.indices { sum += a[i]; if sum > total * 0.006 { lo = i; break } }
            sum = 0
            for i in a.indices.reversed() { sum += a[i]; if sum > total * 0.006 { hi = i; break } }
            return (Double(lo) / Double(height), Double(hi) / Double(height))
        }
        let x = ends(columns), y = ends(rows)
        return x.1 - x.0 > 0.03 && y.1 - y.0 > 0.03 ? (V2(x.0, y.0), V2(x.1, y.1)) : nil
    }
}
