import CoreGraphics
@testable import Export
import Exercises
import Foundation
import Geometry
import RealityKit
import SceneCore
import StageEngine
import Testing
import simd

struct ExportTests {
    private func write(_ d: Data, _ name: String) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)")
        try d.write(to: u)
        return u
    }

    /// RealityKit turns the box of a form with it, and puts a new box around that.
    private func boxOfCorners(_ f: FormSpec) -> (min: F3, max: F3) {
        let b = f.localMesh(detail: 96).bounds, corners = (0..<8).map { i in f.transform.point(V3(Double(i & 1 == 0 ? b.min.x : b.max.x), Double(i & 2 == 0 ? b.min.y : b.max.y), Double(i & 4 == 0 ? b.min.z : b.max.z))).float }
        return (corners.reduce(corners[0]) { simd_min($0, $1) }, corners.reduce(corners[0]) { simd_max($0, $1) })
    }

    /// What RealityKit reads back stands where the scene has it.
    @Test(arguments: ["form.objects.1", "drapery.worn.1", "light.shadows.2"]) @MainActor func realityKitOpensTheScene(_ id: String) async throws {
        let drill = try #require(Course.drill(id)), spec = Generator.scene(drill, seed: 3), url = try write(SceneFile.usdz(spec, title: "A \"quoted\" title"), "scene.usdz")
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try await Entity(contentsOf: url)
        func find(_ e: Entity, _ name: String) -> Entity? { e.name == name ? e : e.children.lazy.compactMap { find($0, name) }.first }
        var names: [String: Int] = [:]
        for f in spec.forms {
            let plain = String(f.name.map { $0.isLetter || $0.isNumber ? $0 : "_" })
            names[plain, default: 0] += 1
            let name = names[plain] == 1 ? plain : "\(plain)_\(names[plain] ?? 0)"
            let e = try #require(find(root, name), "\(name) is missing"), box = e.visualBounds(relativeTo: nil), b = boxOfCorners(f)
            #expect(simd.distance(box.min, b.min) < 0.002 && simd.distance(box.max, b.max) < 0.002, "\(name): \(box.min) \(b.min)")
        }
        #expect(find(root, "Viewpoint") != nil)
    }

    /// The camera in the file sees what the drawing shows.
    @Test func cameraKeepsTheView() throws {
        for (projection, plane) in [(CameraSpec.Projection.perspective, CameraSpec.PicturePlane.vertical), (.perspective, .free), (.orthographic, .free)] {
            var spec = SceneSpec.basicForms
            spec.camera.projection = projection
            spec.camera.picturePlane = plane
            spec.camera.distortion = 0
            spec.camera.frame.offset = V2(0.07, -0.04)
            spec.camera.frame.scale = 1.3
            let text = SceneFile.usda(spec, title: "")
            func value(_ key: String) throws -> Double {
                let found = try #require(text.firstRange(of: key + " = "))
                return try #require(Double(text[found.upperBound...].prefix { $0 != "\n" }))
            }
            let f = try value("focalLength"), w = try value("horizontalAperture"), h = try value("verticalAperture"), ox = try value("horizontalApertureOffset"), oy = try value("verticalApertureOffset"), p = Projector(spec.camera)
            for point in [V3(0, 0, 0), V3(0.4, 0.3, -0.2), V3(-0.5, 0.8, 0.3)] {
                let d = point - p.origin, k = p.isOrthographic ? 10 : f / dot(d, p.forward)
                let x = (dot(d, p.right) * k - ox) / w + 0.5, y = 0.5 - (dot(d, p.up) * k - oy) / h, there = try #require(p.project(point))
                #expect(abs(x * p.aspect - there.x) < 1e-3 && abs(y - there.y) < 1e-3, "\(projection) \(plane)")
            }
        }
    }

    @Test func archiveFollowsTheRules() {
        #expect(Archive.crc(Data("123456789".utf8)) == 0xCBF43926)
        let d = Archive.stored([("scene.usda", Data(repeating: 65, count: 100)), ("b.txt", Data(repeating: 66, count: 9))])
        #expect(d.firstIndex(of: 65).map { $0 % 64 } == 0)
        #expect(d.lastIndex(of: 66).map { ($0 - 8) % 64 } == 0)
    }

    /// The cover, every step and the comparison, on the paper that was asked for.
    @Test(arguments: ["perspective.places.2", "drapery.worn.1", "composition.thumbnails.1"]) func guideHasAPageForEveryStep(_ id: String) throws {
        let drill = try #require(Course.drill(id)), spec = Generator.scene(drill, seed: 2), stages = StageBuilder(spec, quality: .quick).stages(drill.stages)
        let data = try #require(Guide(title: drill.title, goal: drill.goal, task: drill.task, scene: spec, stages: stages, kinds: drill.stages).pdf(paper: .a4))
        let doc = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        #expect(doc.numberOfPages == stages.count + 2)
        let box = try #require(doc.page(at: 1)).getBoxRect(.mediaBox)
        #expect(Set([Int(box.width), Int(box.height)]) == [595, 842])
    }
}
