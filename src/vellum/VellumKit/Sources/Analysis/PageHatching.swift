import Foundation
import Geometry
import simd

// Blocks of hatching.
extension InkSheet {
    enum Weave { case parallel, crossed, wrapped, dots }
    private struct Block {
        var region: [V2], weave: Weave
        var tone: Double
        /// Spread of the gaps between lines, as a share of the middle gap.
        var gaps: Double
        /// Spread of the direction of lines, in degrees.
        var fan: Double
        /// Spread of tone over the block, as a share of its tone.
        var patches: Double
        var angle: Double
        /// Where the gaps go wrong: the widest one.
        var widest: [V2] = []
    }

    func blocks(asSteps: Bool) -> [PageItem] {
        let ink = inked, reach = max(Int(scale * 0.0165), 3)
        // Lines grow together to a block. What is left after shrinking again is the block itself.
        let solid = grown(grown(ink, by: reach), by: -reach), (angle, clear) = directions(max(height / 260, 3))
        let blocks = groups(solid, atLeast: Int(scale * scale * 0.0012)).compactMap { block($0, solid, angle, clear) }
        var items = blocks.map(item)
        items = Self.inReadingOrder(items)
        if asSteps { steps(&items) }
        return items
    }

    private func block(_ part: [Int], _ solid: [Bool], _ angle: [Double], _ clear: [Double]) -> Block? {
        let hull = hull(part), lo = hull.reduce(V2(9, 9)) { simd_min($0, $1) }, hi = hull.reduce(V2(-9, -9)) { simd_max($0, $1) }, size = hi - lo
        guard size.min() > 0.035, size.max() < 0.6 else { return nil }
        let tone = part.reduce(0) { $0 + map.ink[$1] } / Double(part.count)

        // How the ink runs, over the block and in each part of it.
        let n = 36
        var turns = [Double](repeating: 0, count: n)
        let cells = 4
        var cell = [(c: Double, s: Double, w: Double, ink: Double, count: Double)](repeating: (0, 0, 0, 0, 0), count: cells * cells)
        for i in part {
            let q = (place(i) - lo) / size, k = min(Int(q.y * Double(cells)), cells - 1) * cells + min(Int(q.x * Double(cells)), cells - 1)
            cell[k].ink += map.ink[i]
            cell[k].count += 1
            guard map.ink[i] > least * 0.8 else { continue }
            let w = clear[i] * clear[i]
            turns[Int(angle[i] / .pi * Double(n)) % n] += w
            cell[k].c += cos(2 * angle[i]) * w
            cell[k].s += sin(2 * angle[i]) * w
            cell[k].w += w
        }
        let inked = Double(part.count { map.ink[$0] > least * 0.8 })
        let total = turns.reduce(0, +), smooth = (0..<n).map { (turns[($0 + n - 1) % n] + turns[$0] * 2 + turns[($0 + 1) % n]) / 4 }
        guard total > 0, inked > 0 else { return nil }
        let first = smooth.indices.max { smooth[$0] < smooth[$1] } ?? 0
        let second = smooth.indices.filter { let d = abs($0 - first); return min(d, n - d) >= 4 && smooth[$0] >= smooth[($0 + 1) % n] && smooth[$0] >= smooth[($0 + n - 1) % n] }.max { smooth[$0] < smooth[$1] }
        let layers = smooth.indices.count { smooth[$0] > smooth[first] * 0.22 && smooth[$0] >= smooth[($0 + 1) % n] && smooth[$0] > smooth[($0 + n - 1) % n] }
        // The exact direction around a peak.
        func exact(_ k: Int) -> Double { var c = 0.0, s = 0.0; for d in -2...2 { let j = (k + d + n) % n, a = (Double(j) + 0.5) / Double(n) * .pi; c += cos(2 * a) * turns[j]; s += sin(2 * a) * turns[j] }; let t = atan2(s, c) / 2; return t < 0 ? t + .pi : t }
        let full = cell.filter { $0.count > Double(part.count) / Double(cells * cells) * 0.45 && $0.w > 0 }
        let local = full.isEmpty ? 0 : full.reduce(0) { $0 + ($1.c * $1.c + $1.s * $1.s).squareRoot() / $1.w } / Double(full.count)
        let whole = (0..<n).reduce(V2.zero) { let a = (Double($1) + 0.5) / Double(n) * 2 * .pi; return $0 + V2(cos(a), sin(a)) * turns[$1] }, global = length(whole) / total
        // Dots are short: along the main direction the ink stops at once.
        let main = exact(first), run = runLength(part, main, solid)
        // Where the direction changes along the lines, they wrap. Where it changes from line to line, they fan out.
        let mean = atan2(whole.y, whole.x) / 2, u = V2(cos(mean), sin(mean)), off = full.map { (atan2($0.s, $0.c) / 2 - mean).remainder(dividingBy: .pi).degrees }
        func drift(_ axis: V2) -> Double {
            let at = cell.indices.filter { cell[$0].count > Double(part.count) / Double(cells * cells) * 0.45 && cell[$0].w > 0 }.map { dot(V2(Double($0 % cells) - 1.5, Double($0 / cells) - 1.5) * size, axis) }
            return abs(zip(at, off).reduce(0) { $0 + $1.0 * $1.1 })
        }
        let weave: Weave = run < 0.0085 ? .dots : local > 0.8 && (global > 0.93 || drift(u) < drift(V2(-u.y, u.x))) ? .parallel : local > 0.87 ? .wrapped : second.map { smooth[$0] > smooth[first] * 0.22 } ?? false ? .crossed : .parallel

        var angles = [main]
        if weave == .crossed, let second { angles.append(exact(second)) }
        // With three layers or more the gaps close, and only the tone is left to judge.
        let measured = weave == .dots || (weave == .crossed && layers > 2) ? [] : angles.map { gaps(lo, hi, $0, solid, short: weave == .wrapped, weave: weave) }
        // Directions of the lines in each part of a parallel block.
        let fan = weave == .parallel && full.count > 3 ? (off.reduce(0) { $0 + $1 * $1 } / Double(off.count)).squareRoot() : 0
        let tones = full.map { $0.ink / $0.count }, middle = tones.reduce(0, +) / Double(max(tones.count, 1)), patches = middle > 0 ? (tones.reduce(0) { $0 + ($1 - middle) * ($1 - middle) } / Double(max(tones.count, 1))).squareRoot() / middle : 0
        let worst = measured.max { $0.spread < $1.spread }
        return Block(region: hull, weave: weave, tone: tone, gaps: measured.isEmpty ? 0 : measured.reduce(0) { $0 + $1.spread } / Double(measured.count), fan: fan, patches: patches, angle: main, widest: worst?.widest ?? [])
    }

