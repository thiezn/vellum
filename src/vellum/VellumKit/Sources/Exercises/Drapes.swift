import Foundation
import Geometry
import SceneCore
import Synchronization

/// Cloths that were settled beforehand with `vellum-render bake-drapes`, with what they lie on. An exercise has to look the same on
/// every device, and a phone should not wait for a cloth to fall.
public enum Drapes {
    public struct Recipe: Sendable {
        public var id: String, style: DrapeStyle, size: Double, fabric: Fabric, seed: UInt64
        /// What it lies on: a solid, a prop, or a pose.
        public var on: String
        public var body: String
        init(_ id: String, _ style: DrapeStyle, _ size: Double, _ fabric: Fabric, _ seed: UInt64, on: String = "", body: String = "woman") {
            (self.id, self.style, self.size, self.fabric, self.seed, self.on, self.body) = (id, style, size, fabric, seed, on, body)
        }
    }

    public static let recipes: [Recipe] = [
        Recipe("point.linen", .onePoint, 1.0, .linen, 2), Recipe("point.wool", .onePoint, 1.05, .wool, 4), Recipe("point.silk", .onePoint, 0.95, .silk, 6),
        Recipe("two.linen", .twoPoints, 0.9, .linen, 1), Recipe("two.wool", .twoPoints, 0.95, .wool, 3), Recipe("two.silk", .twoPoints, 0.85, .silk, 5),
        Recipe("over.box", .cover, 1.1, .linen, 1, on: "box"), Recipe("over.ball", .cover, 1.0, .linen, 3, on: "ball"), Recipe("over.drum", .cover, 1.05, .wool, 2, on: "drum"), Recipe("over.cone", .cover, 1.0, .silk, 5, on: "cone"),
        Recipe("skirt.standing", .skirt, 0.62, .linen, 1, on: "standing"), Recipe("skirt.walking", .skirt, 0.6, .linen, 2, on: "walking"), Recipe("skirt.lunge", .skirt, 0.55, .silk, 3, on: "lunge", body: "runner"),
        Recipe("cape.standing", .cape, 0.85, .wool, 1, on: "standing", body: "man"), Recipe("cape.walking", .cape, 0.8, .linen, 2, on: "walking", body: "man"),
        Recipe("lap.seated", .lap, 0.85, .linen, 1, on: "seated"), Recipe("lap.wool", .lap, 0.9, .wool, 2, on: "seated", body: "elder"),
    ]

    private static let kept = Mutex<[String: [FormSpec]]>([:])

    /// The forms of a settled scene. The cloth comes last.
    public static func forms(_ id: String) -> [FormSpec] {
        if let f = kept.withLock({ $0[id] }) { return f }
        guard let url = Bundle.module.url(forResource: id, withExtension: "drape", subdirectory: "Drapes"), let data = try? Data(contentsOf: url), let f = try? decode(data) else { return [] }
        kept.withLock { $0[id] = f }
        return f
    }

    public static func encode(_ forms: [FormSpec]) throws -> Data {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        return try (e.encode(forms) as NSData).compressed(using: .lzfse) as Data
    }
    static func decode(_ d: Data) throws -> [FormSpec] { try PropertyListDecoder().decode([FormSpec].self, from: (d as NSData).decompressed(using: .lzfse) as Data) }
}
