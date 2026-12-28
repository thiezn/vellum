#if DEBUG
import Analysis
import CoreGraphics
import Exercises
import Foundation
import Geometry
import Journal
import SceneCore
import StageEngine
import SwiftData

/// A journal in memory for screenshots, made with `-sampleJournal YES`. It never touches the learner's own store.
enum SampleJournal {
    static var isAsked: Bool { UserDefaults.standard.bool(forKey: "sampleJournal") }

    /// One drawn sheet on a table, as a photograph.
    static var photo: PagePhoto? { sheet("form.box.2", 4, 3).flatMap { SamplePhoto.make($0, tilt: 27, turn: 9, seed: 2)?.photo } }

    /// An empty sheet on a table, with or without corner marks.
    static func blank(marks: Bool) -> PagePhoto? {
        guard let c = CGContext(data: nil, width: 1000, height: 1414, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(srgbRed: 0.96, green: 0.955, blue: 0.94, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 1000, height: 1414))
        if marks, let d = Marks.pdf(.a4), let p = CGDataProvider(data: d as CFData).flatMap({ CGPDFDocument($0) })?.page(at: 1) {
            c.scaleBy(x: 1000 / p.getBoxRect(.mediaBox).width, y: 1414 / p.getBoxRect(.mediaBox).height)
            c.drawPDFPage(p)
        }
        return c.makeImage().flatMap { SamplePhoto.make($0, tilt: 34, turn: 14, seed: 3)?.photo }
    }

    nonisolated private static func sheet(_ id: String, _ seed: UInt64, _ wobble: Double) -> CGImage? {
        guard let d = Course.drill(id) else { return nil }
        if let p = d.page { return filled(p, seed) }
        let scene = Generator.scene(d, seed: seed), aspect = scene.camera.frame.aspect, page = aspect > 1 ? 2.squareRoot() : 1 / 2.squareRoot()
        // `-flaw 1.2` draws everything too wide, to see the feedback on it.
        let asked = UserDefaults.standard.double(forKey: "flaw"), flaw = asked > 0 ? asked : 1
        // Loose lines at first, steadier with practice.
        var rng = SeededRandom(seed: seed + 9)
        let strokes = DrillPreview.finished(d, scene).map { s in
            var t = s
            let a = rng.value(-1...1) * wobble * 0.004, b = V2(rng.value(-1...1), rng.value(-1...1)) * wobble * 0.004
            t.points = s.points.map { p in var q = p; let p = StrokePoint(V2(aspect / 2 + (p.position.x - aspect / 2) * flaw, p.position.y)); q.position = V2(p.position.x * cos(a) - p.position.y * sin(a), p.position.x * sin(a) + p.position.y * cos(a)) + b; return q }
            return t
        }
        let h = page > 1 ? 1000.0 : 1400, w = h * page
        guard let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(srgbRed: 0.96, green: 0.955, blue: 0.94, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.translateBy(x: 0, y: h)
        c.scaleBy(x: 1, y: -1)
        let k = min(w * 0.92 / aspect, h * 0.92)
        PlateRenderer.draw(strokes, in: c, rect: CGRect(x: (w - k * aspect) / 2, y: (h - k) / 2, width: k * aspect, height: k))
        return c.makeImage()
    }

    /// A page of practice by a hand that is steady here and careless there.
    nonisolated private static func filled(_ task: PageTask, _ seed: UInt64) -> CGImage? {
        var rng = SeededRandom(seed: seed + 5)
        let h = 1200.0, w = (h * PageTask.aspect).rounded()
        guard let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(srgbRed: 0.96, green: 0.955, blue: 0.94, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.translateBy(x: 0, y: h)
        c.scaleBy(x: 1, y: -1)
        PlateRenderer.draw(task.example(seed: seed).map { s in
            var t = s
            let loose = rng.chance(0.12) ? 0.008 : 0.0015, a = V2(rng.value(-1...1), rng.value(-1...1)) * loose, b = V2(rng.value(-1...1), rng.value(-1...1)) * loose
            t.points = s.points.enumerated().map { i, p in var q = p; let u = Double(i) / Double(max(s.points.count - 1, 1)); q.position += a * (1 - u) + b * u; return q }
            return t
        }, in: c, rect: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }

    static func fill(_ container: ModelContainer) async {
        let context = container.mainContext
        let day = 86_400.0, plan: [(String, UInt64, Double, V2?)] = [
            ("form.box.1", 3, 150, V2(52.0907, 5.1214)), ("form.box.2", 4, 128, V2(52.0908, 5.1216)), ("form.box.2", 7, 101, V2(52.0906, 5.1213)), ("form.box.3", 5, 62, V2(52.0907, 5.1215)), ("form.box.3", 9, 20, V2(52.0909, 5.1214)),
            ("figure.gesture.1", 3, 75, V2(52.0850, 5.1500)), ("figure.gesture.2", 5, 40, V2(52.0851, 5.1501)), ("figure.gesture.3", 8, 6, V2(52.0907, 5.1214)),
            ("portrait.guides.2", 4, 12, nil), ("hands.block.1", 6, 9, V2(52.1100, 5.0900)), ("light.shadows.2", 3, 33, V2(52.0851, 5.1499)),
        ]
        // `-samplePage perspective.boxes.1` puts a page of practice in place of the drawing that has a note.
        let asked = UserDefaults.standard.string(forKey: "samplePage").flatMap(Course.drill)
        for (i, planned) in plan.enumerated() {
            var p = planned
            if i == 4, let asked { p.0 = asked.id }
            guard let made = await make(p.0, p.1, max(0, 5 - Double(i % 5)), UInt64(i)), let d = Course.drill(p.0) else { continue }
            let e = JournalEntry(title: d.title, created: .now.addingTimeInterval(-p.2 * day), drillID: p.0, seed: p.1, scene: d.page == nil ? Generator.scene(d, seed: p.1) : nil, page: made.page, photo: made.photo, thumbnail: made.small, corners: made.quad, evensLight: true)
            (e.latitude, e.longitude) = (p.3?.x, p.3?.y)
            if i == 4 { e.note = "Edges converge better now. Next: draw the hidden corner first." }
            context.insert(e)
        }
    }

    /// Through the same steps as a real photograph.
    @concurrent private static func make(_ id: String, _ seed: UInt64, _ wobble: Double, _ n: UInt64) async -> (page: Data, photo: Data?, small: Data?, quad: Quad)? {
        let isPage = Course.drill(id)?.page != nil
        guard let s = sheet(id, seed, wobble), let shot = SamplePhoto.make(s, tilt: 14 + Double(n % 4) * 5, turn: Double(n % 5) * 5 - 10, seed: n + 1, width: isPage ? 2400 : 1200) else { return nil }
        let quad = await PageFinder.find(in: shot.photo.image) ?? shot.page
        guard let flat = await PageFlattener.flatten(shot.photo, page: quad, maxSide: isPage ? 2000 : 1200), let e = await CaptureModel.encode(flat, shot.photo.image) else { return nil }
        return (e.page, e.photo, e.small, quad)
    }
}
#endif
