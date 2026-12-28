import Foundation
import SceneCore
import SwiftData

/// A frozen camera angle, kept as the scene that made it plus a small picture for browsing.
@Model
public final class PlateRecord {
    public var title: String = ""
    public var created: Date = Date.now
    @Attribute(.externalStorage) public var sceneData: Data = Data()
    @Attribute(.externalStorage) public var thumbnail: Data?

    public init(title: String, scene: SceneSpec, thumbnail: Data?) throws {
        self.title = title
        self.created = .now
        self.sceneData = try JSONEncoder().encode(scene)
        self.thumbnail = thumbnail
    }

    /// Nil when the stored data cannot be read.
    public var scene: SceneSpec? { try? JSONDecoder().decode(SceneSpec.self, from: sceneData) }
}
