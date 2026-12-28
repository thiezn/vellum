import CoreGraphics
import Foundation
import Metal
import Geometry
import SceneCore
import simd

public enum RendererError: Error, LocalizedError {
    case noDevice, noMemory
    public var errorDescription: String? {
        switch self {
        case .noDevice: "This device cannot draw the scene: Metal is not available."
        case .noMemory: "There is not enough graphics memory to draw the scene."
        }
    }
}

/// Path traces a `SceneSpec`. Fast and filtered while things move, progressively exact when they are still.
@MainActor
public final class SceneRenderer {
    public let device: any MTLDevice
    let queue: any MTLCommandQueue
    /// Whether rays run through Metal's acceleration structures rather than the shader's own tree.
    public let usesAccelerationStructures: Bool
    /// Whether the GPU has dedicated ray tracing units (A17 Pro, M3 and later).
    public let hasRayTracingHardware: Bool

    private let trace: any MTLComputePipelineState
    private let average: any MTLComputePipelineState
    private let smooth: any MTLComputePipelineState
    private let display: any MTLRenderPipelineState
    public static let pixelFormat = MTLPixelFormat.bgra8Unorm_srgb

    private struct Buffers {
        var positions, normals, indices, forms: any MTLBuffer
        var structure: (any MTLAccelerationStructure)?
        var nodes: (any MTLBuffer)?
        var order: (any MTLBuffer)?
    }
    private struct Targets {
        var width, height: Int
        var light, albedo, guide, a, b: any MTLTexture
    }

    private var meshes: [Int: (spec: FormSpec, mesh: Mesh)] = [:]
    private var buffers: Buffers?
    private var targets: Targets?
    private var geometryKey: [FormSpec] = []
    private var extraVersion = 0
    private var hasGround = false
    private var formIDs: [Int] = []
    private var materials: [MaterialSpec] = []

