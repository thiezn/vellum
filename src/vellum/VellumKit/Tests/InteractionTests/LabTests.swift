import CoreGraphics
import Interaction
import Geometry
import SceneCore
import StageEngine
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
        model.setView(aspect: aspect)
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

    // MARK: Light

    @Test func domeGoesBothWays() {
        for pad in [V2(0.3, -0.6), V2(-0.8, 0.1), V2(0.05, 0.7)] {
            #expect(distance(LightDome.pad(LightDome.direction(pad, model.spec.camera), model.spec.camera), pad) < 1e-9)
        }
        // The rim is level, the middle is overhead, and right on the pad is right in the picture.
        #expect(abs(LightDome.direction(V2(1, 0), model.spec.camera).y) < 1e-9)
        #expect(LightDome.direction(.zero, model.spec.camera).y > 0.999)
        #expect(dot(LightDome.direction(V2(1, 0), model.spec.camera), Projector(model.spec.camera).right) > 0.99)
        // The bottom of the pad is on the viewer's side.
        #expect(dot(LightDome.direction(V2(0, 1), model.spec.camera), Projector(model.spec.camera).forward) < 0)
    }

    @Test func lampKeepsItsDistanceOnTheDome() {
        guard case .lamp(let before, _, _) = model.light?.kind else { Issue.record("no lamp"); return }
        model.moveLight(to: V2(0.6, -0.2))
        guard case .lamp(let after, _, _) = model.light?.kind else { Issue.record("no lamp"); return }
        let t = model.spec.camera.target
        #expect(abs(distance(before, t) - distance(after, t)) < 1e-9)
        #expect(distance(LightDome.pad(after - t, model.spec.camera), V2(0.6, -0.2)) < 1e-9)
        model.undo()
        #expect(model.spec == .basicForms)
    }

    @Test func daylightSwapsLampsForTheSunAndBack() {
        model.setDaylight(true)
        #expect(model.spec.hasDaylight && model.spec.resolvedLights.count == 1 && model.spec.resolvedLights[0].isSun)
        #expect(model.spec.environment.ambientLux > 5000)
        let path = LightDome.path(SunTime(hour: 10), model.spec.camera)
        let noon = path.min { abs($0.hour - 12) < abs($1.hour - 12) }!
        model.moveLight(to: noon.pad)
        guard case .sun(let time, _, let lux) = model.light?.kind else { Issue.record("no sun"); return }
        #expect(abs(time.hour - 12) < 0.06 && lux > 80_000)
        model.setDaylight(false)
        #expect(!model.spec.hasDaylight && model.spec.resolvedLights.count == 1 && !model.spec.resolvedLights[0].isSun)
        #expect(model.spec.environment.ambientLux == EnvironmentSpec().ambientLux)
    }

    @Test func draggedLampStaysUnderThePointer() throws {
        model.edit { $0.lights[0].kind = .lamp(position: V3(-0.4, 1.1, -0.6), radius: 0.1, lumens: 800) }
        let i = interaction()
        i.showsLamps = true
        let from = frame.view(try #require(LabInteraction.lamps(model.spec).first).place), to = CGPoint(x: from.x + 160, y: from.y + 40)
        drag(i, from: from, to: to)
        let now = frame.view(try #require(LabInteraction.lamps(model.spec).first).place)
        #expect(hypot(now.x - to.x, now.y - to.y) < 0.5)
    }

    @Test func studyHoldsOnlyWhatIsShown() async {
        model.showsZones = true
        model.showsLightRays = true
        await model.settle()
        #expect(model.study.zones.count >= 3 && !(model.study.light?.rays.isEmpty ?? true))
        #expect(model.study.lines.isEmpty && model.study.tone.isEmpty)
        model.look = .lines
        await model.settle()
        #expect(!model.study.lines.isEmpty && !model.study.tone.isEmpty)
        (model.showsZones, model.showsLightRays, model.look) = (false, false, .shaded)
        #expect(model.study.lines.isEmpty && model.study.zones.isEmpty)
    }

    @Test func trimmingKeepsTheSameDrawing() {
        var tall = model.spec.camera
        tall.frame.aspect = 0.46
        let paper = tall.trimmedToPaper(around: V2(0.23, 0.6))
        #expect(paper.frame.aspect == 0.75)
        let a = Projector(tall), b = Projector(paper), p = V3(0.2, 0.3, 0.6), q = V3(-0.5, 0.1, 0.2)
        // The same picture, only on a smaller sheet: widths relative to the sheet's width are unchanged.
        let before = (a.project(p)! - a.project(q)!) / 0.46, after = (b.project(p)! - b.project(q)!) / 0.75
        #expect(distance(before, after) < 1e-9)
    }

    @Test func windowShiftIsNoEditAndKeepsPerspective() {
        let before = Projector(model.spec.camera).project(V3(0.2, 0.3, 0.6))!
        model.setView(aspect: model.spec.camera.frame.aspect, shift: V2(0.05, 0.2))
        let after = Projector(model.spec.camera).project(V3(0.2, 0.3, 0.6))!
        #expect(distance(before - after, V2(0.05, 0.2)) < 1e-12)
        #expect(!model.canUndo)
        model.edit { $0.camera.focalLength = 80 }
        model.undo()
        #expect(model.spec.camera.frame.offset == V2(0.05, 0.2))
    }
}

/// What is seen through the viewfinder is what goes on paper.
@MainActor struct ViewfinderTests {
    @Test func cropsWithoutChangingThePerspective() throws {
        let m = LabModel(.basicForms)
        m.setView(aspect: 1.6)
        let v = Viewfinder(centre: V2(0.7, 0.55), height: 0.5, aspect: 0.75)
        m.viewfinder = v
        let whole = Projector(m.spec.camera), cut = Projector(m.framed.camera)
        for f in m.spec.forms {
            let a = try #require(whole.project(f.transform.position)), b = try #require(cut.project(f.transform.position))
            #expect(distance((a - v.low) / v.height, b) < 1e-9)
        }
    }

    /// A panel may push the picture aside, but never the forms out of it.
    @Test func panelsKeepTheFormsInView() throws {
        let m = LabModel(.basicForms)
        m.setView(aspect: 1.7)
        m.frameAll()
        m.setView(aspect: 1.7, shift: m.reachable(V2(0.6, 0.5)))
        let p = Projector(m.spec.camera), places = m.spec.forms.compactMap { p.project($0.transform.position) }
        #expect(places.count == m.spec.forms.count)
        #expect(places.allSatisfy { $0.x > 0 && $0.y > 0 && $0.x < 1.7 && $0.y < 1 })
        #expect(m.shift.x > 0 && m.reachable(.zero) == .zero)
    }

    @Test func staysOnTheSubjectWhenAPanelOpens() throws {
        let m = LabModel(.basicForms)
        m.setView(aspect: 1.6)
        m.viewfinder = Viewfinder(centre: V2(0.8, 0.5), height: 0.4, aspect: 1)
        let form = m.spec.forms[0].transform.position
        let before = try #require(Projector(m.framed.camera).project(form))
        m.setView(aspect: 1.6, shift: V2(0.15, 0.08))
        let after = try #require(Projector(m.framed.camera).project(form))
        #expect(distance(before, after) < 1e-9)
    }

    @Test func movesAndResizesInsideThePicture() throws {
        let m = LabModel(.basicForms), i = LabInteraction(m), start = m.spec.camera.position
        m.setView(aspect: 1.5)
        m.viewfinder = Viewfinder(centre: V2(0.75, 0.5), height: 0.4, aspect: 1)
        i.frame = PlateFrame(rect: CGRect(x: 0, y: 0, width: 1500, height: 1000))
        i.showsFinder = true
        i.handle(.dragBegan(CGPoint(x: 750, y: 500)))
        i.handle(.dragMoved(CGPoint(x: 5000, y: 500), CGSize(width: 4250, height: 0)))
        i.handle(.dragEnded)
        let moved = try #require(m.viewfinder)
        #expect(abs(moved.high.x - 1.5) < 1e-9 && moved.height == 0.4)
        i.handle(.dragBegan(CGPoint(x: moved.low.x * 1000, y: moved.low.y * 1000)))
        i.handle(.dragMoved(CGPoint(x: 0, y: -400), .zero))
        i.handle(.dragEnded)
        let large = try #require(m.viewfinder)
        #expect(large.low.y >= -1e-9 && abs(large.high.y - 0.7) < 1e-9 && abs(large.size.x / large.size.y - 1) < 1e-9)
        #expect(m.spec.camera.position == start)
    }
}
