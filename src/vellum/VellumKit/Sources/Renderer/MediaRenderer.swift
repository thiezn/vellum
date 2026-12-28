import CoreGraphics
import Foundation
import Metal
import Geometry
import SceneCore
import StageEngine
import simd

/// Marks drawn together, in one medium.
public struct DrawingLayer: Hashable, Sendable {
    public var strokes: [Stroke]
    public var opacity: Double
    /// How much of the layer has been drawn, 0 to 1, in drawing order.
    public var progress: Double
    /// Replaces the medium's own colour (linear), for example for construction lines.
    public var tint: V3?

    public init(_ strokes: [Stroke], opacity: Double = 1, progress: Double = 1, tint: V3? = nil) {
        self.strokes = strokes
        self.opacity = opacity
        self.progress = progress
        self.tint = tint
    }
}

/// Draws strokes in a medium on paper.
@MainActor
public final class MediaRenderer {
    public let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let marks: any MTLRenderPipelineState
    private let sheet: any MTLRenderPipelineState
    private let paper: any MTLTexture
    private var cache: [Int: (vertices: any MTLBuffer, indices: any MTLBuffer, count: Int, used: Int)] = [:]
    private var clock = 0

    static let sampleCount = 4
    public static let paperColour = V3(0.945, 0.925, 0.87)

