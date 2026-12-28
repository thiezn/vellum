import CoreGraphics
import Figure
import Geometry
import Interaction
import SceneCore
import StageEngine
import Testing
import simd

@MainActor struct LabFigureTests {
    private func model(_ pose: Int = 0, turned: Double = 0) -> LabModel {
        let shape = BodyPreset.all[0].shape, p = PosePreset.bodies[pose], s = p.stance(shape)
        var scene = SceneSpec.study(FigureSpec(shape: shape, pose: s.pose), pelvis: s.pelvis, yaw: 30, seat: p.seat)
        scene.forms[0].transform.quaternion = Transform.yaw(turned)
        return LabModel(scene)
    }
    private func lowest(_ m: LabModel) -> Double {
        let f = m.spec.forms[0]
        return Double(f.localMesh(detail: 48).transformed(by: f.transform).bounds.min.y)
    }

    @Test func aHandFollowsThePointer() throws {
        let m = model(turned: 40), i = LabInteraction(m)
        i.frame = PlateFrame(rect: CGRect(x: 0, y: 0, width: 750, height: 1000))
        #expect(m.isPosing && m.poseHandles.count == PoseHandle.allCases.count)
        let hand = try #require(m.poseHandles.first { $0.handle == .hand(.left) }), before = m.spec
        let start = i.frame.view(try #require(Projector(m.spec.camera).project(hand.place))), goal = CGPoint(x: start.x + 40, y: start.y - 150)
        i.handle(.dragBegan(start))
        #expect(i.pulled == .hand(.left))
        for k in 1...12 { let t = Double(k) / 12; i.handle(.dragMoved(CGPoint(x: start.x + (goal.x - start.x) * t, y: start.y + (goal.y - start.y) * t), .zero)) }
        let after = try #require(m.poseHandles.first { $0.handle == .hand(.left) }), at = i.frame.view(try #require(Projector(m.spec.camera).project(after.place)))
        #expect(hypot(at.x - goal.x, at.y - goal.y) < 12, "\(at) \(goal)")
        i.handle(.dragEnded)
        #expect(i.pulled == nil && abs(lowest(m)) < 0.03)
        // The whole drag is one step.
        m.undo()
        #expect(m.spec.forms == before.forms && !m.canUndo)
    }

    @Test func anotherBodyStandsOnTheSameGround() {
        let m = model(1), place = m.spec.forms[0].transform.position
        for b in BodyPreset.all.dropFirst() {
            m.setShape(b.shape)
            #expect(abs(lowest(m)) < 0.03, "\(b.id) \(lowest(m))")
            #expect(m.balance?.isBalanced == true, "\(b.id)")
            #expect(length((m.spec.forms[0].transform.position - place) * V3(1, 0, 1)) < 0.12)
        }
    }

    @Test func posesBringTheirSeatAndTakeItAway() throws {
        let m = model(), seated = try #require(PosePreset.bodies.first { $0.id == "seated" })
        m.setPose(seated)
        #expect(m.spec.forms.count == 2 && m.contacts.contains { if case .seat(let h) = $0 { h > 0.3 } else { false } })
        m.setPose(PosePreset.bodies[0])
        #expect(m.spec.forms.count == 1)
        #expect(m.tool == .pose)
    }

    /// A tap on a point locks it, another one lets go. A locked hand keeps its place in the scene while the elbow is dragged.
    @Test func aTapLocksAPoint() throws {
        let m = model(turned: 25), i = LabInteraction(m)
        i.frame = PlateFrame(rect: CGRect(x: 0, y: 0, width: 750, height: 1000))
        func place(_ h: PoseHandle) throws -> V3 { try #require(m.poseHandles.first { $0.handle == h }).place }
        func at(_ h: PoseHandle) throws -> CGPoint { i.frame.view(try #require(Projector(m.spec.camera).project(try place(h)))) }
        func drag(_ h: PoseHandle, _ by: CGSize) throws {
            let from = try at(h)
            i.handle(.dragBegan(from))
            for k in 1...12 { i.handle(.dragMoved(CGPoint(x: from.x + by.width * Double(k) / 12, y: from.y + by.height * Double(k) / 12), .zero)) }
            i.handle(.dragEnded)
        }
        try drag(.hand(.left), CGSize(width: 10, height: -120))
        i.handle(.tap(try at(.hand(.left))))
        #expect(m.locked == [.hand(.left)] && m.inspected == nil)
        let hand = try place(.hand(.left)), elbow = try place(.elbow(.left))
        try drag(.elbow(.left), CGSize(width: 45, height: -25))
        let slid = distance(try place(.hand(.left)), hand), turned = distance(try place(.elbow(.left)), elbow)
        #expect(slid < 0.012 && turned > 0.02, "\(slid) \(turned)")
        // The lock goes along when the locked point itself is dragged.
        try drag(.hand(.left), CGSize(width: 0, height: -40))
        let moved = distance(try place(.hand(.left)), hand)
        #expect(moved > 0.03 && m.locked == [.hand(.left)], "\(moved)")
        i.handle(.tap(try at(.hand(.left))))
        #expect(m.locked.isEmpty)
    }

    @Test func tappingNamesAPart() throws {
        let m = model(), i = LabInteraction(m)
        // While posing, the points themselves are for locking.
        m.tool = .move
        i.frame = PlateFrame(rect: CGRect(x: 0, y: 0, width: 750, height: 1000))
        let r = ResolvedFigure(try #require(m.selectedFigure)), knee = m.spec.forms[0].transform.point(r.segment("lowerleg01.L").origin), chest = m.spec.forms[0].transform.point(r.segment("spine02").origin)
        let c = Projector(m.spec.camera)
        i.handle(.tap(i.frame.view(try #require(c.project(knee)))))
        #expect(m.inspected.map { $0.answer.path.hasPrefix("Leg") || $0.answer.title == "Kneecap" } == true, "\(String(describing: m.inspected?.answer))")
        i.handle(.tap(i.frame.view(try #require(c.project(chest)))))
        #expect(m.inspected?.answer.path.hasPrefix("Trunk") == true, "\(String(describing: m.inspected?.answer))")
        i.handle(.tap(CGPoint(x: 5, y: 5)))
        #expect(m.inspected == nil)
    }

    @Test func toolsFitTheSelection() {
        let m = model()
        #expect(LabModel.Tool.fitting(m.selectedForm?.shape) == [.pose, .move, .turn])
        #expect(LabModel.Tool.fitting(.figure(FigureSpec(part: .bust))) == [.turn, .move])
        m.add(.box(size: V3(0.3, 0.3, 0.3)))
        #expect(m.tool != .pose)
        m.selection = 1
        #expect(m.tool == .pose)
    }
}
