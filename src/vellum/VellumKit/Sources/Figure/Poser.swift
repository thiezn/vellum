import Foundation
import Geometry
import simd

/// Something that can be dragged to pose a figure.
public enum PoseHandle: Hashable, Sendable, CaseIterable, Identifiable {
    case hand(Side), foot(Side), elbow(Side), knee(Side), head, chest, hips
    public var id: Self { self }
    public static let allCases: [PoseHandle] = [.head, .chest, .hips] + Side.allCases.flatMap { [.hand($0), .elbow($0), .knee($0), .foot($0)] }
    public var name: String {
        switch self {
        case .hand(let s): "\(s.name) hand"
        case .foot(let s): "\(s.name) foot"
        case .elbow(let s): "\(s.name) elbow"
        case .knee(let s): "\(s.name) knee"
        case .head: "head"
        case .chest: "chest"
        case .hips: "hips"
        }
    }
    var bone: String {
        switch self {
        case .hand(let s): "wrist.\(s.rawValue)"
        case .foot(let s): "foot.\(s.rawValue)"
        case .elbow(let s): "lowerarm01.\(s.rawValue)"
        case .knee(let s): "lowerleg01.\(s.rawValue)"
        case .head: "head"
        case .chest: "spine01"
        case .hips: "root"
        }
    }
    /// The point on the bone that is held.
    var grip: V3 {
        switch self {
        case .hand: V3(0, -0.05, 0)
        case .head: V3(0, 0.08, 0.02)
        case .chest: V3(0, -0.08, 0.02)
        default: .zero
        }
    }
}

/// Where a figure touches the ground or its seat.
public enum Contact: Hashable, Sendable, Codable {
    /// The whole sole.
    case foot(Side)
    /// The ball of the foot, with the heel off the ground.
    case ball(Side)
    /// The outer edge of the foot and shin, as in sitting cross-legged.
    case side(Side)
    case hand(Side)
    case knee(Side)
    /// The buttocks, at this height above the ground.
    case seat(height: Double)
    case back, head

    public var mirrored: Contact {
        func other(_ s: Side) -> Side { s == .left ? .right : .left }
        return switch self { case .foot(let s): .foot(other(s)); case .ball(let s): .ball(other(s)); case .side(let s): .side(other(s)); case .hand(let s): .hand(other(s)); case .knee(let s): .knee(other(s)); default: self }
    }
}

/// A pose with the height of the pelvis joint above the ground.
public struct Stance: Hashable, Sendable {
    public var pose: Pose
    /// Place of the pelvis joint. The ground is at zero.
    public var pelvis: V3
    public init(pose: Pose, pelvis: V3) {
        self.pose = pose
        self.pelvis = pelvis
    }
}

/// Finds poses that a body can take: dragged by hand, standing on the ground, within every joint's limits, and without
/// passing through itself.
public struct Poser: Sendable {
    let rest: RestBody
    public var skeleton: Skeleton { rest.skeleton }

    public init(_ shape: BodyShape, model: BodyModel = .shared) { rest = RestBody.of(shape, model) }

    /// Joints that move, with how easily they do. The large joints near the middle of the body are the stiffest.
    private static let movable: [(Joint, axis: Int, ease: Double)] = {
        func all(_ p: Joint.Part, _ ease: Double, axes: [Int]) -> [(Joint, axis: Int, ease: Double)] {
            (p.isPaired ? Side.allCases.map { Joint(p, $0) } : [Joint(p)]).flatMap { j in axes.map { (j, $0, ease) } }
        }
        return all(.lumbar, 0.35, axes: [0, 1, 2]) + all(.chest, 0.35, axes: [0, 1, 2]) + all(.neck, 0.4, axes: [0, 1, 2]) + all(.head, 0.3, axes: [0, 1, 2])
            + all(.girdle, 0.25, axes: [0, 1]) + all(.shoulder, 1, axes: [0, 1, 2]) + all(.elbow, 1, axes: [0]) + all(.wrist, 0.35, axes: [0, 1])
            + all(.hip, 0.8, axes: [0, 1, 2]) + all(.knee, 1, axes: [0]) + all(.ankle, 0.7, axes: [0, 1]) + all(.toes, 0.7, axes: [0])
    }()

