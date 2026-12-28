import Foundation
import Geometry
import Metal
import SceneCore
import simd

/// Lets a cloth fall on the GPU until it rests.
public final class ClothSolver {
    private struct Frame { var step: SIMD4<Float>, field: SIMD4<Float>, size: SIMD4<Int32>, gap: SIMD4<Float>, grid: SIMD4<Int32> }
    private struct Link { var ends: SIMD4<Int32>, rest: SIMD4<Float> }

    public struct Result: Sendable {
        public var points: [V3]
        /// Seconds of falling.
        public var seconds: Double
        /// Fastest and typical speed at the end, in metres per second.
        public var topSpeed: Double, speed: Double
        /// Mean stretch of the threads: 0.01 is one percent.
        public var stretch: Double
        /// Deepest place inside a body, in metres.
        public var depth: Double
    }

    private let device: any MTLDevice, queue: any MTLCommandQueue
    private let move, link, apart, copy, touch: any MTLComputePipelineState

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw RendererError.noDevice }
        let library = try device.makeDefaultLibrary(bundle: .module)
        func pipeline(_ name: String) throws -> any MTLComputePipelineState {
            guard let f = library.makeFunction(name: name) else { throw RendererError.noDevice }
            return try device.makeComputePipelineState(function: f)
        }
        (self.device, self.queue) = (device, queue)
        move = try pipeline("clothMove")
        link = try pipeline("clothLink")
        apart = try pipeline("clothApart")
        copy = try pipeline("clothCopy")
        touch = try pipeline("clothTouch")
    }

    private func buffer<T: BitwiseCopyable>(_ v: [T]) throws -> any MTLBuffer {
        guard let b = v.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 16), options: .storageModeShared) }) else { throw RendererError.noMemory }
        return b
    }

    /// Links between neighbours in groups that share no ends, so that a group can be solved at once.
    private static func links(_ d: Draping, _ mass: Double) -> [[Link]] {
        let (c, r) = (d.columns, d.rows)
        var groups: [[Link]] = []
        func add(_ dx: Int, _ dy: Int, _ softness: Double, _ parity: (Int, Int) -> Int, _ count: Int) {
            var made = [[Link]](repeating: [], count: count)
            for y in 0..<r where y + dy < r { for x in 0..<c {
                let u = x + dx
                guard d.isTube || (u >= 0 && u < c) else { continue }
                let i = y * c + x, j = (y + dy) * c + (u + c) % c, rest = distance(d.pattern[i], d.pattern[j])
                made[parity(x, y)].append(Link(ends: SIMD4(Int32(i), Int32(j), 0, 0), rest: SIMD4(Float(rest), Float(softness), 0, 0)))
            } }
            groups += made.filter { !$0.isEmpty }
        }
        // The number of columns of a tube is even, so that two colours go around.
        let bend = 1 / d.fabric.stiffness
        add(1, 0, 0, { x, _ in x % 2 }, 2)
        add(0, 1, 0, { _, y in y % 2 }, 2)
        add(1, 1, 0.004, { _, y in y % 2 }, 2)
        add(-1, 1, 0.004, { _, y in y % 2 }, 2)
        add(2, 0, bend, { x, _ in x / 2 % 2 }, 2)
        add(0, 2, bend, { _, y in y / 2 % 2 }, 2)
        return groups
    }

    /// One frame of the film, in small steps. Takes a few milliseconds.
    private func runs(_ f: inout Frame, _ substeps: Int, _ n: Int, _ place: any MTLBuffer, _ before: any MTLBuffer, _ speed: any MTLBuffer, _ spare: any MTLBuffer, _ start: any MTLBuffer, _ order: any MTLBuffer, _ field: any MTLBuffer, _ groups: [(any MTLBuffer, Int)]) throws {
        guard let commands = queue.makeCommandBuffer(), let e = commands.makeComputeCommandEncoder() else { throw RendererError.noMemory }
        func run(_ pipe: any MTLComputePipelineState, _ count: Int, _ buffers: [any MTLBuffer], frameAt: Int?) {
            e.setComputePipelineState(pipe)
            for (k, b) in buffers.enumerated() { e.setBuffer(b, offset: 0, index: frameAt.map { k >= $0 ? k + 1 : k } ?? k) }
            if let frameAt { e.setBytes(&f, length: MemoryLayout<Frame>.stride, index: frameAt) }
            e.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(pipe.maxTotalThreadsPerThreadgroup, 256), height: 1, depth: 1))
        }
        for k in 0..<substeps {
            run(move, n, [place, before, speed], frameAt: 3)
            for g in groups { run(link, g.1, [place, g.0], frameAt: 2) }
            if k % 2 == 1 {
                run(apart, n, [place, spare, start, order], frameAt: 2)
                run(copy, n, [spare, place], frameAt: nil)
            }
            run(touch, n, [place, before, speed, field], frameAt: 3)
        }
        e.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
    }

    /// `progress` runs from 0 to 1. Stops early when the cloth rests or the task is cancelled.
    @concurrent public func settle(_ d: Draping, longest: Double = 7, progress: @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let n = d.start.count, substeps = 14, dt = 1 / 60.0 / Double(substeps)
        var total = 0.0
        for y in 0..<(d.rows - 1) { let i = y * d.columns; total += distance(d.pattern[i], d.pattern[i + d.columns]) }
        let across = distance(d.pattern[(d.rows - 1) * d.columns], d.pattern[(d.rows - 1) * d.columns + 1]), down = total / Double(d.rows - 1), thread = min(across, down)
        let mass = d.fabric.weight * across * down, layer = min(max(d.fabric.thickness * 1.6, 0.007), thread * 0.95), off = d.fabric.thickness / 2 + (d.style == .cover ? max(thread * 0.65, 0.003) : 0.003)

        // Between two threads the cloth is straight and would cut through the edge of a box, so over solids it keeps that much distance.
        // Everything within reach of the cloth.
        let lo = d.start.reduce(d.start[0]) { simd_min($0, $1) } - V3(0.25, 0, 0.25), hi = d.start.reduce(d.start[0]) { simd_max($0, $1) } + V3(0.25, 0.1, 0.25)
        let floor = min(lo.y - total * 1.3, d.obstacles.flatMap { [$0.bounds.min] }.map { Double($0.y) }.min() ?? 0), box = (V3(lo.x, floor - 0.05, lo.z), hi), volume = (box.1 - box.0).x * (box.1 - box.0).y * (box.1 - box.0).z
        let field = DistanceField(d.obstacles, from: box.0, to: box.1, cell: max(pow(volume / 2_600_000, 1 / 3.0), 0.005))
        let held = Set(d.pins.map(\.index)), stuck = d.start.indices.count { !held.contains($0) && field(d.start[$0]) < 0 }
        guard stuck < n / 250 + 1 else { throw Draping.Problem.blocked }

        let first = d.start.enumerated().map { i, p in SIMD4<Float>(p.float, held.contains(i) ? 0 : Float(1 / mass)) }
        let place = try buffer(first), before = try buffer(first), spare = try buffer(first), speed = try buffer([SIMD4<Float>](repeating: .zero, count: n)), fieldBuffer = try buffer(field.values)
        let groups = try Self.links(d, mass).map { (try buffer($0), $0.count) }
        let tableSize = 16_411, start = try buffer([UInt32](repeating: 0, count: tableSize + 1)), order = try buffer([UInt32](repeating: 0, count: n))
        nonisolated(unsafe) let p = place.contents().bindMemory(to: SIMD4<Float>.self, capacity: n), v = speed.contents().bindMemory(to: SIMD4<Float>.self, capacity: n)
        let s = start.contents().bindMemory(to: UInt32.self, capacity: tableSize + 1), o = order.contents().bindMemory(to: UInt32.self, capacity: n)
        let cell = Float(max(layer * 1.25, 0.008)), frames = Int(longest * 60)
        var frame = 0, top = Float(0), mean = Float(0), quiet = 0, slot = [Int](repeating: 0, count: n)

        while frame < frames {
            try Task.checkCancellation()
            // Held places travel to where they belong in the first second.
            let t = min(Double(frame) / 50, 1), eased = t * t * (3 - 2 * t)
            for q in d.pins { p[q.index] = SIMD4((q.from + (q.to - q.from) * eased).float, 0) }
            // Lists the places by cell.
            for i in 0...tableSize { s[i] = 0 }
            for i in 0..<n {
                let c = SIMD3<Int32>((p[i].x / cell).rounded(.down).int, (p[i].y / cell).rounded(.down).int, (p[i].z / cell).rounded(.down).int)
                let h = (UInt32(bitPattern: c.x &* 73_856_093) ^ UInt32(bitPattern: c.y &* 19_349_663) ^ UInt32(bitPattern: c.z &* 83_492_791)) % UInt32(tableSize)
                slot[i] = Int(h)
                s[Int(h) + 1] += 1
            }
            for i in 0..<tableSize { s[i + 1] += s[i] }
            var next = (0..<tableSize).map { Int(s[$0]) }
            for i in 0..<n { o[next[slot[i]]] = UInt32(i); next[slot[i]] += 1 }

            // Air slows the cloth a little at first and more later, so that it comes to rest.
            let drag = frame < 120 ? 1.0 : 1.0 + Double(frame - 120) / 60 * 2.2
            // In the last seconds a bundle of layers may only creep, so that it comes to rest instead of trembling.
            let limit = frame < 200 ? 5.0 : max(5 * exp(-Double(frame - 200) / 40), 0.05)
            var f = Frame(step: SIMD4(Float(dt), Float(exp(-drag * dt)), 0.45, 9.81), field: SIMD4(field.origin, field.cell), size: SIMD4(field.size, d.hasGround ? 1 : 0),
                          gap: SIMD4(Float(off), Float(layer), cell, Float(limit)), grid: SIMD4(Int32(d.columns), Int32(d.rows), d.isTube ? 1 : 0, Int32(tableSize)))
            try runs(&f, substeps, n, place, before, speed, spare, start, order, fieldBuffer, groups)
            frame += 1
            if frame % 10 == 0 {
                (top, mean) = (0, 0)
                for i in 0..<n { let l = length(v[i]); top = max(top, l); mean += l / Float(n) }
                guard top.isFinite else { throw RendererError.noMemory }
                quiet = mean < 0.004 && top < 0.08 ? quiet + 1 : 0
                progress(Double(frame) / Double(frames))
                if quiet > 1, frame > 90 { break }
            }
        }
        let points = (0..<n).map { V3(Double(p[$0].x), Double(p[$0].y), Double(p[$0].z)) }
        var stretch = 0.0, count = 0.0
        for y in 0..<(d.rows - 1) { for x in 0..<(d.columns - 1) { let i = y * d.columns + x; for j in [i + 1, i + d.columns] { stretch += abs(distance(points[i], points[j]) / distance(d.pattern[i], d.pattern[j]) - 1); count += 1 } } }
        let deep = points.indices.filter { !held.contains($0) }.map { -field(points[$0]) }.max() ?? 0
        progress(1)
        return Result(points: points, seconds: Double(frame) / 60, topSpeed: Double(top), speed: Double(mean), stretch: stretch / count, depth: max(deep, 0))
    }
}

private extension Float { var int: Int32 { Int32(clamping: Int(self)) } }
