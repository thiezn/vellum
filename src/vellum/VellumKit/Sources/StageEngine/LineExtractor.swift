import Foundation
import Geometry
import SceneCore
import simd

/// A run of a line in the picture, cut where it passes behind something.
public struct TracedLine: Sendable {
    public enum Kind: Sendable { case contour, crease, slice, intersection, terminator, castShadow }
    public var kind: Kind
    public var formID: Int
    public var isVisible: Bool
    public var points: [V2]
    /// Mean distance along the viewing direction.
    public var depth: Double
    /// Mean surface normal along the line.
    public var normal: V3
}

/// Finds the lines of a scene from its geometry: outlines, hard edges, slices and intersections.
public struct LineExtractor: Sendable {
    /// A point on a curve in space, with the normal of the side that faces the eye.
    struct Sample { var position: V3; var normal: V3; var isFacing: Bool }

    /// Names a crossing on a mesh edge, so that neighbouring triangles agree on it. Includes the normal, so that
    /// lines stop at hard edges instead of blending the two sides.
    private struct Place: Hashable {
        var position: SIMD3<Int64>
        var normal: SIMD3<Int64>
        init(_ p: V3, _ n: V3) {
            position = SIMD3<Int64>((p * 2e6).rounded(.toNearestOrAwayFromZero))
            normal = SIMD3<Int64>((n * 500).rounded(.toNearestOrAwayFromZero))
        }
    }

    let scene: ResolvedScene
    let topologies: [MeshTopology?]
    private let standsOnSkin: Bool
    /// Spacing of visibility tests, in plate heights.
    let spacing = 0.004

    public init(_ scene: ResolvedScene) {
        self.scene = scene
        standsOnSkin = scene.spec.forms.contains { switch $0.shape { case .figure, .mass, .blendedFigure: true; default: false } }
        topologies = scene.forms.map { $0.id == ResolvedScene.groundID ? nil : MeshTopology($0.mesh) }
    }

    private var eye: Projector { scene.projector }

    // MARK: Outlines and hard edges

    public func outlines() -> [TracedLine] {
        scene.forms.indices.flatMap { i in topologies[i].map { contours(i, $0) + creases(i, $0) } ?? [] }
    }

    /// The edges of the shadows, plotted as by hand: the outline of each form as the light sees it, carried along the
    /// light rays to the surface behind. Exact for the middle of the lamp or sun.
    public func shadowEdges(of light: ResolvedLight) -> [TracedLine] {
        let toLight: (V3) -> V3 = { p in light.isSun ? light.place : normalize(light.place - p) }
        func isLit(_ p: V3, _ n: V3) -> Bool {
            let start = p + n * scene.lift
            return !scene.bvh.isBlocked(origin: start.float, direction: toLight(start).float, maxDistance: light.isSun ? 1000 : Float(max(distance(start, light.place) - light.radius, 1e-4)))
        }
        var out: [TracedLine] = []
        for i in scene.forms.indices {
            guard let topology = topologies[i] else { continue }
            let turns = contourCurves(i, toLight), corners = creaseCurves(i, topology, toLight).filter { $0.kind == .contour }.map(\.samples)
            for (curve, isSmooth) in turns.map({ ($0, true) }) + corners.map({ ($0, false) }) {
                // Fine enough steps that the plotted edge stays smooth on a distant surface.
                var samples: [Sample] = []
                for (a, b) in zip(curve, curve.dropFirst()) {
                    let n = max(1, Int((distance(a.position, b.position) / (0.005 * scene.extent.clamped(0.05, 2))).rounded(.up)))
                    for k in (samples.isEmpty ? 0 : 1)...min(n, 400) {
                        let t = Double(k) / Double(min(n, 400))
                        samples.append(Sample(position: mix(a.position, b.position, t: t), normal: normalize(mix(a.normal, b.normal, t: t)), isFacing: true))
                    }
                }
                var turn: [Sample] = [], cast: [Sample] = [], receiver = -1
                func flushTurn() {
                    if turn.count > 2 {
                        let seen = turn.map { Sample(position: $0.position, normal: $0.normal, isFacing: dot($0.normal, eye.toEye(from: $0.position)) > 0) }
                        out += trace(seen, kind: .terminator, form: i, smooth: true)
                    }
                    turn = []
                }
                func flushCast() {
                    if cast.count > 2 { out += trace(cast, kind: .castShadow, form: receiver, smooth: false) }
                    cast = []
                }
                for s in samples {
                    guard isLit(s.position, s.normal) else { flushTurn(); flushCast(); continue }
                    if isSmooth { turn.append(s) }
                    let start = s.position + s.normal * scene.lift, away = -toLight(s.position)
                    guard let hit = scene.bvh.closestHit(origin: start.float, direction: away.float, maxDistance: 60) else { flushCast(); continue }
                    let form = Int(scene.formOfTriangle[hit.triangle]), q = start + away * Double(hit.distance)
                    var n = scene.normal(at: hit).double
                    if dot(n, away) > 0 { n = -n }
                    if form != receiver || (cast.last.map { distance($0.position, q) > 0.06 * scene.extent.clamped(0.05, 2) || dot($0.normal, n) < 0.7 } ?? false) { flushCast() }
                    receiver = form
                    cast.append(Sample(position: q, normal: n, isFacing: dot(n, eye.toEye(from: q)) > 0))
                }
                flushTurn()
                flushCast()
            }
        }
        return out
    }

