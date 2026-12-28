@testable import Analysis
import CoreGraphics
import Exercises
import Foundation
import Geometry
import SceneCore
import StageEngine
import Testing
import simd

/// A drawing on a page by a hand that makes known mistakes.
struct Hand {
    var seed: UInt64 = 1
    /// Unsteadiness of lines, as a share of the picture's height.
    var wobble = 0.0025
    var size = 0.82, shift = V2.zero, lean = 0.0
    /// Lines of the construction, drawn faintly.
    var drawsThrough = true
    /// Moves places of the plate before they are drawn, by form.
    var bend: @Sendable (V2, Int?) -> V2 = { p, _ in p }

    func draw(_ scene: SceneSpec, tones: [StageKind] = [], page: Double = 1.4142, extra: [Stroke] = []) -> CGImage {
        let builder = StageBuilder(scene, quality: .quick), h = 1200.0, w = h * page, aspect = scene.camera.frame.aspect
        var rng = SeededRandom(seed: seed)
        let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.95, green: 0.945, blue: 0.93, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.translateBy(x: 0, y: h)
        c.scaleBy(x: 1, y: -1)
        let k = min(w / aspect, h) * size, at = CGRect(x: (w - k * aspect) / 2 + shift.x * h, y: (h - k) / 2 + shift.y * h, width: k * aspect, height: k)
        func loose(_ s: Stroke) -> Stroke {
            var t = s
            let a = V2(rng.value(-1...1), rng.value(-1...1)) * wobble, b = V2(rng.value(-1...1), rng.value(-1...1)) * wobble, phase = rng.value(0...6), n = Double(max(s.points.count - 1, 1)), m = V2(aspect, 1) / 2
            t.points = s.points.enumerated().map { i, p in
                var q = p
                let u = Double(i) / n, d = bend(p.position, s.formID) + a * (1 - u) + b * u + V2(0, sin(phase + u * 5) * wobble * 0.4) - m
                q.position = m + V2(d.x * cos(lean) - d.y * sin(lean), d.x * sin(lean) + d.y * cos(lean))
                return q
            }
            return t
        }
        if drawsThrough { PlateRenderer.draw(builder.stage(.forms).strokes.map(loose), in: c, rect: at, opacity: 0.5) }
        for t in tones { PlateRenderer.draw(builder.stage(t).strokes.map(loose), in: c, rect: at) }
        PlateRenderer.draw((builder.stage(.contour).strokes + extra).map(loose), in: c, rect: at)
        return c.makeImage()!
    }
}

