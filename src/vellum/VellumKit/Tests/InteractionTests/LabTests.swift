import CoreGraphics
import Interaction
import SceneCore
import Testing
import simd

@MainActor @Suite struct LabTests {
    let model = LabModel(.basicForms)
    let frame = PlateFrame(rect: CGRect(x: 0, y: 0, width: 1200, height: 900))

    private func interaction() -> LabInteraction {
        let i = LabInteraction(model)
        i.frame = frame
        return i
    }
    private func place(_ p: V3) -> CGPoint { frame.view(Projector(model.spec.camera).project(p)!) }
    private func drag(_ i: LabInteraction, from a: CGPoint, to b: CGPoint, steps: Int = 10) {
        i.handle(.dragBegan(a))
        var last = a
        for k in 1...steps {
            let t = Double(k) / Double(steps), p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            i.handle(.dragMoved(p, CGSize(width: p.x - last.x, height: p.y - last.y)))
            last = p
        }
        i.handle(.dragEnded)
    }

    @Test func tapSelectsAndEmptyTapDeselects() {
        let i = interaction()
        i.handle(.tap(place(V3(0.2, 0.26, 0.62))))
        #expect(model.selection == 2)
        i.handle(.tap(CGPoint(x: 5, y: 890)))
        #expect(model.selection == nil)
    }

    @Test func draggedFormStaysUnderTheFinger() {
        model.selection = nil
        let start = model.spec[form: 2]!.transform.position
        let grabbed = V3(0.2, 0.52, 0.62)
        let goal = grabbed + V3(0.4, 0, 0.3)
        drag(interaction(), from: place(grabbed - V3(0, 0.001, 0)), to: place(goal))
        let moved = model.spec[form: 2]!.transform.position - start
        #expect(abs(moved.y) < 1e-9)
        #expect(distance(moved, V3(0.4, 0, 0.3)) < 0.03)
    }

    @Test func handleMovesAlongOneAxisOnly() throws {
        model.selection = 1
        let start = model.spec[form: 1]!.transform.position
        let h = try #require(LabInteraction.handles(model.spec, 1, tool: .move).first { $0.axis == 1 })
        let tip = frame.view(h.tip)
        drag(interaction(), from: tip, to: CGPoint(x: tip.x, y: tip.y - 120))
        let moved = model.spec[form: 1]!.transform.position - start
        #expect(moved.y > 0.1)
        #expect(abs(moved.x) < 1e-9 && abs(moved.z) < 1e-9)
    }

    @Test func sizeHandleStretchesOneAxis() throws {
        model.selection = 1
        model.tool = .size
        let h = try #require(LabInteraction.handles(model.spec, 1, tool: .size).first { $0.axis == 1 })
        let tip = frame.view(h.tip)
        drag(interaction(), from: tip, to: CGPoint(x: tip.x, y: tip.y - 100))
        let s = model.spec[form: 1]!.transform.scale
        #expect(s.y > 1.1)
        #expect(s.x == 1 && s.z == 1)
    }

    @Test func dragOnEmptyCanvasOrbitsAtConstantDistance() {
        let before = model.spec.camera
        drag(interaction(), from: CGPoint(x: 20, y: 60), to: CGPoint(x: 300, y: 100))
        #expect(model.spec.camera.position != before.position)
        #expect(abs(model.spec.camera.distance - before.distance) < 1e-9)
        #expect(model.spec.camera.target == before.target)
    }

    @Test func oneGestureIsOneUndoStep() {
        let before = model.spec
        drag(interaction(), from: CGPoint(x: 20, y: 60), to: CGPoint(x: 300, y: 100))
        let after = model.spec
        model.undo()
        #expect(model.spec == before)
        #expect(!model.canUndo)
        model.redo()
        #expect(model.spec == after)
    }

    @Test func pinchWalksButKeepsTheLens() {
        let before = model.spec.camera, i = interaction()
        i.handle(.pinchBegan)
        i.handle(.pinched(2))
        i.handle(.pinchEnded)
        #expect(abs(model.spec.camera.distance - before.distance / 2) < 1e-9)
        #expect(model.spec.camera.focalLength == before.focalLength)
    }

    @Test(arguments: [0.46, 0.75, 1.6]) func framingShowsEverything(aspect: Double) {
        model.setAspect(aspect)
        model.frameIfCropped()
        let p = Projector(model.spec.camera)
        for f in model.spec.forms {
            let q = p.project(f.transform.position)!
            #expect(q.x > 0.05 && q.x < aspect - 0.05 && q.y > 0.05 && q.y < 0.95)
        }
    }

    @Test func addedFormsStandOnTheGroundWithoutTouching() {
        for _ in 0..<5 { model.add(.box(size: V3(0.5, 0.5, 0.5))) }
        let boxes = model.spec.forms.suffix(5)
        for b in boxes {
            #expect(abs(Double(b.localMesh().transformed(by: b.transform).bounds.min.y)) < 1e-6)
            for c in boxes where c.id != b.id { #expect(distance(b.transform.position, c.transform.position) > 0.5) }
        }
    }

    @Test func steppingBackKeepsPointsInTheFreeArea() {
        let free = CGRect(x: 0, y: 100, width: 400, height: 300)
        let f = PlateFrame.fitting(CGSize(width: 400, height: 800), free: free, aspect: 0.5, including: [V2(-5, 0.3), V2(4, 0.2)])
        for p in [V2(-5, 0.3), V2(4, 0.2), V2(0, 0), V2(0.5, 1)] { #expect(free.contains(f.view(p))) }
    }
}
