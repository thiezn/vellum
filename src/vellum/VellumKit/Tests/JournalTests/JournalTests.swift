import AVFoundation
import CoreGraphics
import Foundation
import Geometry
@testable import Journal
import SceneCore
import StageEngine
import SwiftData
import Testing
import simd

/// A drawing on a sheet of A4 with a dark area, as a learner might make it.
func sheet(aspect: Double = 1 / 2.0.squareRoot(), height: Int = 1400, seed: Double = 0) -> CGImage {
    let w = Int(Double(height) * aspect), c = CGContext(data: nil, width: w, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGSize(width: w, height: height)
    c.setFillColor(CGColor(srgbRed: 0.95, green: 0.95, blue: 0.95, alpha: 1))
    c.fill(CGRect(origin: .zero, size: s))
    c.setStrokeColor(CGColor(gray: 0.25, alpha: 1))
    c.setLineWidth(5)
    c.stroke(CGRect(x: s.width * 0.2, y: s.height * 0.2, width: s.width * (0.5 + 0.1 * seed), height: s.height * 0.3))
    c.strokeEllipse(in: CGRect(x: s.width * 0.3, y: s.height * 0.55, width: s.width * 0.4, height: s.width * 0.4))
    // One big mid tone.
    c.setFillColor(CGColor(srgbRed: 0.55, green: 0.55, blue: 0.55, alpha: 1))
    c.fill(CGRect(x: s.width * 0.25, y: s.height * 0.23, width: s.width * 0.4, height: s.height * 0.22))
    return c.makeImage()!
}

/// sRGB grey from 0 to 1 around a place, y down.
func grey(_ image: CGImage, _ at: V2) -> Double {
    let n = 12, x = at.x * Double(image.width) - Double(n / 2), y = at.y * Double(image.height) - Double(n / 2)
    var b = [UInt8](repeating: 0, count: n * n * 4)
    b.withUnsafeMutableBytes { p in
        let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image, in: CGRect(x: -x, y: -(Double(image.height) - y - Double(n)), width: Double(image.width), height: Double(image.height)))
    }
    return (0..<(n * n)).reduce(0.0) { $0 + Double(b[$1 * 4 + 1]) } / Double(n * n) / 255
}