    /// What the solver tries to reach: a value that should be zero, already multiplied by its importance.
    private struct Goals {
        var points: [(bone: Int, at: V3, target: V3, weight: V3)] = []
        /// Points that rest on the ground: height above it, less a radius.
        var touching: [(bone: Int, at: V3, height: Double, weight: Double)] = []
        /// Points that may not sink into the ground.
        var above: [(bone: Int, at: V3, radius: Double)] = []
        /// Directions that should point up, such as a flat foot's.
        var upright: [(bone: Int, weight: Double)] = []
        var balance = 0.0
        var support: [(bone: Int, at: V3)] = []
        /// How strongly joints keep to where they started.
        var stiffness = 0.05
        /// How strongly the pelvis keeps its place and its turn.
        var pelvis = 0.05
        var turning = 0.3
    }

    /// How far something is past a limit, with a rounded corner. A sharp one leaves the solver without a usable slope for
    /// everything that rests exactly on the limit.
    private static func hinge(_ d: Double) -> Double { d > ease ? d : d < -ease ? 0 : (d + ease) * (d + ease) / (4 * ease) }
    private static let ease = 0.003

    private func residuals(_ s: Stance, _ from: Stance, _ g: Goals) -> [Double] {
        let p = skeleton.posed(s.pose)
        var r: [Double] = []
        r.reserveCapacity(200)
        func place(_ bone: Int, _ at: V3) -> V3 { s.pelvis + p.heads[bone] + p.axes[bone].act(at) }
        for q in g.points { let d = (place(q.bone, q.at) - q.target) * q.weight; r += [d.x, d.y, d.z] }
        for q in g.touching { r.append((place(q.bone, q.at).y - q.height) * q.weight) }
        for q in g.above { r.append(Self.hinge(q.radius - place(q.bone, q.at).y) * 8) }
        for q in g.upright { let up = p.axes[q.bone].act(.yAxis); r += [up.x * q.weight, up.z * q.weight] }
        for d in rest.volumes.overlaps(p, reach: Self.ease) { r.append(Self.hinge(d) * 10) }
        if g.balance > 0, !g.support.isEmpty {
            let c = rest.volumes.centreOfMass(p) + s.pelvis, m = g.support.map { place($0.bone, $0.at) }.reduce(.zero, +) / Double(g.support.count)
            r += [(c.x - m.x) * g.balance, (c.z - m.z) * g.balance]
        }
        for (j, axis, ease) in Self.movable { r.append((s.pose[j][axis] - from.pose[j][axis]).radians * g.stiffness / ease) }
        let d = (s.pelvis - from.pelvis) * g.pelvis
        r += [d.x, d.y, d.z]
        let t = (s.pose.orientation * from.pose.orientation.inverse).imag * 2 * g.turning
        r += [t.x, t.y, t.z]
        return r
    }