    public private(set) var spec: SceneSpec?
    /// Samples per pixel in the current picture.
    public private(set) var samples = 0
    private var used = SIMD2<Int>(0, 0)
    private var shown: (any MTLTexture)?

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), forceSoftware: Bool = false) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw RendererError.noDevice }
        self.device = device
        self.queue = queue
        usesAccelerationStructures = device.supportsRaytracing && !forceSoftware
        hasRayTracingHardware = device.supportsFamily(.apple9)
        let library = try device.makeDefaultLibrary(bundle: .module)
        func compute(_ name: String) throws -> any MTLComputePipelineState {
            guard let f = library.makeFunction(name: name) else { throw RendererError.noDevice }
            return try device.makeComputePipelineState(function: f)
        }
        trace = try compute(usesAccelerationStructures ? "traceHardware" : "traceSoftware")
        average = try compute("average")
        smooth = try compute("smoothLight")
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "displayVertex")
        d.fragmentFunction = library.makeFunction(name: "displayFragment")
        d.colorAttachments[0].pixelFormat = Self.pixelFormat
        display = try device.makeRenderPipelineState(descriptor: d)
    }

    // MARK: Scene

    /// Whether figures are shown with coarse skin, because they are being posed.
    public private(set) var isDraft = false

    /// Takes a new scene. Returns whether the picture has to start again. A draft shows figures with coarser skin, which
    /// is quick enough to follow a hand; call again without it when things are still.
    @discardableResult
    public func update(_ new: SceneSpec, isDraft draft: Bool = false) throws -> Bool {
        guard new != spec || buffers == nil || (isDraft && !draft) else { return false }
        // Materials and names do not change the triangles.
        let shapes = new.forms.map { f in
            var f = f
            f.material = .plaster
            f.name = ""
            return f
        }
        if buffers == nil || shapes != geometryKey || hasGround != new.environment.hasGround || (isDraft && !draft) {
            if isDraft && !draft { meshes = meshes.filter { !$0.value.spec.shape.isFigure } }
            isDraft = draft && shapes.contains { $0.shape.isFigure }
            try rebuild(new, shapes)
        }
        materials = new.forms.map(\.material) + (new.environment.hasGround ? [new.environment.ground] : [])
        formIDs = new.forms.map(\.id)
        spec = new
        samples = 0
        return true
    }

    private func rebuild(_ new: SceneSpec, _ shapes: [FormSpec]) throws {
        var all = Mesh(), owner: [UInt32] = []
        for (i, f) in shapes.enumerated() {
            if meshes[f.id]?.spec != f { meshes[f.id] = (f, f.localMesh(detail: isDraft && f.shape.isFigure ? 48 : 96).transformed(by: f.transform)) }
            guard let m = meshes[f.id]?.mesh else { continue }
            all.append(m)
            owner += [UInt32](repeating: UInt32(i), count: m.triangleCount)
        }
        meshes = meshes.filter { id, _ in shapes.contains { $0.id == id } }
        if new.environment.hasGround {
            let s = Double(ResolvedScene.groundHalfSize)
            all.addPolygon([V3(-s, 0, s), V3(s, 0, s), V3(s, 0, -s), V3(-s, 0, -s)], normal: .yAxis)
            owner += [UInt32](repeating: UInt32(shapes.count), count: 2)
        }
        if all.indices.isEmpty {
            // An acceleration structure needs at least one triangle; put a speck far out of sight.
            all = Mesh(positions: [F3(0, -1e4, 0), F3(1e-3, -1e4, 0), F3(0, -1e4, 1e-3)], normals: [F3](repeating: F3(0, 1, 0), count: 3), indices: [0, 1, 2])
            owner = [0]
        }
        let packedPositions = all.positions.flatMap { [$0.x, $0.y, $0.z] }, packedNormals = all.normals.flatMap { [$0.x, $0.y, $0.z] }
        var b = Buffers(positions: try buffer(packedPositions), normals: try buffer(packedNormals), indices: try buffer(all.indices), forms: try buffer(owner))
        if usesAccelerationStructures {
            b.structure = try accelerationStructure(b, vertices: all.positions.count, triangles: all.triangleCount)
        } else {
            let tree = BVH(positions: all.positions, indices: all.indices)
            b.nodes = try buffer(tree.nodes)
            b.order = try buffer(tree.order)
        }
        buffers = b
        geometryKey = shapes
        hasGround = new.environment.hasGround
    }

    private func buffer<T: BitwiseCopyable>(_ values: [T]) throws -> any MTLBuffer {
        let made = values.withUnsafeBytes { raw in raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count, options: .storageModeShared) } }
        guard let made else { throw RendererError.noMemory }
        return made
    }

    private func accelerationStructure(_ b: Buffers, vertices: Int, triangles: Int) throws -> any MTLAccelerationStructure {
        let g = MTLAccelerationStructureTriangleGeometryDescriptor()
        g.vertexBuffer = b.positions
        g.vertexFormat = .float3
        g.vertexStride = 12
        g.indexBuffer = b.indices
        g.indexType = .uint32
        g.triangleCount = triangles
        g.opaque = true
        let d = MTLPrimitiveAccelerationStructureDescriptor()
        d.geometryDescriptors = [g]
        d.usage = .preferFastBuild
        let sizes = device.accelerationStructureSizes(descriptor: d)
        guard let structure = device.makeAccelerationStructure(size: sizes.accelerationStructureSize),
              let scratch = device.makeBuffer(length: max(sizes.buildScratchBufferSize, 16), options: .storageModePrivate),
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeAccelerationStructureCommandEncoder() else { throw RendererError.noMemory }
        encoder.build(accelerationStructure: structure, descriptor: d, scratchBuffer: scratch, scratchBufferOffset: 0)
        encoder.endEncoding()
        commands.commit()
        return structure
    }

    // MARK: Tracing

    public struct Pass: Sendable {
        public var width: Int
        public var height: Int
        public var samples = 1
        public var bounces = 4
        public var isFiltered = true
        public init(width: Int, height: Int, samples: Int = 1, bounces: Int = 4, isFiltered: Bool = true) {
            self.width = width
            self.height = height
            self.samples = samples
            self.bounces = bounces
            self.isFiltered = isFiltered
        }
    }

    private func prepare(_ width: Int, _ height: Int) throws -> Targets {
        if let t = targets, t.width >= width, t.height >= height, t.width <= width * 4 { return t }
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .shared
            guard let t = device.makeTexture(descriptor: d) else { throw RendererError.noMemory }
            return t
        }
        let t = Targets(width: width, height: height, light: try texture(.rgba32Float), albedo: try texture(.rgba16Float), guide: try texture(.rgba32Float), a: try texture(.rgba16Float), b: try texture(.rgba16Float))
        targets = t
        samples = 0
        return t
    }

    /// Adds samples to the picture, starting over if its size changed. `before` are command buffers that run earlier; each takes
    /// a band of the picture, so that the GPU can serve others in between.
    public func encodeTrace(_ pass: Pass, into commands: any MTLCommandBuffer, before: [any MTLCommandBuffer] = []) throws {
        guard let spec, let b = buffers else { return }
        let t = try prepare(pass.width, pass.height)
        if used != SIMD2(pass.width, pass.height) { samples = 0; used = SIMD2(pass.width, pass.height) }
        let lights = spec.resolvedLights.prefix(8).map(GPULight.init)
        var frame = frame(spec, pass, lights: lights.count)
        let lightData = lights.isEmpty ? [GPULight(ResolvedLight(place: .zero, isSun: true, radius: 0, strength: .zero))] : Array(lights)
        let materialData = try buffer(materials.isEmpty ? [GPUMaterial(.plaster)] : materials.map(GPUMaterial.init)), bands = before.count + 1
        var last: (any MTLComputeCommandEncoder)?
        for (i, c) in (before + [commands]).enumerated() {
            guard let e = c.makeComputeCommandEncoder() else { throw RendererError.noMemory }
            var firstRow = UInt32(pass.height * i / bands)
            e.setComputePipelineState(trace)
            e.setBytes(&frame, length: MemoryLayout<GPUFrame>.stride, index: 0)
            lightData.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 1) }
            e.setBuffer(b.positions, offset: 0, index: 2)
            e.setBuffer(b.normals, offset: 0, index: 3)
            e.setBuffer(b.indices, offset: 0, index: 4)
            e.setBuffer(b.forms, offset: 0, index: 5)
            e.setBuffer(materialData, offset: 0, index: 6)
            if let s = b.structure { e.setAccelerationStructure(s, bufferIndex: 7) } else {
                e.setBuffer(b.nodes, offset: 0, index: 7)
                e.setBuffer(b.order, offset: 0, index: 8)
            }
            e.setBytes(&firstRow, length: 4, index: 9)
            e.setTexture(t.light, index: 0)
            e.setTexture(t.albedo, index: 1)
            e.setTexture(t.guide, index: 2)
            dispatch(e, trace, pass, rows: pass.height * (i + 1) / bands - Int(firstRow))
            if i < bands - 1 { e.endEncoding() } else { last = e }
        }
        guard let e = last else { return }
        samples += pass.samples

        e.setComputePipelineState(average)
        e.setTexture(t.light, index: 0)
        e.setTexture(t.a, index: 1)
        dispatch(e, average, pass)
        var from = t.a, to = t.b
        // The filter fades as real samples come in, and stops when they suffice.
        let steps = !pass.isFiltered || samples >= 96 ? 0 : samples < 8 ? 5 : samples < 32 ? 4 : 3
        let loose = Float(2.2 / Double(samples).squareRoot())
        e.setComputePipelineState(smooth)
        for i in 0..<steps {
            var f = GPUFilterStep(step: SIMD4(1 << Int32(i), 0, 0, 0), strength: SIMD4(48, 0.012, max(loose, 0.02), 0))
            e.setBytes(&f, length: MemoryLayout<GPUFilterStep>.stride, index: 0)
            e.setBytes(&frame, length: MemoryLayout<GPUFrame>.stride, index: 1)
            e.setTexture(from, index: 0)
            e.setTexture(to, index: 1)
            e.setTexture(t.guide, index: 2)
            e.setTexture(t.albedo, index: 3)
            dispatch(e, smooth, pass)
            swap(&from, &to)
        }
        e.endEncoding()
        shown = from
    }

    private func dispatch(_ e: any MTLComputeCommandEncoder, _ p: any MTLComputePipelineState, _ pass: Pass, rows: Int? = nil) {
        let w = p.threadExecutionWidth
        e.dispatchThreads(MTLSize(width: pass.width, height: rows ?? pass.height, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: p.maxTotalThreadsPerThreadgroup / w, depth: 1))
    }

    private func frame(_ spec: SceneSpec, _ pass: Pass, lights: Int) -> GPUFrame {
        let p = Projector(spec.camera), a = spec.ambientLuminance
        // The floor runs into the backdrop, as in a photographer's studio.
        let roomSize = max(1, spec.camera.distance / 3.5)
        let half = (1 + p.aspect * p.aspect).squareRoot() / 2
        // The backdrop is a lit wall: what a matte surface facing the main light would send back, held down a little.
        let e = spec.resolvedLights.reduce(a * .pi) { $0 + $1.illuminance(at: spec.camera.target) * 0.3 }
        let wall = e * spec.environment.ground.albedo / .pi
        func f4(_ v: V3, _ w: Double) -> SIMD4<Float> { SIMD4(v.float, Float(w)) }
        return GPUFrame(
            origin: f4(p.origin, p.isOrthographic ? 1 : 0), right: f4(p.right, p.scale), up: f4(p.up, p.distortion), forward: f4(p.forward, half),
            lens: SIMD4(Float(p.shift.x), Float(p.shift.y), Float(p.aspect), Float(p.frame.scale)),
            window: SIMD4(Float(p.frame.offset.x), Float(p.frame.offset.y), Float(0.6 * roomSize), Float(3.2 * roomSize)),
            target: f4(spec.camera.target, 0), ambient: f4(a, 0), backdrop: f4(wall, 0),
            size: SIMD4(UInt32(pass.width), UInt32(pass.height), UInt32(samples), UInt32(pass.samples)),
            options: SIMD4(UInt32(lights), UInt32(pass.bounces), UInt32(truncatingIfNeeded: spec.seed), hasGround ? UInt32(spec.forms.count + 1) : 0)
        )
    }

    // MARK: Showing

    /// Draws the current picture into a render pass, stretched to fill it.
    public func encodeDisplay(into encoder: any MTLRenderCommandEncoder, selection: Int? = nil, accent: SIMD3<Float> = SIMD3(0.9, 0.3, 0.1), lineWidth: Double = 3, values: ValueGroups? = nil) {
        guard let spec, let shown, let t = targets, samples > 0 else { return }
        let selected = selection.flatMap { id in formIDs.firstIndex(of: id) }.map { $0 + 1 } ?? 0
        var d = GPUDisplay(gain: SIMD4(spec.exposureGain.float, 0), used: SIMD4(Float(used.x), Float(used.y), Float(selected), Float(lineWidth)), accent: SIMD4(accent, 0.9))
        if let values, (2...5).contains(values.values.count) {
            d.gain.w = Float(values.values.count)
            for (i, l) in values.limits.enumerated() { d.limits[i] = Float(l / 100) }
            for (i, v) in values.values.enumerated() { if i < 4 { d.values[i] = Float(v / 100) } else { d.lastValue.x = Float(v / 100) } }
        }
        encoder.setRenderPipelineState(display)
        encoder.setFragmentBytes(&d, length: MemoryLayout<GPUDisplay>.stride, index: 0)
        encoder.setFragmentTexture(shown, index: 0)
        encoder.setFragmentTexture(t.albedo, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// Renders a still picture off screen.
    public func image(of spec: SceneSpec, width: Int, height: Int, samples count: Int = 64, isFiltered: Bool = true, values: ValueGroups? = nil) async throws -> CGImage {
        try await traceStill(spec, width: width, height: height, samples: count, isFiltered: isFiltered)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let out = device.makeTexture(descriptor: d), let commands = queue.makeCommandBuffer() else { throw RendererError.noMemory }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = out
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { throw RendererError.noMemory }
        encodeDisplay(into: e, values: values)
        e.endEncoding()
        await Self.finish(commands)
        return try Self.cgImage(out)
    }

    /// The average luminance per pixel in linear RGB, row by row from the top.
    public func radiance(of spec: SceneSpec, width: Int, height: Int, samples count: Int) async throws -> [SIMD3<Float>] {
        try await traceStill(spec, width: width, height: height, samples: count, isFiltered: false)
        guard let t = targets else { throw RendererError.noMemory }
        var light = [SIMD4<Float>](repeating: .zero, count: width * height), albedo = [SIMD4<Float16>](repeating: .zero, count: width * height)
        let region = MTLRegionMake2D(0, 0, width, height)
        light.withUnsafeMutableBytes { t.light.getBytes($0.baseAddress!, bytesPerRow: width * 16, from: region, mipmapLevel: 0) }
        albedo.withUnsafeMutableBytes { t.albedo.getBytes($0.baseAddress!, bytesPerRow: width * 8, from: region, mipmapLevel: 0) }
        return zip(light, albedo).map { l, a in SIMD3(l.x, l.y, l.z) / max(l.w, 1) * SIMD3(Float(a.x), Float(a.y), Float(a.z)) }
    }

    private func traceStill(_ spec: SceneSpec, width: Int, height: Int, samples count: Int, isFiltered: Bool) async throws {
        try update(spec)
        samples = 0
        var left = count
        while left > 0 {
            // Short command buffers keep the interface responsive.
            guard let commands = queue.makeCommandBuffer() else { throw RendererError.noMemory }
            let n = min(left, usesAccelerationStructures ? 8 : 2)
            try encodeTrace(Pass(width: width, height: height, samples: n, isFiltered: isFiltered && left <= n), into: commands)
            left -= n
            await Self.finish(commands)
            try Task.checkCancellation()
        }
    }

    /// Seconds that the GPU needs for one pass.
    public func time(_ pass: Pass, bands: Int = 1) async throws -> Double {
        guard let c = queue.makeCommandBuffer() else { throw RendererError.noMemory }
        let before = (1..<max(bands, 1)).compactMap { _ in queue.makeCommandBuffer() }
        try encodeTrace(pass, into: c, before: before)
        for b in before { b.commit() }
        await Self.finish(c)
        return (before + [c]).reduce(0) { $0 + $1.gpuEndTime - $1.gpuStartTime }
    }

    /// The picture before exposure, for tests.
    func shownPixels() -> [Float16] {
        guard let shown else { return [] }
        var out = [Float16](repeating: 0, count: used.x * used.y * 4)
        out.withUnsafeMutableBytes { shown.getBytes($0.baseAddress!, bytesPerRow: used.x * 8, from: MTLRegionMake2D(0, 0, used.x, used.y), mipmapLevel: 0) }
        return out
    }

    static func finish(_ commands: any MTLCommandBuffer) async {
        await withCheckedContinuation { c in
            commands.addCompletedHandler { _ in c.resume() }
            commands.commit()
        }
    }

    static func cgImage(_ t: any MTLTexture, hasAlpha: Bool = false) throws -> CGImage {
        let row = t.width * 4
        var bytes = [UInt8](repeating: 0, count: row * t.height)
        bytes.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: row, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0) }
        let info = CGBitmapInfo(rawValue: (hasAlpha ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: t.width, height: t.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { throw RendererError.noMemory }
        return image
    }
}