    /// Middle length of the ink along a direction.
    private func runLength(_ part: [Int], _ t: Double, _ solid: [Bool]) -> Double {
        let d = V2(cos(t), sin(t)), step = 1 / scale
        var all: [Double] = []
        for i in stride(from: 0, to: part.count, by: max(part.count / 900, 1)) where map.ink[part[i]] > least {
            let p = place(part[i])
            var l = 0.0
            for s in [1.0, -1] { var k = 1.0; while k < 40, map.ink(at: p + d * (s * k * step)) > least * 0.6 { k += 1 }; l += k * step }
            all.append(l)
        }
        all.sort()
        return all.isEmpty ? 0 : all[all.count / 2]
    }

    /// The gaps between lines, along cuts square to them.
    private func gaps(_ lo: V2, _ hi: V2, _ t: Double, _ solid: [Bool], short: Bool, weave: Weave) -> (spread: Double, widest: [V2]) {
        let d = V2(cos(t), sin(t)), n = V2(-d.y, d.x), m = (lo + hi) / 2, half = length(hi - lo) / 2, step = 0.7 / scale, wide = short ? 0.0025 : 0.011
        func isInside(_ p: V2) -> Bool { let x = Int(p.x * scale), y = Int(p.y * scale); return x >= 0 && y >= 0 && x < width && y < height && solid[y * width + x] }
        var spreads: [Double] = [], widest: (gap: Double, line: [V2]) = (0, [])
        for cut in short ? [-0.03, 0, 0.03] : [-0.5, -0.25, 0, 0.25, 0.5] {
            let c = m + d * (cut * half)
            var profile: [Double] = [], at: [Double] = []
            var s = -half
            while s <= half {
                let p = c + n * s
                if isInside(p) {
                    // Averaged along the lines, so that lines of another layer count little.
                    var sum = 0.0
                    for k in -4...4 { sum += map.ink(at: p + d * (wide * Double(k) / 4)) }
                    profile.append(sum / 9)
                    at.append(s)
                }
                s += step
            }
            guard profile.count > 20 else { continue }
            let top = profile.sorted()[profile.count * 9 / 10], r = 2
            var lines: [Double] = [], low = 0.0
            // A line is a top that rises clearly above the paper on both sides.
            for i in r..<(profile.count - r) {
                low = min(low, profile[i])
                if profile[i] > top * 0.42, (1...r).allSatisfy({ profile[i] >= profile[i - $0] && profile[i] > profile[i + $0] }) {
                    if let last = lines.last, low > min(profile[i], top) * 0.72 { if at[i] - last > 0.004 { lines.append(at[i]) } } else { lines.append(at[i]) }
                    low = profile[i]
                }
            }
            let g = zip(lines, lines.dropFirst()).map { $1 - $0 }
            guard g.count > 3 else { continue }
            let middle = g.sorted()[g.count / 2], mean = g.reduce(0) { $0 + min(abs($1 - middle), middle * 1.2) } / Double(g.count)
            spreads.append(mean / middle)
            if let k = g.indices.max(by: { g[$0] < g[$1] }), g[k] / middle > widest.gap { widest = (g[k] / middle, [c + n * lines[k], c + n * lines[k + 1]]) }
        }
        spreads.sort()
        return (spreads.isEmpty ? 0 : spreads[spreads.count / 2], widest.gap > 1.5 ? widest.line : [])
    }

