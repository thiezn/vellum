import Figure
import Geometry
import SceneCore
import StageEngine
import Testing
import simd

struct FigureStageTests {
    private func scene(_ pose: String, _ body: Int = 0, yaw: Double = 25) -> SceneSpec {
        let shape = BodyPreset.all[body].shape, p = PosePreset.bodies.first { $0.id == pose }!, s = p.stance(shape)
        return .study(FigureSpec(shape: shape, pose: s.pose), pelvis: s.pelvis, yaw: yaw, seat: p.seat)
    }

    /// Every step gives clean strokes on the sheet, for whole bodies, hands and heads.
    @Test(arguments: ["standing", "contrapposto", "seated", "floor", "crouch", "twist", "lunge", "reaching", "lying", "pointing", "walking"]) func everyStepDraws(_ pose: String) {
        check(StageBuilder(scene(pose), quality: .quick))
    }
    @Test(arguments: PosePreset.hands.map(\.id)) func hands(_ id: String) {
        check(StageBuilder(.study(FigureSpec(pose: PosePreset.hands.first { $0.id == id }!.pose, part: .hand(.right)), yaw: 100), quality: .quick))
    }
    @Test(arguments: PosePreset.heads.map(\.id)) func heads(_ id: String) {
        check(StageBuilder(.study(FigureSpec(pose: PosePreset.heads.first { $0.id == id }!.pose, part: .bust), yaw: 35), quality: .quick))
    }

    private func check(_ b: StageBuilder) {
        for k in StageKind.figure {
            let s = b.stage(k)
            #expect(s.strokes.count >= 2, "\(k): \(s.strokes.count) strokes")
            #expect(!s.title.isEmpty && !s.note.isEmpty)
            #expect(s.strokes.allSatisfy { $0.points.count > 1 && $0.points.allSatisfy { $0.position.x.isFinite && abs($0.position.x) < 3 && abs($0.position.y) < 3 } }, "\(k)")
            #expect(Set(s.callouts.map(\.text)).count == s.callouts.count || k != .anatomy)
            if k == .anatomy { #expect(s.callouts.count <= 12) }
        }
    }

    /// Head units measured on the ladder agree with the body itself.
    @Test func theLadderCountsHeads() throws {
        let s = scene("standing", yaw: 0), stage = StageBuilder(s, quality: .quick).stage(.proportions)
        guard case .figure(let f) = s.forms[0].shape else { return }
        let m = BodyMeasures.of(f.shape), rungs = stage.strokes.filter { $0.role == .envelope }
        // One rung per head and one for the crown; the soles add one unless they fall on a whole head.
        #expect([Int(m.heads) + 1, Int(m.heads) + 2].contains(rungs.count), "\(rungs.count) rungs for \(m.heads) heads")
    }

    @Test func childrenHaveTheirOwnProportions() {
        for (a, b) in zip(Mannequin.all, Mannequin.all.dropFirst()) {
            #expect(a.heads < b.heads && a.height < b.height && a.legs < b.legs && a.head < b.head)
            // The head grows least.
            #expect(b.head / a.head < b.height / a.height)
        }
        for m in Mannequin.all {
            let b = FormShape.mannequin(m).mesh(detail: 32).bounds
            #expect(abs(Double(b.min.y)) < 0.01 && abs(Double(b.max.y) - m.height) < 0.01)
        }
    }

    /// The same pose from the same camera gives the same drawing.
    @Test func stagesAreReproducible() {
        let a = StageBuilder(scene("twist"), quality: .quick).stage(.contour), b = StageBuilder(scene("twist"), quality: .quick).stage(.contour)
        #expect(a.strokes.map(\.points.count) == b.strokes.map(\.points.count))
    }
}
