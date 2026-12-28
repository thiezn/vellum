@testable import Figure
import Foundation
import Geometry
import Testing
import simd

struct PosingTests {
    private let shape = BodyPreset.all[0].shape

    @Test func anglesStayWithinTheLimits() {
        var pose = Pose()
        for part in Joint.Part.allCases { for side in Side.allCases {
            let j = Joint(part, part.isPaired ? side : nil), limits = JointLimits.of(part)
            pose[j] = JointAngles(bend: 400, spread: -400, twist: 400)
            let a = pose[j]
            #expect(a.bend <= limits.bend.upperBound + 1e-6 && a.bend >= limits.bend.lowerBound - 1e-6, "\(part)")
            #expect(a.spread >= limits.spread.lowerBound - 1e-6 && a.spread <= limits.spread.upperBound + 1e-6, "\(part)")
        } }
        // An elbow does not bend backwards further than a few degrees, and a knee does not turn sideways.
        pose[.elbow, .left] = JointAngles(bend: -90)
        #expect(pose[.elbow, .left].bend > -15)
        pose[.knee, .left] = JointAngles(bend: 30, spread: 40)
        #expect(abs(pose[.knee, .left].spread) < 5)
    }

    @Test func theLastFingerJointFollowsTheMiddleOne() {
        var pose = Pose()
        pose[.index2, .right] = JointAngles(bend: 90)
        #expect(abs(pose[.index3, .right].bend - 90 * 0.66) < 1)
    }

    @Test(arguments: PosePreset.bodies.map(\.id)) func presetsStandOnTheGroundWithoutPassingThroughThemselves(_ id: String) {
        let p = PosePreset.bodies.first { $0.id == id }!
        let poser = Poser(shape), s = p.stance(shape)
        #expect(poser.depth(s.pose) < 0.008)
        #expect(poser.balance(s, contacts: p.contacts).isBalanced, "margin \(poser.balance(s, contacts: p.contacts).margin)")
        let skin = ResolvedFigure(FigureSpec(shape: shape, pose: s.pose)).vertices.map { Double($0.y) + s.pelvis.y }
        let model = BodyModel.shared
        var under: [String: Double] = [:]
        for v in skin.indices where skin[v] < -0.03 { let n = model.boneNames[Int(model.skinBones[Int(model.skinStart[v])])]; under[n] = min(under[n] ?? 0, skin[v]) }
        #expect(skin.min()! > -0.045 && skin.min()! < 0.02, "\(under) lowest point \(skin.min()!)")
    }

