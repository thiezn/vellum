@testable import Figure
import Foundation
import Geometry
import Testing
import simd

struct BodyModelTests {
    private struct Cases: Decodable {
        struct Case: Decodable { var values: [String: Double], controls: [String: Double] }
        var cases: [Case]
    }

    /// Our body against meshes made by Anny itself, over 14 combinations of shape and pose. The limit is 1 mm.
    @Test func matchesAnny() throws {
        let model = BodyModel.shared, url = try #require(Bundle.module.url(forResource: "anny-reference", withExtension: "vbody"))
        let file = try BodyFile(url), cases = try JSONDecoder().decode(Cases.self, from: file.headerData).cases
        let meshes = try file.array("meshes", as: Float.self), rotations = try file.array("rotations", as: Float.self)
        #expect(cases.count >= 10)
        for (i, c) in cases.enumerated() {
            func v(_ k: String) -> Double { c.values[k] ?? 0.5 }
            var shape = BodyShape(sex: v("gender"), age: v("age"), height: v("height"), build: v("weight"), muscle: v("muscle"), proportions: v("proportions"))
            for (k, x) in c.controls { shape.controls[try #require(BodyControl(rawValue: k))] = x }
            let rest = model.rest(shape)
            var turns: [simd_quatd] = []
            for b in model.parents.indices {
                let at = (i * model.parents.count + b) * 9
                func row(_ r: Int) -> V3 { V3(Double(rotations[at + 3 * r]), Double(rotations[at + 3 * r + 1]), Double(rotations[at + 3 * r + 2])) }
                let own = simd_quatd(simd_double3x3(rows: [row(0), row(1), row(2)])).normalized
                turns.append(model.parents[b] < 0 ? own : turns[model.parents[b]] * own)
            }
            let ours = model.skin(rest.vertices, model.boneMoves(joints: rest.joints, turns: turns, origin: rest.joints[0].double))
            var worst: Float = 0
            for (k, p) in ours.enumerated() {
                let at = (i * model.vertexCount + k) * 3
                worst = max(worst, distance(p, F3(meshes[at], meshes[at + 1], meshes[at + 2])))
            }
            #expect(worst < 0.001, "case \(i): \(worst * 1000) mm")
            print("case \(i): largest error \(worst * 1000) mm")
        }
    }

    /// The new controls change what they are named after and nothing else.
    @Test func breastsHipsAndToneDoWhatTheySay() {
        let model = BodyModel.shared
        func reach(_ s: BodyShape, _ part: (F3) -> Bool = { _ in true }) -> Float {
            var plain = s
            plain.controls = [:]
            return zip(model.rest(s).vertices, model.rest(plain).vertices).filter { part($0.1) }.map { distance($0.0, $0.1) }.max() ?? 0
        }
        #expect(reach(BodyShape(sex: 1, controls: [.breasts: 1])) > 0.03 && reach(BodyShape(sex: 0, controls: [.breasts: 1])) < 1e-6)
        let ys = model.rest(BodyShape(sex: 1)).vertices.map(\.y), low = ys.min() ?? 0, tall = (ys.max() ?? 0) - low
        #expect(reach(BodyShape(sex: 1, controls: [.breasts: 1])) { $0.y < low + tall * 0.55 || $0.y > low + tall * 0.85 } < 0.002)
        let average = BodyMeasures.of(BodyShape(sex: 1)), wide = BodyMeasures.of(BodyShape(sex: 1, controls: [.hips: 1])), narrow = BodyMeasures.of(BodyShape(sex: 1, controls: [.hips: -1]))
        #expect(wide.seat > average.seat + 0.08 && narrow.seat < average.seat - 0.04 && abs(wide.waist - average.waist) < 0.04)
        // Muscles stand out more on a lean body than under fat, and the drawing shows them.
        let toned = BodyShape(build: 0.3, controls: [.tone: 1]), heavy = BodyShape(build: 1, controls: [.tone: 1])
        #expect(toned.amount(.relief) > 2 * heavy.amount(.relief) && BodyShape(controls: [.tone: -1]).amount(.relief) == 0)
        #expect(toned.definition > BodyShape(build: 0.3).definition)
        #expect(BodyMeasures.of(toned).waist < 1 && reach(toned) > 0.008)
    }
}
