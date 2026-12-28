import CoreGraphics
import Foundation
import Geometry
import SceneCore
import StageEngine
import Testing
import simd

struct BeatTests {
    let builder = StageBuilder(.basicForms, quality: .quick)

    @Test(arguments: [StageKind.placement, .forms, .construction, .contour, .shadowShapes, .fullValue, .zones])
    func beatsAreInOrderAndEndWithTheStep(_ kind: StageKind) {
        let s = builder.stage(kind), beats = s.beats([1: "Box", 2: "Sphere", 3: "Cylinder", 4: "Cone"])
        #expect(beats.last?.at == 1 && beats.count <= 7)
        for (a, b) in zip(beats, beats.dropFirst()) { #expect(b.at - a.at > 0.02, "\(kind): \(beats.map(\.at))") }
        // Every name appears exactly once.
        #expect(beats.flatMap(\.callouts).sorted() == Array(s.callouts.indices))
        #expect(beats.allSatisfy { !$0.title.isEmpty })
    }

    /// A name comes with its line, not at the end of the step.
    @Test func aNameAppearsWithItsLine() {
        let first = Stroke(line: [V2(0.1, 0.1), V2(0.9, 0.1)], role: .axis), second = Stroke(line: [V2(0.1, 0.9), V2(0.9, 0.9)], role: .axis)
        let s = Stage(id: "x", title: "Lines", note: "", strokes: [first, second], callouts: [Callout(anchor: V2(0.5, 0.9), text: "Low"), Callout(anchor: V2(0.5, 0.1), text: "High")])
        let beats = s.beats()
        #expect(beats.map(\.title) == ["High", "Low"] && abs(beats[0].at - 0.5) < 1e-9)
        #expect(beats.map(\.callouts) == [[1], [0]])
    }

    @Test func aFormThatIsSetBackKeepsItsOutlineAndTheTiming() {
        let strokes = builder.stage(.construction).strokes + builder.stage(.contour).strokes, back = strokes.settingBack([1])
        #expect(back.count == strokes.count && back.map(\.length) == strokes.map(\.length))
        for (a, b) in zip(strokes, back) {
            if a.formID != 1 { #expect(a == b) } else if a.role == .contour { #expect(b.strength > 0 && b.strength < a.strength * 0.3) } else { #expect(b.strength < a.strength * 0.3) }
        }
    }

    @Test func theMapKnowsWhichFormIsWhere() throws {
        let map = FormMap(.basicForms, height: 300), p = Projector(SceneSpec.basicForms.camera)
        for f in SceneSpec.basicForms.forms where f.id != 3 {
            // The top of each form is in sight.
            let top = try #require(p.project(f.transform.position + V3(0, f.shape.size.y * 0.2, 0)))
            #expect(map.form(near: top) == f.id, "\(f.name)")
        }
        #expect(map.form(at: V2(0.02, 0.02)) == nil)
        #expect(map.mask(of: [1])?.width == map.width && map.mask(of: []) == nil)
    }
}
