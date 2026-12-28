import Foundation
import Geometry
import SceneCore
import SwiftData

/// One finished drill or timed set.
@Model public final class PracticeRecord {
    public var drillID: String = ""
    public var date: Date = Date.now
    /// Seeds of the variations that were drawn.
    public var seeds: [Int64] = []
    public var seconds: Double = 0
    /// Raw value of `Feeling`.
    public var feeling: Int = 1

    public init(drillID: String, date: Date = .now, seeds: [UInt64], seconds: Double, feeling: Int) {
        self.drillID = drillID
        self.date = date
        self.seeds = seeds.map { Int64(bitPattern: $0) }
        self.seconds = seconds
        self.feeling = feeling
    }
}

/// A scene the learner arranged and kept as a drill, with the steps of the drill it started from.
@Model public final class OwnDrill {
    public var title: String = ""
    public var created: Date = Date.now
    /// The drill in the course that its steps come from.
    public var basedOn: String = ""
    @Attribute(.externalStorage) public var sceneData: Data = Data()

    public init(title: String, basedOn: String, scene: SceneSpec) throws {
        self.title = title
        self.basedOn = basedOn
        sceneData = try JSONEncoder().encode(scene)
    }

    public var scene: SceneSpec? { try? JSONDecoder().decode(SceneSpec.self, from: sceneData) }
}

/// Everything the app stores.
public enum JournalSchema {
    public static let models: [any PersistentModel.Type] = [PlateRecord.self, PracticeRecord.self, OwnDrill.self, JournalEntry.self, PlaceName.self]
}