    /// Damped least squares with the limits applied after every step.
    private func solve(_ start: Stance, _ goals: Goals, steps: Int, turnsPelvis: Bool = true) -> Stance {
        let n = Self.movable.count + 6, h = 1e-4
        var now = start, damping = 1e-4
        func moved(_ s: Stance, _ i: Int, _ by: Double) -> Stance {
            var out = s
            if i < Self.movable.count {
                let (j, axis, _) = Self.movable[i]
                var a = s.pose[j]
                a[axis] += by.degrees
                out.pose[j] = a
            } else if i < Self.movable.count + 3 {
                out.pelvis[i - Self.movable.count] += by
            } else if turnsPelvis {
                var axis = V3.zero
                axis[i - Self.movable.count - 3] = 1
                out.pose.orientation = simd_quatd(angle: by, axis: axis) * s.pose.orientation
            }
            return out
        }
        var r = residuals(now, start, goals), cost = r.reduce(0) { $0 + $1 * $1 }
        for _ in 0..<steps {
            // The slope of every residual, without regard to limits.
            let columns: [[Double]] = (0..<n).map { i in
                let next: Stance
                if i < Self.movable.count {
                    let (j, axis, _) = Self.movable[i]
                    next = Stance(pose: now.pose.nudged(j, axis, by: h.degrees), pelvis: now.pelvis)
                } else { next = moved(now, i, h) }
                let q = residuals(next, start, goals)
                let column = zip(q, r).map { ($0 - $1) / h }
                // A joint at its limit goes along the limit, or takes no part, when it is asked to go further.
                if i < Self.movable.count {
                    let (j, axis, _) = Self.movable[i], push = -zip(column, r).reduce(0) { $0 + $1.0 * $1.1 }
                    let by = push < 0 ? -h : h, free = now.pose.nudged(j, axis, by: by.degrees)[j], held = moved(now, i, by)
                    let lost = (0..<3).reduce(0) { $0 + abs(free[$1] - held.pose[j][$1]) }
                    if lost > h.degrees * 0.01 {
                        if (0..<3).allSatisfy({ abs(held.pose[j][$0] - now.pose[j][$0]) < h.degrees * 0.01 }) { return [Double](repeating: 0, count: r.count) }
                        return zip(residuals(held, start, goals), r).map { ($0 - $1) / by }
                    }
                }
                return column
            }
            var normal = [Double](repeating: 0, count: n * n), slope = [Double](repeating: 0, count: n)
            for i in 0..<n {
                slope[i] = -zip(columns[i], r).reduce(0) { $0 + $1.0 * $1.1 }
                for j in 0...i {
                    var sum = 0.0
                    for k in r.indices { sum += columns[i][k] * columns[j][k] }
                    normal[i * n + j] = sum
                    normal[j * n + i] = sum
                }
            }
            var improved = false
            for _ in 0..<7 {
                guard let step = Self.solve(normal, slope, damping: damping, n) else { damping *= 10; continue }
                let largest = step.map(abs).max() ?? 0, k = min(1, 0.6 / max(largest, 1e-9))
                var next = now
                for i in 0..<n where step[i] != 0 { next = moved(next, i, step[i] * k) }
                let q = residuals(next, start, goals), c = q.reduce(0) { $0 + $1 * $1 }
                if c < cost {
                    improved = cost - c > cost * 1e-5
                    (now, r, cost) = (next, q, c)
                    damping = max(damping / 4, 1e-7)
                    break
                }
                damping *= 6
            }
            if !improved { break }
        }
        return now
    }

    /// Cholesky.
    private static func solve(_ a: [Double], _ b: [Double], damping: Double, _ n: Int) -> [Double]? {
        var l = a
        for i in 0..<n { l[i * n + i] += damping + 1e-9 }
        for i in 0..<n {
            for j in 0...i {
                var sum = l[i * n + j]
                for k in 0..<j { sum -= l[i * n + k] * l[j * n + k] }
                if i == j {
                    guard sum > 0 else { return nil }
                    l[i * n + i] = sum.squareRoot()
                } else { l[i * n + j] = sum / l[j * n + j] }
            }
        }
        var y = b
        for i in 0..<n { for k in 0..<i { y[i] -= l[i * n + k] * y[k] }; y[i] /= l[i * n + i] }
        for i in (0..<n).reversed() { for k in (i + 1)..<n { y[i] -= l[k * n + i] * y[k] }; y[i] /= l[i * n + i] }
        return y
    }

    // MARK: Contacts

