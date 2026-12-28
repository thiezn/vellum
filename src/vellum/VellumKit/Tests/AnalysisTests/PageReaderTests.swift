@testable import Analysis
import CoreGraphics
import Exercises
import Foundation
import Geometry
import StageEngine
import Testing
import simd

/// A filled page as a photograph on a table, drawn by a hand that shakes a little. `change` moves places of a stroke, by its number.
private func sheet(_ strokes: [Stroke], seed: UInt64 = 1, wobble: Double = 0.0012, isPhotographed: Bool = true, _ change: (Int, V2) -> V2 = { $1 }) async -> CGImage? {
    var rng = SeededRandom(seed: seed)
    let loose = strokes.enumerated().map { i, s in
        var t = s
        let a = V2(rng.value(-1...1), rng.value(-1...1)) * wobble, b = V2(rng.value(-1...1), rng.value(-1...1)) * wobble, n = Double(max(s.points.count - 1, 1))
        t.points = s.points.enumerated().map { k, p in var q = p; let u = Double(k) / n; q.position = change(i, p.position) + a * (1 - u) + b * u; return q }
        return t
    }
    let h = 1400.0, w = (h * PageTask.aspect).rounded()
    guard let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.setFillColor(CGColor(srgbRed: 0.95, green: 0.945, blue: 0.93, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.translateBy(x: 0, y: h)
    c.scaleBy(x: 1, y: -1)
    PlateRenderer.draw(loose, in: c, rect: CGRect(x: 0, y: 0, width: w, height: h))
    guard let flat = c.makeImage(), isPhotographed else { return c.makeImage() }
    guard let shot = SamplePhoto.make(flat, tilt: 18, turn: 5, seed: seed, width: 2400) else { return nil }
    return await PageFlattener.flatten(shot.photo, page: await PageFinder.find(in: shot.photo.image) ?? shot.page, maxSide: 2200)
}

struct PageReaderTests {
    private static let counts: [PageTask: Int] = [.hatchDirections: 12, .hatchStyles: 8, .hatchSteps: 10, .dotToDot: 16, .freeEllipses: 15, .ellipseRows: 28, .openingEllipses: 18, .freeBoxes: 12, .turnedBoxes: 12, .sharedBoxes: 12]

    /// The example of every page is found whole in a photograph, and there is little to say against it.
    @Test(arguments: PageTask.allCases) func theExampleIsReadAndIsGood(_ task: PageTask) async throws {
        for seed in [1, 4, 7] as [UInt64] {
            let strokes = task.example(seed: seed), page = try #require(await sheet(strokes, seed: seed)), r = await PageReader.read(page, as: task.kind)
            let wanted = Self.counts[task] ?? strokes.count { $0.length > 0.09 }
            print("\(task) \(seed): \(r.items.count) of \(wanted), \(r.great.count) great, worst \(r.items.map { $0.error ?? 9 }.max() ?? -1) \(r.improve.prefix(3).map { "\($0.title) \($0.statement) \($0.centre)" }) \(r.remarks)")
            #expect(r.items.count == wanted, "\(task) \(seed)")
            #expect(r.improve.isEmpty && !r.items.contains { $0.verdict == .unread }, "\(task) \(seed)")
            #expect(r.great.count * 2 >= wanted, "\(task) \(seed)")
        }
    }

    /// The item whose middle lies nearest to a place of the page.
    private func item(_ r: PageReading, _ p: V2) throws -> PageItem { try #require(r.items.min { simd.distance($0.centre, p) < simd.distance($1.centre, p) }) }

    @Test func aBentAndAShakyLineAreToldApart() async throws {
        let strokes = PageTask.lineRows.example(seed: 1), bent = 3, shaky = 9
        func change(_ i: Int, _ p: V2, _ t: Double, _ n: V2) -> V2 { i == bent ? p + n * (0.012 * 4 * t * (1 - t)) : i == shaky ? p + n * (0.0035 * sin(t * 50)) : p }
        // Lines have two points, so they are first divided.
        let fine = strokes.map { s in let p = s.points.map(\.position).resampled(spacing: 0.006); return Stroke(line: p, role: s.role, weight: s.weight) }
        let drawn = fine.enumerated().map { i, s in
            let p = s.points.map(\.position), a = p[0], d = normalize(p[p.count - 1] - a), n = V2(-d.y, d.x)
            return Stroke(line: p.enumerated().map { change(i, $1, Double($0) / Double(p.count - 1), n) }, role: s.role, weight: s.weight)
        }
        let r = await PageReader.read(try #require(await sheet(drawn)), as: .lines)
        func middle(_ i: Int) -> V2 { let p = fine[i].points.map(\.position); return p.reduce(V2.zero, +) / Double(p.count) }
        let b = try item(r, middle(bent)), s = try item(r, middle(shaky))
        print("lines 1: \(b.title): \(b.statement) \(b.error ?? 0) | \(s.title) \(s.error ?? 0)")
        #expect(b.title == "It bends" && s.title == "It shakes" && r.improve.count == 2)
    }

    @Test func aLineThatMissesThePointIsFound() async throws {
        let strokes = PageTask.fans.example(seed: 2), wrong = 4, p = strokes[wrong].points.map(\.position), m = (p[0] + p[p.count - 1]) / 2, a = 7.0.radians
        let page = try #require(await sheet(strokes) { i, q in i == wrong ? m + V2(cos(a) * (q - m).x - sin(a) * (q - m).y, sin(a) * (q - m).x + cos(a) * (q - m).y) : q })
        let r = await PageReader.read(page, as: .fans), f = try item(r, m)
        print("fans 1: \(f.title): \(f.statement) \(r.improve.count)")
        #expect(f.title == "It misses the point" && f.statement.contains("7") && r.improve.count == 1 && !f.guides.isEmpty)
    }

    @Test func ellipsesWithFaultsAreNamed() async throws {
        let strokes = PageTask.freeEllipses.example(seed: 3), wanted = ["Pointed ends", "Flat sides"]
        // The flattest two, one made into a lemon and one into a running track.
        func shape(_ s: Stroke) -> InkSheet.Oval { InkSheet.oval(s.points.map(\.position)) ?? InkSheet.Oval(centre: .zero, long: 1, short: 1, turn: 0) }
        let flat = strokes.indices.filter { shape(strokes[$0]).long > 0.07 && shape(strokes[$0]).ratio > 0.4 }.sorted { shape(strokes[$0]).ratio < shape(strokes[$1]).ratio }.prefix(2)
        let page = try #require(await sheet(strokes) { i, p in
            guard let k = flat.firstIndex(of: i) else { return p }
            let o = shape(strokes[i]), d = p - o.centre, c = cos(o.turn), s = sin(o.turn), x = (c * d.x + s * d.y) / o.long, y = (-s * d.x + c * d.y) / o.short
            let ny = k == 0 ? (y < 0 ? -1 : 1) * (1 - abs(x).clamped(0, 1)) * (1 + 0.35 * abs(x).clamped(0, 1)) : (y < 0 ? -1 : 1) * min(pow(max(1 - pow(abs(x).clamped(0, 1), 5), 0), 0.5), 1) * 0.9
            return o.centre + V2(c * x * o.long - s * ny * o.short, s * x * o.long + c * ny * o.short)
        })
        let r = await PageReader.read(page, as: .ellipses)
        for (k, i) in flat.enumerated() {
            let e = try item(r, shape(strokes[i]).centre)
            print("ovals \(k): \(e.title): \(e.statement) \(e.error ?? 0)")
            #expect(e.title == wanted[k])
        }
        #expect(r.improve.count == 2)
    }

    @Test func oneEllipseThatIsUnlikeItsRowIsFound() async throws {
        let strokes = PageTask.ellipseRows.example(seed: 2), odd = 9, o = try #require(InkSheet.oval(strokes[odd].points.map(\.position)))
        let page = try #require(await sheet(strokes) { i, p in
            guard i == odd else { return p }
            let d = p - o.centre, n = V2(-sin(o.turn), cos(o.turn))
            return p + n * dot(d, n) * 0.4
        })
        let r = await PageReader.read(page, as: .equalEllipses), e = try item(r, o.centre)
        print("rows 1: \(e.title): \(e.statement); \(r.improve.count)")
        #expect(e.title == "Rounder than its row" && r.improve.count == 1)
    }

    /// A corner pulled out of place turns the edges that end in it, and the box that has it is the one to look at.
    @Test(arguments: [2, 5, 6] as [UInt64]) func aBoxWithAWrongEdgeIsFound(_ seed: UInt64) async throws {
        let strokes = PageTask.freeBoxes.example(seed: seed), box = 5, own = (box * 9)..<(box * 9 + 9), corner = strokes[box * 9 + 5].points[0].position
        let page = try #require(await sheet(strokes) { i, p in own.contains(i) && distance(p, corner) < 0.004 ? p + V2(0.022, 0.03) : p })
        let middle = strokes[own].flatMap { $0.points.map(\.position) }.reduce(V2.zero, +) / 18.0
        let r = await PageReader.read(page, as: .boxes), b = try item(r, middle)
        print("box \(seed): \(b.title): \(b.statement) \(b.error ?? 0); others \(r.improve.count - 1)")
        #expect(b.verdict == .improve && r.improve.count == 1 && b.guides.count >= 9 && !b.marks.isEmpty)
    }

    @Test func hatchingWithFaultsIsNamed() async throws {
        let strokes = PageTask.hatchDirections.example(seed: 5)
        // Blocks are told apart by where they stand: four columns, three rows.
        func cell(_ p: V2) -> (Int, Int) { (min(Int((p.x - 0.07) / ((PageTask.aspect - 0.14) / 4)), 3), min(Int((p.y - 0.07) / (0.86 / 3)), 2)) }
        func middle(_ c: (Int, Int)) -> V2 { V2(0.07 + (Double(c.0) + 0.5) * (PageTask.aspect - 0.14) / 4, 0.07 + (Double(c.1) + 0.5) * 0.86 / 3) }
        var rng = SeededRandom(seed: 3)
        let shifts = strokes.map { _ in rng.value(-0.0065...0.0065) }
        let page = try #require(await sheet(strokes) { i, p in
            let q = strokes[i].points.map(\.position), m = (q[0] + q[q.count - 1]) / 2, c = cell(m), d = normalize(q[q.count - 1] - q[0]), n = V2(-d.y, d.x)
            // One block with lines at random distances, one where they spread like a fan.
            if c == (1, 0) { return p + n * shifts[i] }
            if c == (2, 1) { let o = middle(c), across = dot(m - o, n); return p + n * (across * dot(p - o, d) * 4.2) }
            return p
        })
        let r = await PageReader.read(page, as: .hatching), a = try item(r, middle((1, 0))), b = try item(r, middle((2, 1)))
        print("hatch 1: \(a.title): \(a.statement) \(a.error ?? 0) | \(b.title): \(b.statement) \(b.error ?? 0) | \(r.improve.count) \(r.summary)")
        #expect(a.title.contains("uneven gaps") && b.title.contains("fan out") && r.improve.count == 2)
    }

    @Test func aStepOutOfOrderIsFound() async throws {
        // The third and the fourth block of the first row change places.
        let strokes = PageTask.hatchSteps.example(seed: 2), w = (PageTask.aspect - 0.14) / 5
        let page = try #require(await sheet(strokes) { i, p in
            let q = strokes[i].points.map(\.position), m = (q[0] + q[q.count - 1]) / 2, k = Int((m.x - 0.07) / w)
            return m.y < 0.5 && (k == 2 || k == 3) ? p + V2(k == 2 ? w : -w, 0) : p
        })
        let r = await PageReader.read(page, as: .steps)
        print("steps 1: \(r.items.map { Int((($0.tone ?? 0) * 100).rounded()) }) \(r.improve.map { "\($0.title): \($0.statement)" })")
        #expect(r.items.count == 10 && r.items[3].title == "Out of order" && r.items[5...].allSatisfy { $0.title != "Out of order" })
    }

    @Test func aPageWithoutTheThingSaysSo() async throws {
        let lines = await PageReader.read(try #require(await sheet(PageTask.dotToDot.example(seed: 1))), as: .boxes)
        print("other 1: \(lines.items.map(\.title)) \(lines.remarks)")
        #expect(lines.great.isEmpty && !lines.remarks.isEmpty)
        #expect(await PageReader.read(try #require(await sheet([])), as: .hatching).items.isEmpty)
    }
}