func drill(_ id: String, _ seed: UInt64 = 4) throws -> SceneSpec { Generator.scene(try #require(Course.drill(id)), seed: seed) }

struct CritiqueTests {
    /// Families as the learner drew them: edges of another scene, or bent ones.
    @Test(arguments: ["form.box.1", "form.box.2", "form.box.3", "form.cylinder.2", "figure.gesture.1", "portrait.guides.2", "hands.block.1", "light.shadows.2"]) func aCarefulDrawingHasNothingToFix(_ id: String) async throws {
        for seed in [3, 8] as [UInt64] {
            let scene = try drill(id, seed), c = await Critic.review(Hand(seed: seed, size: seed == 3 ? 0.82 : 0.6, shift: seed == 3 ? .zero : V2(0.08, -0.05)).draw(scene), scene: scene)
            print("\(id) \(seed): \(c.sureness) \(c.match.formatted(.number.precision(.fractionLength(2)))) best: \(c.strength?.statement ?? "-") worst: \(c.findings.first.map { "\($0.statement) \($0.error)" } ?? "-")")
            #expect(c.sureness == .good && c.fixes.isEmpty, "\(id) \(seed): \(c.match) \(c.fixes.map(\.statement))")
            #expect(c.strength != nil, "\(id) \(seed)")
        }
    }

    /// How much of what is shown as drawn lies on a line of the page, at its worst.
    private func honesty(_ c: Critique, _ page: CGImage) throws -> Double {
        let map = try #require(InkMap(page))
        return c.findings.flatMap(\.marks).filter { $0.role == .drawn }.map { m in
            let p = m.points.resampled(spacing: 0.01)
            return Double(p.count { q in (-4...4).contains { v in (-4...4).contains { u in map.ink(at: q + V2(Double(u), Double(v)) * 0.0012) > 0.05 } } }) / Double(max(p.count, 1))
        }.min() ?? 1
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6] as [UInt64]) func parallelBoardsDrawnWellAreFine(_ seed: UInt64) async throws {
        let scene = try drill("form.lines.1", seed), page = Hand(seed: seed, wobble: 0.0035).draw(scene, page: scene.camera.frame.aspect > 1 ? 1.4142 : 1 / 1.4142)
        // On a table, at an angle, with corners found by the app.
        let shot = try #require(SamplePhoto.make(page, tilt: 22, turn: 6, seed: seed)), quad = await PageFinder.find(in: shot.photo.image) ?? shot.page, flat = try #require(await PageFlattener.flatten(shot.photo, page: quad, maxSide: 1600))
        for p in [page, flat] {
            let c = await Critic.review(p, scene: scene), h = try honesty(c, p)
            print("boards \(seed): \(c.sureness) \(c.match) honest \(h) fixes \(c.fixes.map(\.statement)) \(c.remarks)")
            #expect(c.sureness == .good && c.fixes.isEmpty, "\(seed): \(c.fixes.map(\.statement))")
            #expect(h > 0.8)
            for f in c.findings where f.kind == .convergence && f.expected < 1 { #expect(!f.statement.contains("close by"), "\(f.statement)") }
        }
    }

    /// However wrong a drawing is, a line that is called the learner's own lies on something the learner drew.
    @Test(arguments: ["form.box.2", "form.box.3", "form.lines.2", "perspective.horizon.1", "perspective.horizon.3"]) func whatWasDrawnIsNeverMadeUp(_ id: String) async throws {
        for seed in [2, 5, 9] as [UInt64] {
            let scene = try drill(id, seed)
            // Every form turned, moved and skewed in its own way.
            let bad = Hand(seed: seed, wobble: 0.004, drawsThrough: false, bend: { p, f in
                let k = Double((f ?? 0) % 3 - 1), a = 0.13 * k + 0.05
                return V2(p.x * cos(a) - p.y * sin(a) + 0.05 * k, p.x * sin(a) + p.y * cos(a) - 0.04 * k) + V2(0.12 * p.y * p.y, 0.08 * p.x * k)
            }).draw(scene), c = await Critic.review(bad, scene: scene), h = try honesty(c, bad)
            print("bad \(id) \(seed): \(c.sureness) \(c.match) honest \(h) marks \(c.findings.flatMap(\.marks).count { $0.role == .drawn }) \(c.fixes.map(\.statement)) \(c.remarks)")
            #expect(h > 0.8, "\(id) \(seed)")
        }
    }

    @Test func weakConvergenceIsMeasured() async throws {
        for seed in [3, 4, 5] as [UInt64] {
            let scene = try drill("form.box.1", seed)
            var flat = scene
            flat.camera.dollyZoom(to: scene.camera.focalLength * 3.2)
            let c = await Critic.review(Hand(seed: seed).draw(flat), scene: scene), right = Reference(scene), drawn = Reference(flat)
            for f in c.findings where f.kind == .convergence { print("conv \(seed): \(f.statement) err \(f.error) sure \(f.sureness)") }
            _ = (right, drawn)
            let worst = try #require(c.findings.filter { $0.kind == .convergence }.max { $0.error < $1.error })
            #expect(worst.error > 1 && worst.drawn < worst.expected && c.fixes.contains { $0.kind == .convergence || $0.kind == .angle }, "\(seed): \(c.fixes.map(\.statement))")
        }
    }

    @Test(arguments: [0.8, 1.22]) func aWrongWidthIsMeasured(_ k: Double) async throws {
        for id in ["form.box.1", "form.cylinder.1", "portrait.guides.1"] {
            let scene = try drill(id, 5), m = scene.camera.frame.aspect / 2
            let c = await Critic.review(Hand(bend: { p, _ in V2(m + (p.x - m) * k, p.y) }).draw(scene), scene: scene), f = try #require(c.findings.first { $0.kind == .proportion }, "\(id)")
            print("width \(id) \(k): \(f.statement) sure \(f.sureness) match \(c.match)")
            #expect(abs(f.drawn / 100 / k - 1) < 0.04 && c.fixes.contains { $0.kind == .proportion || $0.kind == .angle }, "\(id) \(k): \(f.drawn) \(c.fixes.map(\.statement))")
        }
    }

    @Test func aDrawingThatIsTooWideIsCalledThat() async throws {
        let scene = try drill("form.box.2", 4), m = scene.camera.frame.aspect / 2, c = await Critic.review(Hand(bend: { p, _ in V2(m + (p.x - m) * 1.2, p.y) }).draw(scene), scene: scene)
        print("width all: \(c.fixes.map(\.statement))")
        #expect(c.fixes.first?.part == "the whole drawing" && abs((c.fixes.first?.drawn ?? 0) - 120) < 4)
        #expect(!c.fixes.contains { $0.kind == .angle })
    }

    @Test func aPartOfTheWrongSizeOrPlaceIsMeasured() async throws {
        let scene = try drill("form.box.2", 4), r = Reference(scene), small = try #require(r.parts.min { $0.length < $1.length })
        let all = small.lines.joined(), m = all.reduce(V2.zero, +) / Double(all.count), id = small.formID
        let big = await Critic.review(Hand(bend: { p, f in f == id ? m + (p - m) * 1.2 : p }).draw(scene), scene: scene), s = try #require(big.findings.first { $0.kind == .size })
        print("size: \(s.statement); \(big.fixes.map(\.statement))")
        #expect(abs(s.drawn - 120) < 5 && big.fixes.contains { $0.kind == .size })
        let moved = await Critic.review(Hand(bend: { p, f in f == id ? p + V2(0.05, 0) : p }).draw(scene), scene: scene), q = try #require(moved.findings.first { $0.kind == .position })
        print("place: \(q.statement); \(moved.fixes.map(\.statement))")
        #expect(abs(q.drawn - 5) < 1 && moved.fixes.contains { $0.kind == .position })
    }

    @Test func aHeadThatIsTooLargeIsSeen() async throws {
        let scene = try drill("figure.gesture.1", 3), r = Reference(scene), head = try #require(r.parts.first { $0.name.contains("head") }), all = head.lines.joined(), lo = all.reduce(V2(9, 9)) { simd_min($0, $1) }, hi = all.reduce(V2(-9, -9)) { simd_max($0, $1) }
        // The head grows from the neck.
        let neck = V2((lo.x + hi.x) / 2, hi.y)
        let c = await Critic.review(Hand(drawsThrough: false, bend: { p, _ in p.y < hi.y ? neck + (p - neck) * 1.3 : p }).draw(scene, page: 1 / 1.4142), scene: scene), f = try #require(c.findings.first { $0.kind == .size && $0.part.contains("head") })
        print("head: \(f.statement) sure \(f.sureness); parts \(r.parts.map(\.name)); \(c.fixes.map(\.statement))")
        #expect(f.drawn > 115 && c.fixes.contains { $0.part.contains("head") })
    }

    @Test(arguments: [-12.0, 12]) func aLimbThatPointsElsewhereIsSeen(_ degrees: Double) async throws {
        let scene = try drill("figure.gesture.1", 3), r = Reference(scene), leg = try #require(r.parts.first { $0.name.contains("right leg") }), own = leg.lines.joined().map { $0 }, others = r.parts.filter { $0.id != leg.id }.flatMap { $0.lines.joined() }
        let top = try #require(own.min { $0.y < $1.y }), a = degrees.radians
        let c = await Critic.review(Hand(drawsThrough: false, bend: { p, _ in
            guard (own.map { simd.distance($0, p) }.min() ?? 1) < (others.map { simd.distance($0, p) }.min() ?? 1) else { return p }
            let d = p - top
            return top + V2(d.x * cos(a) - d.y * sin(a), d.x * sin(a) + d.y * cos(a))
        }).draw(scene, page: 1 / 1.4142), scene: scene), f = try #require(c.findings.first { $0.kind == .lean && $0.part == leg.name })
        print("size lean \(degrees): \(f.statement) sure \(f.sureness); \(c.fixes.map(\.statement))")
        #expect(abs(f.drawn - degrees) < 3 && c.fixes.contains { $0.part == leg.name })
    }

    @Test func theWrongDrawingIsNotJudged() async throws {
        for (a, b) in [("form.box.1", "figure.gesture.1"), ("figure.gesture.1", "form.box.2"), ("portrait.guides.1", "form.cylinder.2"), ("form.cylinder.1", "hands.block.1"), ("hands.block.1", "form.box.3")] {
            let c = await Critic.review(Hand().draw(try drill(a), tones: a.hasPrefix("form") ? [.fullValue] : []), scene: try drill(b))
            print("wrong \(a) for \(b): \(c.sureness) \(c.match)")
            #expect(c.sureness == .none && c.fixes.isEmpty && c.strength == nil && !c.remarks.isEmpty, "\(a) \(b) \(c.match)")
        }
        let empty = CGContext(data: nil, width: 800, height: 1100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        empty.setFillColor(CGColor(gray: 0.93, alpha: 1))
        empty.fill(CGRect(x: 0, y: 0, width: 800, height: 1100))
        #expect(await Critic.review(empty.makeImage()!, scene: try drill("form.box.1")).sureness == .none)
    }

    @Test func tonesAreGrouped() async throws {
        let scene = try drill("light.shadows.2", 3), good = await Critic.review(Hand().draw(scene, tones: [.fullValue]), scene: scene), lines = await Critic.review(Hand().draw(scene), scene: scene)
        for f in good.findings where f.kind == .values { print("tone good: \(f.statement) \(f.error)") }
        #expect(good.findings.contains { $0.kind == .values } && !good.fixes.contains { $0.kind == .values })
        #expect(!lines.findings.contains { $0.kind == .values } && lines.remarks.contains { $0.contains("no tone") })
        // Lit from the other side the tones lie in the wrong places.
        var other = scene
        for i in other.lights.indices { if case .lamp(var p, let r, let l) = other.lights[i].kind { p.x = -p.x; other.lights[i].kind = .lamp(position: p, radius: r, lumens: l) } }
        let bad = await Critic.review(Hand().draw(other, tones: [.fullValue]), scene: scene)
        print("tone bad: \(bad.sureness) \(bad.match) \(bad.remarks)")
        for f in bad.findings where f.kind == .values { print("tone bad: \(f.statement) \(f.error)") }
        #expect(bad.fixes.contains { $0.kind == .values })
    }
}

struct CoachTests {
    private let advice = "Measure the width with your pencil at arm's length and count how often it goes into the height. Mark both before you draw the edges."

    @Test func onlyFaithfulWordsPass() {
        func ok(_ s: String) -> Bool { Coach.isFaithful(s, to: advice) }
        #expect(ok("Hold your pencil at arm's length, measure the width, and count how often it goes into the height. Mark both before you draw the edges."))
        #expect(!ok("Measure the width 3 times with your pencil at arm's length and count how often it goes into the height. Mark both before you draw the edges."))
        #expect(!ok("Great work! Measure the width with your pencil at arm's length and count how often it goes into the height. Mark both before drawing edges."))
        #expect(!ok("Draw the box again with a softer pencil."))
        #expect(!ok("Make the box wider. Measure the width with your pencil at arm's length, count how often it goes into the height and mark the edges."))
        #expect(!Coach.isFaithful("Carry the angle to the page and turn your wrist while you hold the pencil along the edge of the subject.", to: "Hold your pencil along the edge of the subject, then carry that angle to the page without turning your wrist."))
    }

    /// Only where the model is there; its words are printed to be read.
    @Test(.enabled(if: Coach.isAvailable)) func theModelOnlyPhrases() async {
        for (s, a) in [("The box is 19% too narrow for its height.", advice), ("On the box, the edges that run away to the left close by only 3°. They should close by 10°.", "Extend both edges lightly. They must meet at the same vanishing point, so tilt the farther one more."), ("The figure's right leg is turned 12° too far anticlockwise.", "Draw the limb as one straight line first and compare its angle with an upright.")] {
            let f = Finding(kind: .proportion, part: "the box", drawn: 81, expected: 100, error: 2, sureness: 1, title: "Too narrow", statement: s, advice: a, marks: [])
            let w = await Coach.advice(for: f)
            print("tone model: \(w ?? "refused")")
            if let w { #expect(Coach.isFaithful(w, to: a)) }
        }
    }
}
