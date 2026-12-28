import Figure
import Foundation
import Geometry
import Metal
import simd

/// Shapes and poses the body on the GPU. The drawings use the same method on the CPU, because the lines are traced there;
/// this one is for work that stays on the GPU.
public final class BodySkinner {
    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let blend: any MTLComputePipelineState, skin: any MTLComputePipelineState
    private let template, shapes, start, bones, weights: any MTLBuffer
    private let points: Int, shapeCount: Int
    public let vertexCount: Int
    private let model: BodyModel

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), model: BodyModel = .shared) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw RendererError.noDevice }
        let library = try device.makeDefaultLibrary(bundle: .module)
        func pipeline(_ name: String) throws -> any MTLComputePipelineState {
            guard let f = library.makeFunction(name: name) else { throw RendererError.noDevice }
            return try device.makeComputePipelineState(function: f)
        }
        func buffer<T: BitwiseCopyable>(_ values: [T]) throws -> any MTLBuffer {
            guard let b = values.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else { throw RendererError.noMemory }
            return b
        }
        self.device = device
        self.queue = queue
        self.model = model
        blend = try pipeline("blendBody")
        skin = try pipeline("skinBody")
        let table = model.blendTable
        template = try buffer(table.template)
        shapes = try buffer(table.shapes)
        points = table.template.count / 3
        shapeCount = table.count
        vertexCount = model.vertexCount
        start = try buffer(model.skinStart)
        bones = try buffer(model.skinBones)
        weights = try buffer(model.skinWeights)
    }

    private func made(_ length: Int) throws -> any MTLBuffer {
        guard let b = device.makeBuffer(length: length, options: .storageModeShared) else { throw RendererError.noMemory }
        return b
    }

    private func run(_ work: (any MTLComputeCommandEncoder) -> Void) throws {
        guard let commands = queue.makeCommandBuffer(), let e = commands.makeComputeCommandEncoder() else { throw RendererError.noMemory }
        work(e)
        e.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
    }

    private static func read(_ b: any MTLBuffer, _ range: Range<Int>) -> [F3] {
        let p = b.contents().assumingMemoryBound(to: Float.self)
        return range.map { F3(p[$0 * 3], p[$0 * 3 + 1], p[$0 * 3 + 2]) }
    }

    /// Mesh vertices and joint heads at rest, as `BodyModel.rest`.
    public func rest(_ shape: BodyShape) throws -> (vertices: [F3], joints: [F3]) {
        let out = try made(points * 12), k = model.blendWeights(shape)
        var size = SIMD2<UInt32>(UInt32(points), UInt32(shapeCount))
        try run { e in
            e.setComputePipelineState(blend)
            e.setBuffer(template, offset: 0, index: 0)
            e.setBuffer(shapes, offset: 0, index: 1)
            k.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 2) }
            e.setBuffer(out, offset: 0, index: 3)
            e.setBytes(&size, length: 8, index: 4)
            e.dispatchThreads(MTLSize(width: points, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: blend.threadExecutionWidth, height: 1, depth: 1))
        }
        return (Self.read(out, 0..<vertexCount), Self.read(out, vertexCount..<points))
    }

    /// Linear blend skinning, as `BodyModel.skin`.
    public func skin(_ rest: [F3], _ moves: [simd_double4x4]) throws -> [F3] {
        let from = try made(vertexCount * 12), out = try made(vertexCount * 12), bonesNow = try made(moves.count * 64)
        let p = from.contents().assumingMemoryBound(to: Float.self)
        for (i, v) in rest.enumerated() { p[i * 3] = v.x; p[i * 3 + 1] = v.y; p[i * 3 + 2] = v.z }
        let m = bonesNow.contents().assumingMemoryBound(to: simd_float4x4.self)
        for (i, x) in moves.enumerated() { m[i] = simd_float4x4(SIMD4<Float>(x.columns.0), SIMD4<Float>(x.columns.1), SIMD4<Float>(x.columns.2), SIMD4<Float>(x.columns.3)) }
        try run { e in
            e.setComputePipelineState(skin)
            for (i, b) in [from, start, bones, weights, bonesNow, out].enumerated() { e.setBuffer(b, offset: 0, index: i) }
            e.dispatchThreads(MTLSize(width: vertexCount, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: skin.threadExecutionWidth, height: 1, depth: 1))
        }
        return Self.read(out, 0..<vertexCount)
    }
}
