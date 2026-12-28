import Foundation

/// Reads the arrays that `Tools/anny/export.py` writes: a JSON header and one deflate stream.
struct BodyFile {
    struct Header: Decodable {
        struct Array: Decodable { var name: String, type: String, shape: [Int] }
        var arrays: [Array]
    }
    enum Failure: Error { case unreadable, missing(String) }

    let headerData: Data
    private let body: Data
    private var places: [String: (offset: Int, count: Int, type: String)] = [:]

    init(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        guard data.count > 12, data.prefix(4) == Data("VBDY".utf8) else { throw Failure.unreadable }
        let length = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 8, as: UInt32.self)) }
        headerData = data.subdata(in: 12..<(12 + length))
        body = try (data.subdata(in: (12 + length)..<data.count) as NSData).decompressed(using: .zlib) as Data
        var offset = 0
        for a in try JSONDecoder().decode(Header.self, from: headerData).arrays {
            guard let size = ["f4": 4, "i2": 2, "u2": 2, "u1": 1][a.type] else { throw Failure.unreadable }
            let count = a.shape.reduce(1, *)
            places[a.name] = (offset, count, a.type)
            offset += count * size
        }
        guard offset == body.count else { throw Failure.unreadable }
    }

    func array<T>(_ name: String, as type: T.Type) throws -> [T] {
        guard let p = places[name] else { throw Failure.missing(name) }
        return [T](unsafeUninitializedCapacity: p.count) { buffer, count in
            body.withUnsafeBytes { UnsafeMutableRawBufferPointer(buffer).copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[p.offset..<(p.offset + p.count * MemoryLayout<T>.stride)])) }
            count = p.count
        }
    }
}
