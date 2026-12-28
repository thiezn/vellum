@testable import Analysis
import CoreGraphics
import Foundation
import Geometry
import Testing
import simd

/// A page in front of a phone camera, in the camera's own space.
private func view(tilt: Double, turn: Double, away: Double, size: V2, shift: V2 = .zero) -> PagePose {
    // The page faces the camera, then leans back.
    let facing = simd_quatd(angle: .pi / 2, axis: .xAxis), r = simd_quatd(angle: -tilt.radians, axis: .xAxis) * simd_quatd(angle: turn.radians, axis: .zAxis) * facing
    return PagePose(centre: V3(shift.x, shift.y, -away), rotation: r, size: size)
}
private let phone = Lens(focal: V2(1450, 1450), centre: V2(960, 720))

struct PoseTests {
    @Test(arguments: [(0.0, 0.0), (25, 10), (50, -35), (62, 80), (8, 170)]) func thePageIsFoundWhereItLies(_ v: (tilt: Double, turn: Double)) throws {
        for (sheet, away) in [(Sheet.a4, 0.42), (.a3, 0.6), (.a5, 0.3)] {
            let true_ = view(tilt: v.tilt, turn: v.turn, away: away, size: sheet.size, shift: V2(0.03, -0.02))
            #expect(true_.normal.z > 0)
            let q = try #require(Quad(true_.corners.compactMap(phone.pixel))), p = try #require(PagePose.solve(corners: q, size: sheet.size, lens: phone))
            for (a, b) in zip(p.corners, true_.corners) { #expect(simd.distance(a, b) < 1e-5) }
        }
    }

    /// Corners are off by a pixel or two in practice. A drawing on the page must stay within a pencil line or so.
    @Test func smallErrorsStaySmall() throws {
        var rng = SeededRandom(seed: 5), tracker = PageTracker(), worst = 0.0
        let real = view(tilt: 38, turn: 12, away: 0.45, size: Sheet.a4.size), up = real.normal
        for _ in 0..<30 {
            let q = try #require(Quad(real.corners.compactMap(phone.pixel).map { $0 + V2(rng.value(-1.5...1.5), rng.value(-1.5...1.5)) })), p = try #require(PagePose.solve(corners: q, size: real.size, lens: phone, up: up))
            worst = max(worst, zip(p.corners, real.corners).map { simd.distance($0, $1) }.max() ?? 0)
            tracker.add(p, viewerUp: -real.down)
        }
        let mean = try #require(tracker.pose), off = zip(mean.corners, real.corners).map { simd.distance($0, $1) }.max() ?? 1
        #expect(worst < 0.006 && off < 0.001, "single \(worst * 1000) mm, joined \(off * 1000) mm")
        // In the picture, where it counts, the joined page lies within a pixel.
        for (a, b) in zip(mean.corners, real.corners) { #expect(simd.distance(phone.pixel(a) ?? .zero, phone.pixel(b) ?? .zero) < 1.2) }
    }

    @Test func turnsKeepTheSheet() {
        let p = view(tilt: 20, turn: 5, away: 0.5, size: Sheet.a4.size)
        for n in 0..<4 {
            let t = p.turned(n)
            #expect(t.corners.allSatisfy { c in p.corners.contains { simd.distance($0, c) < 1e-9 } } && simd.distance(t.normal, p.normal) < 1e-9)
            #expect(t.turnsToFace(-t.down) == 0)
            #expect(simd.distance(t.turned(-n).down, p.down) < 1e-9)
        }
    }

    @Test func aMovedPageIsFollowedAndAGlitchIsNot() {
        let a = view(tilt: 20, turn: 5, away: 0.5, size: Sheet.a4.size), up = -a.down
        var b = a, t = PageTracker()
        b.centre.x += 0.08
        t.add(a, viewerUp: up)
        #expect(!t.isSure)
        for _ in 0..<5 { t.add(a, viewerUp: up) }
        #expect(t.isSure)
        t.add(b, viewerUp: up)
        #expect(simd.distance(t.pose!.centre, a.centre) < 1e-9)
        for _ in 0..<4 { t.add(b, viewerUp: up) }
        #expect(simd.distance(t.pose!.centre, b.centre) < 1e-9)
        // Sightings may start at any corner.
        for n in 0..<4 { t.add(b.turned(n), viewerUp: up) }
        #expect(simd.distance(t.pose!.down, b.down) < 1e-6)
    }

    @Test(arguments: [Sheet.a4, .a3, .a5, .letter]) func theTableTellsWhichPaperItIs(_ s: Sheet) throws {
        for (wide, marks) in [(false, false), (true, false), (false, true)] {
            let full = marks ? Marks.area(on: s) : s.size, size = wide ? V2(full.y, full.x) : full, real = view(tilt: 35, turn: 15, away: 0.55, size: size)
            let q = try #require(Quad(real.corners.compactMap(phone.pixel)))
            // The table is known to about 3%.
            let p = try #require(PagePose.locate(q, lens: phone, isMarks: marks, up: real.normal) { d in dot(real.centre, real.normal) / dot(d, real.normal) * 1.03 })
            #expect(simd.distance(p.size, size) < 1e-6 && simd.distance(p.centre, real.centre) < 0.0005, "\(s) \(wide) \(marks): \(p.size)")
        }
        // An odd size is taken as measured, and without a table the choice of the learner counts.
        let odd = view(tilt: 30, turn: 0, away: 0.5, size: V2(0.24, 0.24)), q = try #require(Quad(odd.corners.compactMap(phone.pixel)))
        #expect(simd.distance(try #require(PagePose.locate(q, lens: phone, up: odd.normal) { d in dot(odd.centre, odd.normal) / dot(d, odd.normal) }).size, odd.size) < 0.001)
        let own = view(tilt: 30, turn: 0, away: 0.5, size: s.size), r = try #require(Quad(own.corners.compactMap(phone.pixel)))
        #expect(simd.distance(try #require(PagePose.locate(r, lens: phone, paper: s, up: .yAxis) { _ in nil }).centre, own.centre) < 1e-5)
    }

    @Test func raysFindPlacesOnThePage() throws {
        let p = view(tilt: 40, turn: -20, away: 0.5, size: Sheet.letter.size)
        for at in [V2(0, 0), V2(0.3, 0.8), V2(1, 0.5)] { #expect(simd.distance(try #require(p.hit(origin: .zero, direction: p.point(at))), at) < 1e-9) }
        #expect(Sheet.nearest(to: V2(0.3, 0.212)) == .a4 && Sheet.nearest(to: V2(0.25, 0.25)) == nil && Sheet.nearest(to: V2(0.217, 0.28)) == .letter)
    }
}

struct MarkTests {
    private func marked(_ aspect: Double = 1 / 2.0.squareRoot(), hand: Double = 0, drawing: Bool = true) -> CGImage {
        let h = 1600.0, w = h * aspect, c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if drawing { c.draw(sheet(aspect: aspect), in: CGRect(x: 0, y: 0, width: w, height: h)) } else { c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        let a = Marks.inset / 0.297 * h, d = Marks.diameter / 0.297 * h
        var rng = SeededRandom(seed: 2)
        for (i, p) in [CGPoint(x: a, y: h - a), CGPoint(x: w - a, y: h - a), CGPoint(x: w - a, y: a), CGPoint(x: a, y: a)].enumerated() { Marks.draw(c, at: p, diameter: d * (1 + hand * rng.value(-1...1)), isRing: i == 0) }
        return c.makeImage()!
    }

    @Test(arguments: [(18.0, 6.0, UInt64(1)), (35, -25, 2), (28, 140, 3), (8, 90, 4)]) func marksAreFoundFromAnySide(_ v: (tilt: Double, turn: Double, seed: UInt64)) async throws {
        let s = try #require(SamplePhoto.make(marked(hand: 0.25), tilt: v.tilt, turn: v.turn, seed: v.seed)), found = try #require(await Marks.find(in: s.photo.image))
        let size = V2(Double(s.photo.image.width), Double(s.photo.image.height)), h = try #require(Homography(from: .unit, to: s.page.scaled(by: size))), a = V2(Marks.inset / 0.21, Marks.inset / 0.297)
        for (i, p) in [a, V2(1 - a.x, a.y), 1 - a, V2(a.x, 1 - a.y)].enumerated() { #expect(simd.distance(found[i] * size, h(p)) < 4, "mark \(i)") }
    }

    @Test func aDrawingWithoutMarksHasNone() async throws {
        let s = try #require(SamplePhoto.make(sheet()))
        #expect(await Marks.find(in: s.photo.image) == nil)
    }

    @Test func thePrintedPageHasItsMarks() async throws {
        let data = try #require(Marks.pdf(.a4)), doc = try #require(CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }), page = try #require(doc.page(at: 1)), box = page.getBoxRect(.mediaBox)
        #expect(abs(box.width - 595.3) < 0.2 && abs(box.height - 841.9) < 0.2)
        let c = CGContext(data: nil, width: 1190, height: 1684, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 1190, height: 1684))
        c.scaleBy(x: 2, y: 2)
        c.drawPDFPage(page)
        let q = try #require(await Marks.find(in: c.makeImage()!)), a = Marks.area(on: .a4)
        #expect(abs((q[1].x - q[0].x) * 0.21 - a.x) < 0.0006 && abs((q[3].y - q[0].y) * 0.297 - a.y) < 0.0006)
    }
}