    private func add(_ contacts: [Contact], to g: inout Goals, weight: Double = 3) {
        let v = rest.volumes
        func bone(_ n: String) -> Int { skeleton.boneIndex(n) }
        for c in contacts {
            switch c {
            case .foot(let s):
                let f = bone("foot.\(s.rawValue)"), p = v.soles[s]!
                for q in [p.heel, p.inner, p.outer] { g.touching.append((f, q, 0, weight)); g.support.append((f, q)) }
            case .ball(let s):
                let f = bone("foot.\(s.rawValue)"), p = v.soles[s]!, toe = bone("toe3-1.\(s.rawValue)")
                for q in [p.inner, p.outer] { g.touching.append((f, q, 0, weight)); g.support.append((f, q)) }
                g.touching.append((toe, p.toe, 0, weight))
                g.upright.append((toe, 0.3))
            case .side(let s):
                let f = bone("foot.\(s.rawValue)"), shin = bone("lowerleg01.\(s.rawValue)")
                g.touching.append((f, V3(s.sign * 0.03, -0.02, 0.02), 0.042, weight))
                g.touching.append((shin, V3(0, -0.05, 0), 0.07, weight * 0.7))
            case .hand(let s):
                let h = bone("wrist.\(s.rawValue)"), k = bone("finger3-1.\(s.rawValue)")
                g.touching.append((h, .zero, 0.03, weight))
                g.touching.append((k, .zero, 0.018, weight))
                g.support.append((h, .zero))
            case .knee(let s): g.touching.append((bone("lowerleg01.\(s.rawValue)"), .zero, 0.052, weight))
            case .seat(let height):
                for s in Side.allCases { g.touching.append((bone("upperleg01.\(s.rawValue)"), .zero, height + v.seat, weight)); g.support.append((bone("upperleg01.\(s.rawValue)"), .zero)) }
            case .back: g.touching.append((bone("spine01"), V3(0, -0.06, 0), v.back, weight)); g.support.append((bone("spine01"), .zero))
            case .head: g.touching.append((bone("head"), V3(0, 0.08, 0), v.skull, weight))
            }
        }
        // Everything else stays above the ground.
        for s in Side.allCases {
            let f = bone("foot.\(s.rawValue)"), p = v.soles[s]!, toe = bone("toe3-1.\(s.rawValue)")
            for q in [p.heel, p.inner, p.outer] { g.above.append((f, q, 0)) }
            g.above.append((toe, p.toe, 0))
            g.above.append((bone("wrist.\(s.rawValue)"), .zero, 0.03))
            g.above.append((bone("finger3-3.\(s.rawValue)"), V3(0, -0.02, 0), 0.01))
            g.above.append((bone("finger1-3.\(s.rawValue)"), V3(0, -0.02, 0), 0.01))
            g.above.append((bone("lowerleg01.\(s.rawValue)"), .zero, 0.052))
            g.above.append((bone("lowerarm01.\(s.rawValue)"), .zero, 0.04))
        }
        // What touches the ground is held there already.
        g.above.removeAll { a in g.touching.contains { $0.bone == a.bone && $0.at == a.at && $0.weight > 1 } }
    }

    /// Sets a pose on the ground with its contacts, changing it as little as possible.
    public func settled(_ pose: Pose, on contacts: [Contact]) -> Stance {
        let p = skeleton.posed(pose)
        var start = Stance(pose: pose, pelvis: .zero)
        var g = Goals()
        add(contacts, to: &g, weight: 6)
        let lowest = g.touching.map { p.heads[$0.bone].y + p.axes[$0.bone].act($0.at).y - $0.height }
        start.pelvis.y = lowest.isEmpty ? -(p.heads.map(\.y).min() ?? 0) : -lowest.reduce(0, +) / Double(lowest.count)
        g.stiffness = 0.12
        g.pelvis = 0
        g.turning = 0.6
        g.balance = contacts.contains { if case .back = $0 { true } else { false } } ? 0 : 3
        var s = solve(start, g, steps: 60)
        s.pelvis.x = 0
        s.pelvis.z = 0
        return s
    }

    /// Handles that stay where they are in space, however the rest of the body moves.
    public struct Locks: Sendable {
        fileprivate var points: [(bone: Int, at: V3, target: V3, weight: V3)] = []
        public init() {}
        public var isEmpty: Bool { points.isEmpty }
    }
    public func locks(_ handles: some Sequence<PoseHandle>, in s: Stance) -> Locks {
        let p = skeleton.posed(s.pose)
        var out = Locks()
        func hold(_ bone: String, _ at: V3, _ weight: Double) { let b = skeleton.boneIndex(bone); out.points.append((b, at, s.pelvis + p.heads[b] + p.axes[b].act(at), V3(repeating: weight))) }
        for h in handles {
            hold(h.bone, h.grip, 6)
            // A second point keeps a hand or a foot from turning on the spot, as far as the wrist or the ankle allows it.
            switch h {
            case .hand(let side): hold("finger3-1.\(side.rawValue)", .zero, 1)
            case .foot(let side): hold("toe3-1.\(side.rawValue)", .zero, 1.5)
            default: break
            }
        }
        return out
    }

    /// Moves one handle towards a place. Contacts and locks hold, the rest of the body follows as far as it needs to. A long way is
    /// taken in parts, so that a quick hand gives the same pose as a slow one.
    public func dragged(_ handle: PoseHandle, to target: V3, from start: Stance, contacts: [Contact], locks: Locks = Locks(), steps: Int = 6) -> Stance {
        let from = place(handle, in: start), n = min(Int((distance(from, target) / 0.05).rounded(.up)), 5)
        guard n > 1 else { return pulled(handle, to: target, from: start, contacts: contacts, locks: locks, steps: steps) }
        return (1...n).reduce(start) { pulled(handle, to: mix(from, target, t: Double($1) / Double(n)), from: $0, contacts: contacts, locks: locks, steps: steps) }
    }