    /// Where a smooth surface turns away from the eye: the zero crossing of normal · view, interpolated inside each triangle.
    private func contours(_ form: Int, _ topology: MeshTopology) -> [TracedLine] {
        contourCurves(form, eye.toEye).flatMap { trace($0, kind: .contour, form: form, smooth: true) }
    }

    private func contourCurves(_ form: Int, _ toViewer: (V3) -> V3) -> [[Sample]] {
        let mesh = scene.forms[form].mesh
        let facing = mesh.positions.indices.map { dot(mesh.normals[$0].double, toViewer(mesh.positions[$0].double)) }
        // Name each crossing by the pair of mesh positions, so that neighbouring triangles agree exactly.
        var crossings: [Sample] = [], byPlace: [Place: Int] = [:], segments: [SIMD2<Int>] = []
        for t in 0..<mesh.triangleCount {
            let v = (0..<3).map { Int(mesh.indices[3 * t + $0]) }
            var ends: [Int] = []
            for k in 0..<3 {
                let i = v[k], j = v[(k + 1) % 3]
                guard (facing[i] > 0) != (facing[j] > 0) else { continue }
                let s = facing[i] / (facing[i] - facing[j])
                let p = mix(mesh.positions[i].double, mesh.positions[j].double, t: s)
                let n = normalize(mix(mesh.normals[i].double, mesh.normals[j].double, t: s))
                let key = Place(p, n)
                if let c = byPlace[key] { ends.append(c) } else {
                    byPlace[key] = crossings.count
                    ends.append(crossings.count)
                    crossings.append(Sample(position: p, normal: n, isFacing: true))
                }
            }
            if ends.count == 2 && ends[0] != ends[1] { segments.append(SIMD2(ends[0], ends[1])) }
        }
        return join(segments, count: crossings.count).map { run in run.map { crossings[$0] } }
    }

    private func creases(_ form: Int, _ topology: MeshTopology) -> [TracedLine] {
        creaseCurves(form, topology, eye.toEye).flatMap { trace($0.samples, kind: $0.kind, form: form, smooth: false) }
    }

    private func creaseCurves(_ form: Int, _ topology: MeshTopology, _ toViewer: (V3) -> V3) -> [(kind: TracedLine.Kind, samples: [Sample])] {
        let mesh = scene.forms[form].mesh
        func faceNormal(_ t: Int) -> V3 {
            let a = mesh.positions[Int(mesh.indices[3 * t])], b = mesh.positions[Int(mesh.indices[3 * t + 1])], c = mesh.positions[Int(mesh.indices[3 * t + 2])]
            return normalize(cross(b - a, c - a)).double
        }
        var out: [(kind: TracedLine.Kind, samples: [Sample])] = []
        for (run, edges) in zip(topology.creases, topology.creaseEdges) {
            // Split a run where it changes between outline, inner edge and back edge.
            var current: [Sample] = [], currentKind: TracedLine.Kind?
            func flush() {
                if let k = currentKind, current.count > 1 { out.append((k, current)) }
                current = []
            }
            for (i, e) in edges.enumerated() {
                let edge = topology.edges[e]
                let a = topology.points[run[i]].double, b = topology.points[run[i + 1]].double
                let view = toViewer((a + b) / 2)
                let left = faceNormal(edge.left), right = edge.right >= 0 ? faceNormal(edge.right) : left
                let l = dot(left, view) > 0, r = edge.right >= 0 ? dot(right, view) > 0 : l
                let kind: TracedLine.Kind = l != r || edge.right < 0 ? .contour : .crease
                let normal = l && r ? normalize(left + right) : l ? left : right
                if kind != currentKind || (current.last.map { $0.isFacing != (l || r) } ?? false) {
                    flush()
                    currentKind = kind
                }
                if current.isEmpty { current.append(Sample(position: a, normal: normal, isFacing: l || r)) }
                current.append(Sample(position: b, normal: normal, isFacing: l || r))
            }
            flush()
        }
        return out
    }

