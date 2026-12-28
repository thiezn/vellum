import Foundation
import Geometry
import SceneCore
import SwiftData

/// A frozen camera angle, kept as the scene that made it plus a small picture for browsing.
@Model
public final class PlateRecord {
    public var title: String = ""
    public var created: Date = Date.now
    /// Plates kept as versions of one arrangement share a group.
    public var group: String = ""
    @Attribute(.externalStorage) public var sceneData: Data = Data()
    @Attribute(.externalStorage) public var thumbnail: Data?

    public init(title: String, scene: SceneSpec, thumbnail: Data?, group: String = "") throws {
        self.title = title
        self.group = group
        self.created = .now
        self.sceneData = try JSONEncoder().encode(scene)
        self.thumbnail = thumbnail
    }

    /// Nil when the stored data cannot be read.
    public var scene: SceneSpec? { try? JSONDecoder().decode(SceneSpec.self, from: sceneData) }
}
