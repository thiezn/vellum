import Foundation
import ModelIO
import Geometry
import SceneCore
import simd

/// Reads all meshes of a USD file into one, in world space, joining equal corners.
func loadUSD(_ url: URL) throws -> Mesh {
    let layout = MDLVertexDescriptor()
    layout.attributes[0] = MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0)
    layout.attributes[1] = MDLVertexAttribute(name: MDLVertexAttributeNormal, format: .float3, offset: 12, bufferIndex: 0)
    layout.layouts[0] = MDLVertexBufferLayout(stride: 24)
    let asset = MDLAsset(url: url, vertexDescriptor: layout, bufferAllocator: nil)
    struct Corner: Hashable { var p: SIMD3<Int32>; var n: SIMD3<Int32> }
    var out = Mesh(), ids: [Corner: UInt32] = [:]
    for case let m as MDLMesh in asset.childObjects(of: MDLMesh.self) {
        if m.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal) == nil { m.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.8) }
        m.vertexDescriptor = layout
        let world = MDLTransform.globalTransform(with: m, atTime: 0), turn = simd_float3x3(columns: (world.columns.0.xyz, world.columns.1.xyz, world.columns.2.xyz)).inverse.transpose
        let bytes = m.vertexBuffers[0].map().bytes
        let numbers = (0..<m.vertexCount).map { i -> UInt32 in
            func f(_ k: Int) -> Float { bytes.loadUnaligned(fromByteOffset: i * 24 + k * 4, as: Float.self) }
            let q = world * SIMD4(f(0), f(1), f(2), 1), p = q.xyz, n = normalize(turn * F3(f(3), f(4), f(5)))
            let key = Corner(p: SIMD3<Int32>((p * 1e5).rounded(.toNearestOrAwayFromZero)), n: SIMD3<Int32>((n * 200).rounded(.toNearestOrAwayFromZero)))
            if let i = ids[key] { return i }
            ids[key] = UInt32(out.positions.count)
            out.positions.append(p)
            out.normals.append(n)
            return ids[key]!
        }
        for case let s as MDLSubmesh in m.submeshes ?? [] {
            guard let t = MDLSubmesh(mdlSubmesh: s, indexType: .uInt32, geometryType: .triangles) else { continue }
            let raw = t.indexBuffer.map().bytes
            for k in 0..<(t.indexCount / 3) {
                let v = (0..<3).map { numbers[Int(raw.loadUnaligned(fromByteOffset: (3 * k + $0) * 4, as: UInt32.self))] }
                if v[0] != v[1] && v[1] != v[2] && v[0] != v[2] { out.indices += v }
            }
        }
    }
    return out
}

extension SIMD4 { fileprivate var xyz: SIMD3<Scalar> { SIMD3(x, y, z) } }