    // MARK: Slices and intersections

    /// The outline of a form where a plane cuts through it. World space.
    public func slice(formID: Int, normal: V3, through point: V3) -> [TracedLine] {
        guard let form = scene.forms.firstIndex(where: { $0.id == formID }) else { return [] }
        let mesh = scene.forms[form].mesh
        let n = normalize(normal), side = mesh.positions.map { dot($0.double - point, n) }
        var crossings: [Sample] = [], byPlace: [Place: Int] = [:], segments: [SIMD2<Int>] = []
        for t in 0..<mesh.triangleCount {
            let v = (0..<3).map { Int(mesh.indices[3 * t + $0]) }
            var ends: [Int] = []
            for k in 0..<3 {
                let i = v[k], j = v[(k + 1) % 3]
                guard (side[i] > 0) != (side[j] > 0) else { continue }
                let s = side[i] / (side[i] - side[j])
                let p = mix(mesh.positions[i].double, mesh.positions[j].double, t: s)
                let normal = normalize(mix(mesh.normals[i].double, mesh.normals[j].double, t: s))
                let key = Place(p, normal)
                if let c = byPlace[key] { ends.append(c) } else {
                    byPlace[key] = crossings.count
                    ends.append(crossings.count)
                    crossings.append(Sample(position: p, normal: normal, isFacing: dot(normal, eye.toEye(from: p)) > 0))
                }
            }
            if ends.count == 2 && ends[0] != ends[1] { segments.append(SIMD2(ends[0], ends[1])) }
        }
        return join(segments, count: crossings.count).flatMap { trace($0.map { crossings[$0] }, kind: .slice, form: form, smooth: false) }
    }

    /// A line that lies on a form's skin, given as places and normals in world space.
    public func surface(_ points: [(position: V3, normal: V3)], formID: Int) -> [TracedLine] {
        guard points.count > 1, let form = scene.forms.firstIndex(where: { $0.id == formID }) else { return [] }
        return trace(points.map { p in Sample(position: p.position, normal: p.normal, isFacing: dot(normalize(p.normal), eye.toEye(from: p.position)) > 0.06) }, kind: .crease, form: form, smooth: true)
    }

    /// Whether the eye can see a place on a form's skin.
    public func isSeen(_ p: V3, normal: V3) -> Bool {
        dot(normalize(normal), eye.toEye(from: p)) > 0.1 && !isHidden(Sample(position: p, normal: normal, isFacing: true))
    }

    /// Curves where forms run into each other.
    public func intersections() -> [TracedLine] {
        var out: [TracedLine] = []
        let solid = scene.forms.indices.filter { scene.forms[$0].id != ResolvedScene.groundID }
        for (k, i) in solid.enumerated() {
            for j in solid[(k + 1)...] {
                // Cloth lies on what it covers and never runs into it.
                if [i, j].contains(where: { if case .cloth = scene.forms[$0].spec?.shape { true } else { false } }) { continue }
                let a = scene.forms[i].mesh, b = scene.forms[j].mesh
                let ba = a.bounds, bb = b.bounds
                let lo = simd_max(ba.min, bb.min), hi = simd_min(ba.max, bb.max)
                guard (hi - lo).min() > 1e-4 else { continue }
                let segments = Self.crossings(a, b, lo, hi)
                for chain in chainLoops(segments, tolerance: 2e-5) where chain.count > 2 {
                    let samples = chain.map { p in
                        // The curve lies in a crease between the two surfaces, so lift it straight towards the eye.
                        let v = eye.toEye(from: p.double)
                        return Sample(position: p.double, normal: v, isFacing: true)
                    }
                    let closed = distance(chain[0], chain[chain.count - 1]) < 0.05 * (hi - lo).max() && chain.count > 8
                    out += trace(closed ? samples + [samples[0]] : samples, kind: .intersection, form: i, smooth: true)
                }
            }
        }
        return out
    }