    private struct Vertex {
        var place: SIMD4<Float>
        var mark: SIMD4<Float>
        var time: SIMD4<Float>
    }
    private struct Uniforms {
        var ink: SIMD4<Float>
        var mark: SIMD4<Float>
        var response: SIMD4<Float>
        var view: SIMD4<Float>
        var window: SIMD4<Float>
        var nib: SIMD4<Float>
    }

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw RendererError.noDevice }
        self.device = device
        self.queue = queue
        let library = try device.makeDefaultLibrary(bundle: .module)
        func pipeline(_ vertex: String, _ fragment: String, blends: Bool) throws -> any MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.rasterSampleCount = Self.sampleCount
            let c = d.colorAttachments[0]!
            c.pixelFormat = SceneRenderer.pixelFormat
            c.isBlendingEnabled = blends
            c.sourceRGBBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        marks = try pipeline("markVertex", "markFragment", blends: true)
        sheet = try pipeline("paperVertex", "paperFragment", blends: false)
        paper = try Self.makePaper(device, queue)
    }

    /// Tileable paper tooth: smooth noise at three scales, stretched to the full range.
    private static func makePaper(_ device: any MTLDevice, _ queue: any MTLCommandQueue) throws -> any MTLTexture {
        let n = 256
        var rng = SeededRandom(seed: 77), height = [Double](repeating: 0, count: n * n)
        for (cells, weight) in [(128, 0.45), (64, 0.35), (32, 0.2)] {
            let lattice = (0..<(cells * cells)).map { _ in rng.unit() }
            for y in 0..<n {
                for x in 0..<n {
                    let u = Double(x) * Double(cells) / Double(n), v = Double(y) * Double(cells) / Double(n)
                    let i = Int(u), j = Int(v), fx = u - Double(i), fy = v - Double(j), sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
                    func at(_ a: Int, _ b: Int) -> Double { lattice[(b % cells) * cells + a % cells] }
                    height[y * n + x] += weight * ((at(i, j) * (1 - sx) + at(i + 1, j) * sx) * (1 - sy) + (at(i, j + 1) * (1 - sx) + at(i + 1, j + 1) * sx) * sy)
                }
            }
        }
        // Rank the heights, so that every height is equally common and pressure maps evenly to coverage.
        let order = height.indices.sorted { height[$0] < height[$1] }
        var bytes = [UInt8](repeating: 0, count: n * n)
        for (rank, i) in order.enumerated() { bytes[i] = UInt8(rank * 255 / (n * n - 1)) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: n, height: n, mipmapped: true)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d), let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { throw RendererError.noMemory }
        t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n)
        blit.generateMipmaps(for: t)
        blit.endEncoding()
        commands.commit()
        return t
    }

    private func buffers(for strokes: [Stroke]) throws -> (any MTLBuffer, any MTLBuffer, Int)? {
        clock += 1
        let key = strokes.hashValue
        if var hit = cache[key] {
            hit.used = clock
            cache[key] = hit
            return (hit.vertices, hit.indices, hit.count)
        }
        var vertices: [Vertex] = [], indices: [UInt32] = []
        let lengths = strokes.map(\.length), total = max(lengths.reduce(0, +), 1e-9)
        var drawn = 0.0
        for (k, s) in strokes.enumerated() {
            defer { drawn += lengths[k] }
            guard s.points.count > 1 else { continue }
            let half = s.role.width * s.weight / 2, tone = (s.role.tone * s.strength).clamped(0, 1)
            var along = 0.0
            let base = UInt32(vertices.count)
            for i in s.points.indices {
                let p = s.points[i].position
                if i > 0 { along += distance(p, s.points[i - 1].position) }
                let d = s.points[min(i + 1, s.points.count - 1)].position - s.points[max(i - 1, 0)].position, l = simd.length(d)
                let across = l > 1e-12 ? V2(-d.y, d.x) / l : V2(0, 1)
                for side in [-1.0, 1] {
                    vertices.append(Vertex(place: SIMD4(Float(p.x), Float(p.y), Float(across.x), Float(across.y)),
                                           mark: SIMD4(Float(side), Float(half), Float(s.points[i].pressure), Float(tone)),
                                           time: SIMD4(Float((drawn + along) / total), Float(along), Float(k % 97) / 97, 0)))
                }
                if i > 0 {
                    let a = base + UInt32(2 * i - 2)
                    indices += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
                }
            }
        }
        guard !indices.isEmpty else { return nil }
        guard let v = vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }),
              let i = indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else { throw RendererError.noMemory }
        if cache.count > 24, let oldest = cache.min(by: { $0.value.used < $1.value.used })?.key { cache[oldest] = nil }
        cache[key] = (v, i, indices.count, clock)
        return (v, i, indices.count)
    }

    func encode(_ layers: [DrawingLayer], medium: Medium, aspect: Double, window: CGRect? = nil, pixelHeight: Double, showsPaper: Bool, into e: any MTLRenderCommandEncoder) throws {
        let angle = medium.nibAngle.radians, nib = SIMD4(Float(cos(angle)), Float(sin(angle)), Float(medium.nib), Float(medium.pool))
        let w = window ?? CGRect(x: 0, y: 0, width: aspect, height: 1), part = SIMD4(Float(w.minX), Float(w.minY), Float(w.width), Float(w.height))
        let view = SIMD4(Float(aspect), Float(pixelHeight / w.height), 0, 0), markScale = FrameSpec.markScale(aspect: aspect)
        if showsPaper {
            var u = Uniforms(ink: SIMD4((medium.paper ?? Self.paperColour).float, 1), mark: SIMD4(1, Float(420 / markScale), 0, 1), response: .zero, view: view, window: part, nib: nib)
            e.setRenderPipelineState(sheet)
            e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            e.setFragmentTexture(paper, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        e.setRenderPipelineState(marks)
        e.setFragmentTexture(paper, index: 0)
        for l in layers where l.opacity > 0 && l.progress > 0 {
            guard let (v, i, count) = try buffers(for: l.strokes) else { continue }
            var u = Uniforms(ink: SIMD4((l.tint ?? medium.ink).float, Float(l.opacity)),
                             mark: SIMD4(Float(medium.grain), Float(1 / (medium.grainSize * markScale)), Float(medium.softness), Float(medium.density)),
                             response: SIMD4(Float(medium.widthFromPressure), Float(medium.toneFromPressure), Float(medium.wobble), Float(l.progress)),
                             view: SIMD4(view.x, view.y, Float(medium.width * markScale), 0), window: part, nib: nib)
            e.setVertexBuffer(v, offset: 0, index: 0)
            e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: i, indexBufferOffset: 0)
        }
    }

    /// Draws off screen, at full quality.
    public func image(_ layers: [DrawingLayer], medium: Medium, aspect: Double, height: Int, showsPaper: Bool = true) async throws -> CGImage {
        let w = max(1, Int((Double(height) * aspect).rounded()))
        func texture(samples: Int) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: SceneRenderer.pixelFormat, width: w, height: height, mipmapped: false)
            d.usage = .renderTarget
            if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples; d.storageMode = .private } else { d.storageMode = .shared }
            guard let t = device.makeTexture(descriptor: d) else { throw RendererError.noMemory }
            return t
        }
        let many = try texture(samples: Self.sampleCount), out = try texture(samples: 1)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = many
        pass.colorAttachments[0].resolveTexture = out
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        guard let commands = queue.makeCommandBuffer(), let e = commands.makeRenderCommandEncoder(descriptor: pass) else { throw RendererError.noMemory }
        try encode(layers, medium: medium, aspect: aspect, pixelHeight: Double(height), showsPaper: showsPaper, into: e)
        e.endEncoding()
        await SceneRenderer.finish(commands)
        return try SceneRenderer.cgImage(out, hasAlpha: !showsPaper)
    }
}