struct PageTests {
    @Test func fourPointsFixAPlane() throws {
        let a = Quad(V2(0.1, 0.2), V2(0.9, 0.1), V2(0.8, 0.95), V2(0.2, 0.8)), b = Quad(V2(3, 1), V2(8, 2), V2(7, 9), V2(2, 7))
        let h = try #require(Homography(from: a, to: b))
        for i in 0..<4 { #expect(simd.distance(h(a[i]), b[i]) < 1e-9) }
        let p = V2(0.4, 0.5)
        #expect(simd.distance(h.inverse(h(p)), p) < 1e-9)
        #expect(Quad.sorted([b[2], b[0], b[3], b[1]]) == b)
        #expect(!Quad(b[0], b[2], b[1], b[3]).isConvex)
    }

    /// The true proportions of the sheet come back from the converging picture.
    @Test(arguments: [(24.0, 8.0), (35, -20), (12, 3), (0.5, 0), (40, 30)]) func proportionsSurviveTheCamera(_ view: (tilt: Double, turn: Double)) throws {
        let s = try #require(SamplePhoto.make(sheet(height: 300), tilt: view.tilt, turn: view.turn))
        #expect(abs(PageFlattener.aspect(of: s.page, in: s.photo) - 1 / 2.0.squareRoot()) < 0.012)
    }

    @Test(arguments: [(24.0, 8.0, UInt64(1)), (32, -14, 2), (10, 2, 3), (28, 20, 4)]) func theSheetIsFound(_ v: (tilt: Double, turn: Double, seed: UInt64)) async throws {
        let s = try #require(SamplePhoto.make(sheet(), tilt: v.tilt, turn: v.turn, seed: v.seed)), found = try #require(await PageFinder.find(in: s.photo.image))
        for i in 0..<4 { #expect(simd.distance(found[i], s.page[i]) < 0.0025, "corner \(i): \(found[i]) for \(s.page[i])") }
    }

    /// After flattening, paper is even and white and the mid tone has kept its place between paper and black.
    @Test(arguments: [UInt64(1), 2, 5]) func lightIsEvenedOutAndTonesStay(_ seed: UInt64) async throws {
        let flatSheet = sheet(), s = try #require(SamplePhoto.make(flatSheet, seed: seed)), flat = try #require(await PageFlattener.flatten(s.photo, page: s.page))
        #expect(abs(Double(flat.width) / Double(flat.height) - 1 / 2.0.squareRoot()) < 0.01)
        let paper = [V2(0.06, 0.05), V2(0.94, 0.05), V2(0.06, 0.95), V2(0.94, 0.95), V2(0.1, 0.5), V2(0.92, 0.5)].map { grey(flat, $0) }, lowest = try #require(paper.min()), highest = try #require(paper.max())
        #expect(highest - lowest < 0.05 && lowest > 0.86, "\(paper)")
        // The sheet has the grey at 0.55 of 0.95.
        let tone = [V2(0.3, 0.6), V2(0.6, 0.6), V2(0.45, 0.72)].map { grey(flat, $0) }
        for t in tone { #expect(abs(t - 0.55) < 0.06, "\(tone)") }
        // Without evening, the light still falls off.
        let raw = try #require(await PageFlattener.flatten(s.photo, page: s.page, evensLight: false)), edges = [V2(0.06, 0.05), V2(0.94, 0.05), V2(0.06, 0.95), V2(0.94, 0.95)].map { grey(raw, $0) }
        #expect((edges.max() ?? 0) - (edges.min() ?? 0) > 0.08)
    }

    /// The own method, which also works where the system's detectors do not.
    @Test(arguments: [(24.0, 8.0, UInt64(1)), (32, -14, 2), (10, 2, 3)]) func lightAloneFindsTheSheet(_ v: (tilt: Double, turn: Double, seed: UInt64)) throws {
        let s = try #require(SamplePhoto.make(sheet(), tilt: v.tilt, turn: v.turn, seed: v.seed)), map = try #require(LightMap(s.photo.image)), q = try #require(map.brightSheet())
        for i in 0..<4 { #expect(simd.distance(q[i], s.page[i]) < 0.03, "corner \(i): \(q[i]) for \(s.page[i])") }
        #expect(map.edgeContrast(s.page) > 0.1)
        let below = Quad(V2(0.1, 0.6), V2(0.9, 0.6), V2(0.9, 0.98), V2(0.1, 0.98))
        #expect(map.edgeContrast(below) < map.edgeContrast(s.page) / 3)
    }

    @Test func aTableWithoutPaperHasNoPage() async {
        let c = CGContext(data: nil, width: 600, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.4, green: 0.3, blue: 0.2, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        #expect(await PageFinder.find(in: c.makeImage()!) == nil)
    }

    @Test func picturesAreStoredAndRead() throws {
        let data = try #require(PagePhoto.encode(sheet(height: 900))), photo = try #require(PagePhoto(data: data))
        #expect(photo.image.height == 900 && photo.taken == nil && photo.latitude == nil)
        #expect(PagePhoto.decode(data, maxSide: 200)?.height == 200)
        #expect(PagePhoto(data: Data([1, 2, 3])) == nil)
    }
}

struct PlaceTests {
    @Test func placesJoinWhatIsNear() {
        var rng = SeededRandom(seed: 3)
        let homes = [V2(52.09, 5.12), V2(52.12, 5.12), V2(-33.86, 151.2)], counts = [12, 5, 3]
        var points: [V2] = [], owner: [Int] = []
        for k in 0..<12 { for (h, n) in zip(homes.indices, counts) where k < n { points.append(homes[h] + V2(rng.value(-0.0005...0.0005), rng.value(-0.0005...0.0005))); owner.append(h) } }
        let c = Place.clusters(points)
        #expect(c.map(\.members.count) == counts)
        for (h, p) in c.enumerated() { #expect(p.members.allSatisfy { owner[$0] == h } && Place.distance(p.centre, homes[h]) < 60) }
        #expect(Place.clusters([]).isEmpty)
    }

    @Test func distancesAreThoseOfTheEarth() {
        // Amsterdam to Paris is 430 km.
        #expect(abs(Place.distance(V2(52.3702, 4.8952), V2(48.8566, 2.3522)) - 430_000) < 2_000)
        #expect(Place.clusters([V2(0, 179.9999), V2(0, -179.9999)]).count == 1)
    }
}

struct TimeLapseTests {
    @Test func aFilmHasEveryDrawing() async throws {
        let start = Date(timeIntervalSince1970: 1_780_000_000), pages = try (0..<4).map { try #require(PagePhoto.encode(sheet(height: 700, seed: Double($0)))) }
        let film = TimeLapse(title: "Boxes", shots: pages.enumerated().map { .init(date: start.addingTimeInterval(Double(3 - $0) * 2_600_000), page: $1) }, hold: 0.6)
        #expect(film.shots.map(\.date) == film.shots.map(\.date).sorted())
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await film.write(to: url, height: 720)
        let asset = AVURLAsset(url: url), length = try await asset.load(.duration).seconds, track = try #require(try await asset.loadTracks(withMediaType: .video).first), size = try await track.load(.naturalSize)
        #expect(abs(length - film.seconds) < 0.05)
        #expect(size == CGSize(width: 540, height: 720))
        // Two moments show two drawings.
        let g = AVAssetImageGenerator(asset: asset)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        let a = try await g.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image, b = try await g.image(at: CMTime(seconds: 3, preferredTimescale: 600)).image
        let differs = stride(from: 0.1, to: 0.95, by: 0.01).contains { abs(grey(a, V2($0, 0.62)) - grey(b, V2($0, 0.62))) > 0.15 }
        #expect(differs)
        await #expect(throws: TimeLapse.Failure.self) { try await TimeLapse(title: "", shots: [film.shots[0]]).write(to: url) }
    }
}

@MainActor struct EntryTests {
    @Test func entriesComeBackFromTheStore() throws {
        let container = try ModelContainer(for: Schema(JournalSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)), context = container.mainContext
        let q = Quad(V2(0.1, 0.1), V2(0.9, 0.12), V2(0.88, 0.9), V2(0.12, 0.88)), e = JournalEntry(title: "Box", created: .now, drillID: "form.box.2", seed: .max, scene: .basicForms, page: Data([1]), photo: nil, thumbnail: nil, corners: q, evensLight: true)
        context.insert(e)
        try context.save()
        let back = try #require(try context.fetch(FetchDescriptor<JournalEntry>()).first)
        #expect(back.quad == q && back.conceptID == "form.box" && back.topicID == "form" && back.scene == .basicForms && UInt64(bitPattern: back.seed) == .max && back.place == nil)
    }
}