    private func pulled(_ handle: PoseHandle, to target: V3, from start: Stance, contacts: [Contact], locks: Locks, steps: Int) -> Stance {
        var g = Goals()
        let p = skeleton.posed(start.pose)
        func place(_ h: PoseHandle) -> V3 { let b = skeleton.boneIndex(h.bone); return start.pelvis + p.heads[b] + p.axes[b].act(h.grip) }
        g.points.append((skeleton.boneIndex(handle.bone), handle.grip, target, V3(repeating: 1)))
        g.points += locks.points
        var held = contacts
        if case .foot(let s) = handle { held.removeAll { $0 == .foot(s) || $0 == .ball(s) || $0 == .side(s) } }
        if case .hand(let s) = handle { held.removeAll { $0 == .hand(s) } }
        if case .knee(let s) = handle { held.removeAll { $0 == .knee(s) } }
        if handle == .hips { held.removeAll { if case .seat = $0 { true } else { $0 == .back } } }
        // Hips that go down further than the ankles bend lift the heels, so then only the balls of the feet are held firmly.
        if handle == .hips {
            for case .foot(let s) in held { g.touching.append((skeleton.boneIndex("foot.\(s.rawValue)"), rest.volumes.soles[s]!.heel, 0, 0.25)) }
            held = held.map { if case .foot(let s) = $0 { .ball(s) } else { $0 } }
        }
        add(held, to: &g, weight: 2.5)
        // Feet that stand do not slide.
        for c in held {
            switch c {
            case .foot(let s), .ball(let s):
                let b = skeleton.boneIndex("foot.\(s.rawValue)"), at = rest.volumes.soles[s]!.inner
                g.points.append((b, at, start.pelvis + p.heads[b] + p.axes[b].act(at), V3(2, 0, 2)))
            case .hand(let s): g.points.append((skeleton.boneIndex("wrist.\(s.rawValue)"), .zero, place(.hand(s)), V3(1, 0, 1)))
            default: break
            }
        }
        g.stiffness = 0.05
        switch handle {
        case .hand, .elbow, .head: g.pelvis = 0.9; g.turning = 0.9
        case .foot, .knee: g.pelvis = 1.2; g.turning = 0.9
        case .chest: g.pelvis = 0.5; g.turning = 0.5
        case .hips: g.pelvis = 0; g.turning = 0.4
        }
        let next = solve(loosened(start, handle, to: target, from: p), g, steps: steps)
        // A step that would leave limbs inside each other is not taken.
        return depth(next.pose) <= max(0.012, depth(start.pose) + 1e-4) ? next : start
    }

    /// A straight limb cannot begin to fold by itself: pulled along its own length, bending it a little changes nothing
    /// yet. So when a limb has to become shorter, it starts from a slight bend.
    private func loosened(_ s: Stance, _ handle: PoseHandle, to target: V3, from p: Skeleton.Posed) -> Stance {
        var s = s
        func head(_ bone: String) -> V3 { s.pelvis + p.heads[skeleton.boneIndex(bone)] }
        func fold(_ part: Joint.Part, _ side: Side, with others: [(Joint.Part, Double)] = []) {
            guard s.pose[part, side].bend < 8 else { return }
            s.pose[part, side].bend = 8
            for (o, by) in others { s.pose[o, side].bend += by }
        }
        switch handle {
        case .hand(let side):
            let shoulder = head("upperarm01.\(side.rawValue)")
            if distance(target, shoulder) < distance(place(handle, in: s), shoulder) - 0.001 { fold(.elbow, side) }
        case .foot(let side):
            let hip = head("upperleg01.\(side.rawValue)")
            if distance(target, hip) < distance(place(handle, in: s), hip) - 0.001 { fold(.knee, side, with: [(.hip, 4)]) }
        case .hips, .chest, .head:
            if target.y < place(handle, in: s).y - 0.001 { for side in Side.allCases { fold(.knee, side, with: [(.hip, 4)]) } }
        default: break
        }
        return s
    }

