import Figure
import Geometry
@testable import Renderer
import SceneCore
import Testing
import simd

@Suite(.serialized) struct ClothSolverTests {
    private func onABox(_ seed: UInt64 = 1) throws -> Draping {
        var s = SceneSpec()
        s.forms = [FormSpec(id: 1, name: "Box", shape: .box(size: V3(0.4, 0.4, 0.4)))]
        s.forms[0].restOnGround()
        return try Draping(.cover, in: s, size: 0.9, seed: seed, threads: 48)
    }

    @Test func clothRestsOnABox() async throws {
        let d = try onABox(), r = try await ClothSolver().settle(d)
        #expect(r.depth < 0.001 && r.stretch < 0.03 && r.speed < 0.02, "\(r.depth) \(r.stretch) \(r.speed)")
        // It lies on top, hangs down at the sides, and nothing sinks into the ground.
        #expect((0.4...0.43).contains(r.points.map(\.y).max() ?? 0))
        #expect((r.points.map(\.y).min() ?? -1) > 0 && (r.points.map(\.y).min() ?? 1) < 0.1)
    }

    /// The same start settles the same way, and another seed differently.
    @Test func sameSeedSameFolds() async throws {
        let solver = try ClothSolver(), a = try await solver.settle(onABox(), longest: 2), b = try await solver.settle(onABox(), longest: 2), c = try await solver.settle(onABox(5), longest: 2)
        #expect(zip(a.points, b.points).allSatisfy { distance($0, $1) < 1e-6 })
        #expect(zip(a.points, c.points).contains { distance($0, $1) > 0.02 })
    }

    @Test func skirtStaysOutsideTheBody() async throws {
        let preset = PosePreset.bodies[0], s = preset.stance(BodyShape())
        let scene = SceneSpec.study(FigureSpec(shape: BodyShape(), pose: s.pose), pelvis: s.pelvis, yaw: 0)
        let d = try Draping(.skirt, in: scene, size: 0.5, threads: 48), r = try await ClothSolver().settle(d)
        #expect(r.depth < 0.002 && r.stretch < 0.03, "\(r.depth) \(r.stretch)")
        // The hem hangs level, half a metre below the waist, give or take the hips.
        let hem = r.points.suffix(d.columns).map(\.y), waist = r.points.prefix(d.columns).map(\.y)
        #expect((hem.max() ?? 0) - (hem.min() ?? 0) < 0.15)
        #expect((waist.min() ?? 0) - (hem.max() ?? 0) > 0.3)
    }

    @Test func stopsWhenCancelled() async throws {
        let d = try onABox(), task = Task { try await ClothSolver().settle(d) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}

/// Cutting a frame in bands is only about time: every pixel stays the same.
@MainActor struct BandTests {
    @Test(arguments: [false, true]) func bandsGiveTheSamePicture(_ software: Bool) async throws {
        let whole = try SceneRenderer(forceSoftware: software), cut = try SceneRenderer(forceSoftware: software), pass = SceneRenderer.Pass(width: 90, height: 67, samples: 2)
        try whole.update(.basicForms)
        try cut.update(.basicForms)
        for _ in 0..<2 { _ = try await whole.time(pass); _ = try await cut.time(pass, bands: 5) }
        #expect(whole.shownPixels() == cut.shownPixels() && !whole.shownPixels().isEmpty)
    }
}