    private static func crossings(_ a: Mesh, _ b: Mesh, _ lo: F3, _ hi: F3) -> [(F3, F3)] {
        func corners(_ m: Mesh, _ t: Int) -> (F3, F3, F3) {
            (m.positions[Int(m.indices[3 * t])], m.positions[Int(m.indices[3 * t + 1])], m.positions[Int(m.indices[3 * t + 2])])
        }
        func overlaps(_ c: (F3, F3, F3), _ lo: F3, _ hi: F3) -> Bool {
            let l = simd_min(c.0, simd_min(c.1, c.2)), h = simd_max(c.0, simd_max(c.1, c.2))
            return !any(l .> hi) && !any(h .< lo)
        }
        let ta = (0..<a.triangleCount).map { corners(a, $0) }.filter { overlaps($0, lo, hi) }
        let tb = (0..<b.triangleCount).map { corners(b, $0) }.filter { overlaps($0, lo, hi) }
        // The points where the edges of one triangle pass through the other are the ends of the shared segment.
        func pierce(_ p: F3, _ q: F3, _ t: (F3, F3, F3)) -> F3? {
            let e1 = t.1 - t.0, e2 = t.2 - t.0, d = q - p, h = cross(d, e2), det = dot(e1, h)
            guard abs(det) > 1e-14 else { return nil }
            let s = p - t.0, u = dot(s, h) / det, w = cross(s, e1), v = dot(d, w) / det, r = dot(e2, w) / det
            return u >= 0 && v >= 0 && u + v <= 1 && r >= 0 && r <= 1 ? p + d * r : nil
        }
        var out: [(F3, F3)] = []
        for x in ta {
            let l = simd_min(x.0, simd_min(x.1, x.2)), h = simd_max(x.0, simd_max(x.1, x.2))
            for y in tb where overlaps(y, l, h) {
                let ends = [pierce(x.0, x.1, y), pierce(x.1, x.2, y), pierce(x.2, x.0, y), pierce(y.0, y.1, x), pierce(y.1, y.2, x), pierce(y.2, y.0, x)].compactMap { $0 }
                guard let first = ends.first, let last = ends.max(by: { distance($0, first) < distance($1, first) }), distance(first, last) > 1e-6 else { continue }
                out.append((first, last))
            }
        }
        return out
    }

    // MARK: From curves in space to lines in the picture

    /// Joins index pairs into runs. Closed runs repeat their first index.
    private func join(_ segments: [SIMD2<Int>], count: Int) -> [[Int]] {
        var at = [[Int]](repeating: [], count: count)
        for (i, s) in segments.enumerated() { at[s.x].append(i); at[s.y].append(i) }
        var used = [Bool](repeating: false, count: segments.count), out: [[Int]] = []
        // Start at loose ends first so that open runs come out whole.
        let order = segments.indices.filter { at[segments[$0].x].count == 1 || at[segments[$0].y].count == 1 } + Array(segments.indices)
        for start in order where !used[start] {
            used[start] = true
            var chain = [segments[start].x, segments[start].y]
            for _ in 0..<2 {
                while chain.count < 3 || chain.first != chain.last, let next = at[chain[chain.count - 1]].first(where: { !used[$0] }) {
                    used[next] = true
                    let s = segments[next]
                    chain.append(s.x == chain[chain.count - 1] ? s.y : s.x)
                }
                chain.reverse()
            }
            out.append(chain)
        }
        return out
    }

