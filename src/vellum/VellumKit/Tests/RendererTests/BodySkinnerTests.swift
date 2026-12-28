import Figure
import Geometry
import Metal
@testable import Renderer
import Testing
import simd

/// The GPU's body against the CPU's, which `FigureTests` compares with Anny to a millimetre.
struct BodySkinnerTests {
    @Test func metalMatchesSwift() throws {
        let skinner = try BodySkinner(), model = BodyModel.shared
        var worst: Float = 0
        for (b, p) in zip(BodyPreset.all, PosePreset.bodies) {
            let shape = b.shape, rest = model.rest(shape), gpu = try skinner.rest(shape)
            for (x, y) in zip(rest.vertices, gpu.vertices) { worst = max(worst, distance(x, y)) }
            for (x, y) in zip(rest.joints, gpu.joints) { worst = max(worst, distance(x, y)) }
            let moves = ResolvedFigure(FigureSpec(shape: shape, pose: p.pose)).posed.moves
            for (x, y) in zip(model.skin(rest.vertices, moves), try skinner.skin(rest.vertices, moves)) { worst = max(worst, distance(x, y)) }
        }
        #expect(worst < 1e-4, "\(worst * 1000) mm")
    }
}