    private func item(_ b: Block) -> PageItem {
        let name = switch b.weave { case .parallel: "Parallel lines"; case .crossed: "Crossed lines"; case .wrapped: "Lines that wrap"; case .dots: "Dots" }
        let gapError = b.gaps / (b.weave == .crossed ? 0.36 : 0.27), fanError = b.fan / 5.5, patchError = max(b.patches - 0.06, 0) / (b.weave == .dots ? 0.4 : 0.32), error = max(gapError, fanError, patchError)
        var title = "\(name), \(error < 0.6 ? "very even" : "even")", statement: String, advice: String, marks: [Finding.Mark] = []
        if error < 1 {
            statement = b.weave == .dots ? "The tone is the same all over, \(whole(b.tone * 100))% dark." : "The gaps stay within \(whole(max(b.gaps * 100, 3)))% of each other, and the tone is \(whole(b.tone * 100))% dark."
            advice = "Look for the difference with your other blocks. This is the rhythm to repeat."
        } else if error == gapError {
            title = "\(name), uneven gaps"
            statement = "The gaps between the lines differ by \(whole(b.gaps * 100))% on average." + (b.widest.isEmpty ? "" : " The widest one is marked.")
            advice = "Watch the white between the lines, not the line you are drawing. Keep one steady rhythm."
            if !b.widest.isEmpty { marks = [Finding.Mark(b.widest, .drawn)] }
        } else if error == fanError {
            title = "\(name) that fan out"
            statement = "The direction of the lines changes by about \(whole(b.fan * 2))° from one side to the other."
            advice = "Your hand turned around the wrist. Slide the whole hand along after every few lines."
        } else {
            title = "\(name), patchy tone"
            statement = "Some parts are clearly darker than others."
            advice = "Use the same pressure from the first line to the last, and lift the pencil before you turn back."
        }
        return PageItem(id: 0, region: b.region, error: error, title: title, statement: statement, advice: advice, marks: marks, tone: b.tone)
    }

    /// Judges each block against its neighbours in the row: every step has to be seen, and the steps should be alike.
    private func steps(_ items: inout [PageItem]) {
        var rows: [[Int]] = []
        for i in items.indices { if let r = rows.last, let l = r.last, items[i].centre.x > items[l].centre.x { rows[rows.count - 1].append(i) } else { rows.append([i]) } }
        for r in rows where r.count > 2 {
            let tones = r.map { items[$0].tone ?? 0 }, up = tones[tones.count - 1] >= tones[0] ? 1.0 : -1, range = abs(tones[tones.count - 1] - tones[0]), fair = range / Double(r.count - 1)
            for (k, i) in r.enumerated() where k > 0 {
                // After a block that is out of order, the row goes on from the one before that.
                let last = up > 0 ? tones[..<k].max() ?? 0 : tones[..<k].min() ?? 0
                let step = (tones[k] - last) * up, before = whole(last * 100), now = whole(tones[k] * 100)
                // Less than a third of an even step is hard to see. Wrong order is worse.
                let error = step <= 0 ? 1.6 : step < fair * 0.35 ? 1.2 : step > fair * 2 ? 1.05 : 0.0
                if error > items[i].error ?? 0 {
                    items[i].error = error
                    items[i].marks = []
                    if step <= 0 {
                        (items[i].title, items[i].statement) = ("Out of order", "It is \(now)% dark, and the block before it is \(before)%. It should be \(up > 0 ? "darker" : "lighter").")
                        items[i].advice = "Squint, so that the lines disappear and only the tone is left. Then compare."
                    } else if step < fair {
                        (items[i].title, items[i].statement) = ("Too close to the one before", "It goes from \(before)% to \(now)% dark. An even step here is about \(whole(fair * 100))%.")
                        items[i].advice = "Set the lightest and the darkest first, then the middle one between them."
                    } else {
                        (items[i].title, items[i].statement) = ("A jump", "It goes from \(before)% to \(now)% dark at once. An even step here is about \(whole(fair * 100))%.")
                        items[i].advice = "Add tone in thin layers, and stop to compare after each."
                    }
                }
            }
        }
    }
}
