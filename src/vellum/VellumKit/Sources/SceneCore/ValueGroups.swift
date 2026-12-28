import Geometry
import Foundation

/// The few values that describe a picture best, as squinting finds them: lightnesses are grouped so that each differs
/// as little as possible from the value of its group (Fisher's natural breaks).
public struct ValueGroups: Hashable, Sendable {
    /// Lightness of each group, darkest first, 0 to 100.
    public let values: [Double]
    /// Lightness at which one group ends and the next begins. One fewer than `values`.
    public let limits: [Double]

    public init(_ lightness: [Float], count: Int) {
        // One bin for each step of lightness.
        var weight = [Double](repeating: 0, count: 101)
        for l in lightness where l.isFinite { weight[Int(l.rounded()).clamped(0, 100)] += 1 }
        var w = [0.0], s = [0.0], q = [0.0]
        for (i, n) in weight.enumerated() {
            let v = Double(i)
            w.append(w[i] + n); s.append(s[i] + n * v); q.append(q[i] + n * v * v)
        }
        /// Squared error of putting bins a..<b in one group.
        func cost(_ a: Int, _ b: Int) -> Double {
            let n = w[b] - w[a], t = s[b] - s[a]
            return n > 0 ? max(0, q[b] - q[a] - t * t / n) : 0
        }
        let k = min(count, weight.count { $0 > 0 })
        guard k > 0 else { values = []; limits = []; return }
        var best = (0...101).map { cost(0, $0) }, cuts: [[Int]] = []
        for _ in 1..<max(k, 1) {
            var next = best, from = [Int](repeating: 0, count: 102)
            for b in 1...101 { for a in 0..<b where best[a] + cost(a, b) < next[b] - 1e-9 { next[b] = best[a] + cost(a, b); from[b] = a } }
            best = next
            cuts.append(from)
        }
        var ends = [101]
        for c in cuts.reversed() where ends[0] > 0 { ends.insert(c[ends[0]], at: 0) }
        ends = ends.filter { $0 > 0 }
        var found: [Double] = [], edges: [Double] = [], a = 0
        for b in ends {
            let n = w[b] - w[a]
            if n > 0 { found.append((s[b] - s[a]) / n); edges.append(Double(b) - 0.5) }
            a = b
        }
        values = found
        limits = Array(edges.dropLast())
    }

    public func value(of lightness: Double) -> Double { values[limits.firstIndex { lightness < $0 } ?? values.count - 1] }
}