    /// The deepest place where the body passes into itself, in metres.
    public func depth(_ pose: Pose) -> Double { rest.volumes.overlaps(skeleton.posed(pose)).max() ?? 0 }
    public func place(_ h: PoseHandle, in s: Stance) -> V3 { let g = skeleton.segment(h.bone, in: skeleton.posed(s.pose)); return s.pelvis + g.point(h.grip) }

    /// What touches the ground, or a seat of this height, in a stance: found from where the body is, so a figure that was
    /// dragged by hand keeps standing on what it stands on now.
    public func contacts(in s: Stance, seat: Double? = nil) -> [Contact] {
        let p = skeleton.posed(s.pose), v = rest.volumes, near = 0.02
        func height(_ bone: String, _ at: V3 = .zero) -> Double { let b = skeleton.boneIndex(bone); return (s.pelvis + p.heads[b] + p.axes[b].act(at)).y }
        var out: [Contact] = []
        let hips = Side.allCases.map { height("upperleg01.\($0.rawValue)") - v.seat }
        if let seat, hips.allSatisfy({ abs($0 - seat) < 0.03 }) { out.append(.seat(height: seat)) } else if hips.allSatisfy({ abs($0) < 0.03 }) { out.append(.seat(height: 0)) }
        for side in Side.allCases {
            let n = "." + side.rawValue, sole = v.soles[side]!
            let ball = max(abs(height("foot" + n, sole.inner)), abs(height("foot" + n, sole.outer))) < near
            if ball { out.append(abs(height("foot" + n, sole.heel)) < near ? .foot(side) : .ball(side)) }
            else if abs(height("foot" + n, V3(side.sign * 0.03, -0.02, 0.02)) - 0.042) < near { out.append(.side(side)) }
            else if abs(height("lowerleg01" + n) - 0.052) < near { out.append(.knee(side)) }
            if abs(height("wrist" + n) - 0.03) < near, abs(height("finger3-1" + n) - 0.018) < near { out.append(.hand(side)) }
        }
        if abs(height("spine01", V3(0, -0.06, 0)) - v.back) < 0.03 { out.append(.back) }
        if abs(height("head", V3(0, 0.08, 0)) - v.skull) < 0.03 { out.append(.head) }
        return out
    }

    // MARK: Balance

    public struct Balance: Sendable {
        /// Centre of mass, above the ground.
        public var centre: V3
        /// Outline of everything that carries weight, on the ground, as (x, z). Counter-clockwise in that plane.
        public var support: [V2]
        /// How far the centre lies inside the outline, in metres. Negative when the figure would fall.
        public var margin: Double
        public var isBalanced: Bool { margin >= 0 }
    }

    /// Whether a figure would stay up.
    public func balance(_ s: Stance, contacts: [Contact] = [], vertices: [F3]? = nil) -> Balance {
        let p = skeleton.posed(s.pose), c = rest.volumes.centreOfMass(p) + s.pelvis
        let skin = vertices ?? skeleton.model.skin(rest.vertices, p.moves)
        let placed: [V3] = skin.map { $0.double + s.pelvis }
        var under: [V2] = placed.filter { $0.y < 0.018 }.map { V2($0.x, $0.z) }
        for case .seat(let h) in contacts where h > 0.05 {
            for q in placed where abs(q.y - h) < 0.02 && abs(q.x - s.pelvis.x) < 0.25 && abs(q.z - s.pelvis.z) < 0.2 { under.append(V2(q.x, q.z)) }
        }
        let hull = Self.hull(under)
        var margin = -Double.infinity
        if hull.count > 2 {
            margin = .infinity
            for i in hull.indices {
                let a = hull[i], b = hull[(i + 1) % hull.count]
                margin = min(margin, cross2(b - a, V2(c.x, c.z) - a) / max(distance(a, b), 1e-9))
            }
        }
        return Balance(centre: c, support: hull, margin: margin)
    }

    static func hull(_ points: [V2]) -> [V2] {
        let p = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        guard p.count > 2 else { return p }
        func half(_ q: [V2]) -> [V2] {
            var h: [V2] = []
            for x in q {
                while h.count > 1, cross2(h[h.count - 1] - h[h.count - 2], x - h[h.count - 1]) <= 0 { h.removeLast() }
                h.append(x)
            }
            return h.dropLast()
        }
        return half(p) + half(p.reversed())
    }
}