    @Test(arguments: [PoseHandle.hand(.left), .foot(.right), .hips, .chest, .head]) func draggingFollowsTheHandAndRespectsTheBody(_ h: PoseHandle) {
        let poser = Poser(shape)
        let start = PosePreset.bodies[0].stance(shape), contacts = poser.contacts(in: start)
        #expect(contacts.contains(.foot(.left)) && contacts.contains(.foot(.right)))
        let from = poser.place(h, in: start), move: V3 = switch h { case .hand: V3(0.1, 0.35, 0.3); case .foot: V3(-0.1, 0.25, 0.25); case .hips: V3(0, -0.15, 0); default: V3(0.03, -0.03, 0.08) }
        var s = start
        for k in 1...30 { s = poser.dragged(h, to: from + move * (Double(k) / 30), from: s, contacts: contacts, steps: 3) }
        #expect(distance(poser.place(h, in: s), from + move) < 0.04, "\(h.name) is \(distance(poser.place(h, in: s), from + move)) m off")
        #expect(poser.depth(s.pose) < 0.013)
        // The feet that stand stay where they are.
        if case .foot = h {} else {
            func ball(_ side: Side, _ s: Stance) -> V3 { s.pelvis + poser.skeleton.segment("toe3-1.\(side.rawValue)", in: poser.skeleton.posed(s.pose)).origin }
            for side in Side.allCases { #expect(distance(ball(side, s), ball(side, start)) < 0.03) }
        }
    }

    @Test func aHandCannotBePulledThroughTheBodyOrOutOfItsSocket() {
        let poser = Poser(shape), start = PosePreset.bodies[0].stance(shape), contacts = poser.contacts(in: start)
        var s = start
        let to = poser.place(.chest, in: start)
        for _ in 0..<40 { s = poser.dragged(.hand(.left), to: to, from: s, contacts: contacts, steps: 3) }
        #expect(poser.depth(s.pose) < 0.013)
        for _ in 0..<40 { s = poser.dragged(.hand(.left), to: V3(5, 1, 0), from: s, contacts: contacts, steps: 3) }
        let arm = distance(poser.place(.hand(.left), in: s), poser.place(.chest, in: s))
        #expect(arm < 1.0)
        for part in Joint.Part.allCases { for side in Side.allCases {
            let a = s.pose[Joint(part, part.isPaired ? side : nil)], l = JointLimits.of(part)
            #expect(l.bend.contains(a.bend.rounded(.toNearestOrAwayFromZero)) || abs(a.bend - l.bend.lowerBound) < 1 || abs(a.bend - l.bend.upperBound) < 1)
        } }
    }

    /// Pulling an elbow takes the hand along, unless the hand is locked. The elbow still goes where the arm lets it.
    @Test func aLockedHandStaysWhileTheElbowMoves() {
        let poser = Poser(shape), start = PosePreset.bodies[0].stance(shape), contacts = poser.contacts(in: start)
        var bent = start
        let raised = poser.place(.hand(.left), in: start) + V3(-0.05, 0.3, 0.25)
        for _ in 0..<12 { bent = poser.dragged(.hand(.left), to: raised, from: bent, contacts: contacts, steps: 3) }
        let hand = poser.place(.hand(.left), in: bent), elbow = poser.place(.elbow(.left), in: bent), goal = elbow + V3(0.12, 0.1, 0)
        func pulled(_ locks: Poser.Locks) -> (hand: Double, elbow: Double) {
            var s = bent
            for k in 1...20 { s = poser.dragged(.elbow(.left), to: elbow + (goal - elbow) * (Double(k) / 20), from: s, contacts: contacts, locks: locks, steps: 3) }
            return (distance(poser.place(.hand(.left), in: s), hand), distance(poser.place(.elbow(.left), in: s), elbow))
        }
        let free = pulled(Poser.Locks()), held = pulled(poser.locks([.hand(.left)], in: bent))
        print("elbow: free hand moved \(free.hand), locked \(held.hand); elbow \(free.elbow) and \(held.elbow)")
        #expect(free.hand > 0.05 && held.hand < 0.012 && held.elbow > 0.06)
    }

    /// With hands and feet locked, the hips go down and nothing slides.
    @Test func lockedPointsHoldWhileTheHipsMove() {
        let poser = Poser(shape), start = PosePreset.bodies[0].stance(shape), ends: [PoseHandle] = [.hand(.left), .hand(.right), .foot(.left), .foot(.right)]
        let locks = poser.locks(ends, in: start), from = poser.place(.hips, in: start)
        var s = start
        for k in 1...20 { s = poser.dragged(.hips, to: from + V3(0, -0.12, 0) * (Double(k) / 20), from: s, contacts: poser.contacts(in: start), locks: locks, steps: 3) }
        let slid = ends.map { distance(poser.place($0, in: s), poser.place($0, in: start)) }
        print("hips: \(poser.place(.hips, in: s).y - from.y), ends slid \(slid)")
        #expect(slid.allSatisfy { $0 < 0.02 } && poser.place(.hips, in: s).y < from.y - 0.05)
    }

    @Test func leaningTooFarLosesBalance() {
        let poser = Poser(shape)
        var s = PosePreset.bodies[0].stance(shape)
        #expect(poser.balance(s).isBalanced)
        s.pose.orientation = simd_quatd(angle: 0.35, axis: .xAxis)
        #expect(!poser.balance(s).isBalanced)
    }

    @Test func mirroringTwiceChangesNothing() {
        let p = PosePreset.bodies[1].pose, q = p.mirrored.mirrored
        for part in Joint.Part.allCases where part.isPaired { #expect(abs(p[part, .left].bend - q[part, .left].bend) < 1e-9) }
        let a = ResolvedFigure(FigureSpec(shape: shape, pose: p)), b = ResolvedFigure(FigureSpec(shape: shape, pose: p.mirrored))
        let l = a.segment("wrist.L").origin, r = b.segment("wrist.R").origin
        #expect(distance(l, V3(-r.x, r.y, r.z)) < 0.004)
    }
}

struct BodyTests {
    /// Every construction form follows the skin it stands for, on all bodies: the typical distance between the two.
    @Test(arguments: BodyPreset.all.map(\.id)) func constructionFitsEveryBody(_ body: String) {
        let b = BodyPreset.all.first { $0.id == body }!
        let map = AnatomyMap.shared, model = BodyModel.shared
        for id in ["standing", "seated", "contrapposto"] {
            let stance = PosePreset.bodies.first { $0.id == id }!.stance(b.shape), r = ResolvedFigure(FigureSpec(shape: b.shape, pose: stance.pose))
            for s in r.solids().filter({ s in ["thigh", "shank", "upperarm", "forearm", "ribcage", "head"].contains { s.mass.hasPrefix($0) } }) {
                guard let m = map.masses.firstIndex(of: s.mass) else { Issue.record("no skin for \(s.mass)"); continue }
                let own = Set(model.quads.indices.filter { Int(map.massOfQuad[$0]) == m }.flatMap { q in (0..<4).map { Int(model.quads[q][$0]) } })
                let all = own.map { abs(Double(s.distance(r.vertices[$0]))) }.sorted(), typical = all[all.count / 2]
                // The trunk carries breasts, shoulder blades and flesh that the egg leaves out on purpose.
                #expect(typical < (s.mass == "ribcage" ? 0.04 : s.mass == "head" ? 0.03 : 0.018), "\(b.id) \(id) \(s.id): \(typical)")
            }
        }
    }

    @Test func bodiesDifferClearly() {
        func size(_ id: String) -> (volume: Double, height: Double) {
            let s = BodyPreset.all.first { $0.id == id }!.shape, v = ResolvedFigure(FigureSpec(shape: s)).vertices, m = BodyModel.shared
            let volume = m.quads.reduce(Float(0)) { sum, q in
                let a = v[Int(q.x)], b = v[Int(q.y)], c = v[Int(q.z)], d = v[Int(q.w)]
                return sum + (dot(a, cross(b, c)) + dot(a, cross(c, d))) / 6
            }
            return (Double(volume), BodyMeasures.of(s).height)
        }
        #expect(size("heavy").volume > size("man").volume * 1.2)
        // Lean for the height: volume over height cubed.
        func bulk(_ id: String) -> Double { let s = size(id); return s.volume / (s.height * s.height * s.height) }
        #expect(bulk("runner") < bulk("woman") * 0.9 && size("runner").height > size("woman").height)
        #expect(size("short").height < size("woman").height - 0.05)
    }

    @Test(arguments: BodyPreset.all.map(\.id)) func measuresAreHuman(_ body: String) {
        let b = BodyPreset.all.first { $0.id == body }!
        let m = BodyMeasures.of(b.shape)
        #expect((6.3...8.6).contains(m.heads), "\(b.id): \(m.heads) heads")
        #expect((1.4...2.05).contains(m.height), "\(b.id): \(m.height) m")
        #expect(zip(m.levels, m.levels.dropFirst()).allSatisfy { $0.heads < $1.heads }, "\(m.levels.map(\.heads))")
        print(b.id, "height", m.height, "heads", m.heads, m.levels.map { "\($0.name) \(($0.heads * 100).rounded() / 100)" }, "shoulders", m.shoulders)
    }

    @Test func anatomyNamesEveryPlaceOnTheSkin() {
        let map = AnatomyMap.shared
        #expect(map.massOfQuad.count == BodyModel.shared.quads.count)
        #expect(map.massOfQuad.allSatisfy { Int($0) < map.masses.count })
        #expect(map.masses.allSatisfy { Anatomy.shared.mass($0) != nil })
        // Left stays left.
        let model = BodyModel.shared, v = SurfaceMap.reference.vertices
        for (i, q) in model.quads.enumerated() {
            let x = (v[Int(q.x)].x + v[Int(q.z)].x) / 2, name = map.masses[Int(map.massOfQuad[i])]
            if abs(x) > 0.03 { #expect(!(x > 0 && name.hasSuffix(".R")) && !(x < 0 && name.hasSuffix(".L"))) }
        }
    }
}