    /// Samples a curve evenly in the picture, tests each sample against the scene and cuts it into seen and hidden runs.
    private func trace(_ curve: [Sample], kind: TracedLine.Kind, form: Int, smooth: Bool) -> [TracedLine] {
        var samples: [(plate: V2, space: Sample)] = []
        for (a, b) in zip(curve, curve.dropFirst()) {
            guard let (pa, pb) = eye.project(a.position, b.position) else { continue }
            let n = max(1, Int((distance(pa, pb) / spacing).rounded(.up)))
            guard n < 5000 else { continue }
            for k in (samples.isEmpty ? 0 : 1)...n {
                let t = Double(k) / Double(n)
                let p = mix(a.position, b.position, t: t)
                guard let q = eye.project(p) else { continue }
                samples.append((q, Sample(position: p, normal: a.normal * (1 - t) + b.normal * t, isFacing: t < 0.5 ? a.isFacing : b.isFacing)))
            }
        }
        guard samples.count > 1 else { return [] }

        var visible = samples.map { s in s.space.isFacing && !isHidden(s.space) }
        // Remove flicker: runs too short to be drawn on purpose take the state of their surroundings.
        removeShortRuns(&visible, samples.map(\.plate), shorterThan: 0.012, setting: true)
        removeShortRuns(&visible, samples.map(\.plate), shorterThan: 0.012, setting: false)

        let closed = distance(samples[0].plate, samples[samples.count - 1].plate) < 1e-6 && samples.count > 8
        if closed, visible.first == visible.last, let cut = visible.indices.first(where: { visible[$0] != visible[0] }) {
            // Start a closed curve at a change so that no run is split by the arbitrary starting point.
            samples = Array(samples[cut...] + samples[1...cut])
            visible = Array(visible[cut...] + visible[1...cut])
        }
        // Prepared meshes have coarse facets that would show as a wobble.
        let isScanned = if case .prop(let k) = scene.forms[form].spec?.shape { k.assetName != nil } else { false }
        var out: [TracedLine] = [], start = 0
        for i in 1...visible.count where i == visible.count || visible[i] != visible[start] {
            let run = samples[max(start - 1, 0)..<i]
            var points = run.map(\.plate)
            // A visible speck is a numerical leftover, not a line.
            if points.pathLength > (visible[start] ? 0.012 : 0.004) {
                points = points.resampled(spacing: 0.006)
                if smooth { points = points.smoothed(passes: isScanned ? 14 : 3, closed: closed && run.count == samples.count) }
                let depth = run.reduce(0) { $0 + eye.depth($1.space.position) } / Double(run.count)
                let normal = run.reduce(V3.zero) { $0 + $1.space.normal }
                out.append(TracedLine(kind: kind, formID: scene.forms[form].id, isVisible: visible[start], points: points, depth: depth, normal: length(normal) > 1e-9 ? normalize(normal) : .yAxis))
            }
            start = i
        }
        return out
    }

    private func isHidden(_ s: Sample) -> Bool {
        let scale = eye.worldHeight(atDepth: max(eye.depth(s.position), 0.1))
        let view = eye.toEye(from: s.position)
        // Lift the point off its own surface by a fraction of a line width.
        var p = s.position + (normalize(s.normal) * 0.0016 + view * 0.0008) * scale
        // The edge on which a form stands is not hidden by the ground it touches.
        if scene.spec.environment.hasGround, s.position.y > -1e-4 { p.y = max(p.y, 0.0002 * scale) }
        let reach = eye.isOrthographic ? 60 : distance(p, eye.origin)
        let direction = (eye.isOrthographic ? view : normalize(eye.origin - p)).float
        // Skin gives way where it rests, so a body may dip into the ground a little. Its outline is drawn all the same.
        if standsOnSkin, s.position.y > -0.06, s.position.y < 0.01, let ground = scene.forms.firstIndex(where: { $0.id == ResolvedScene.groundID }) {
            return scene.bvh.isBlocked(origin: p.float, direction: direction, maxDistance: Float(reach)) { Int(scene.formOfTriangle[$0]) == ground }
        }
        return scene.bvh.isBlocked(origin: p.float, direction: direction, maxDistance: Float(reach))
    }

    private func removeShortRuns(_ flags: inout [Bool], _ points: [V2], shorterThan limit: Double, setting value: Bool) {
        var start = 0
        for i in 1...flags.count where i == flags.count || flags[i] != flags[start] {
            if flags[start] != value && start > 0 && i < flags.count && Array(points[start..<i]).pathLength < limit {
                for k in start..<i { flags[k] = value }
            } else { start = i }
        }
    }
}
