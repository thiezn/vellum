import Foundation
import Geometry
import SceneCore
import SwiftData
import simd

/// One of the learner's own drawings, photographed, with the exercise it answers.
@Model public final class JournalEntry {
    public var title: String = ""
    /// When it was drawn, as far as the camera knows.
    public var created: Date = Date.now
    /// The drill, or empty for a free drawing or a plate from the lab.
    public var drillID: String = ""
    public var seed: Int64 = 0
    /// The exercise as it was on the day, so that later changes to the course do not change the journal.
    @Attribute(.externalStorage) public var sceneData: Data?
    /// The page, straightened and cropped.
    @Attribute(.externalStorage) public var page: Data = Data()
    /// The photograph as it was taken, to crop again.
    @Attribute(.externalStorage) public var photo: Data?
    @Attribute(.externalStorage) public var thumbnail: Data?
    /// Corners of the page in the photograph, eight numbers from 0 to 1.
    public var corners: [Double] = []
    public var evensLight: Bool = true
    public var latitude: Double?
    public var longitude: Double?
    public var note: String = ""

    public init(title: String, created: Date, drillID: String = "", seed: UInt64 = 0, scene: SceneSpec? = nil, page: Data, photo: Data?, thumbnail: Data?, corners: Quad, evensLight: Bool) {
        self.title = title
        self.created = created
        self.drillID = drillID
        self.seed = Int64(bitPattern: seed)
        sceneData = scene.flatMap { try? JSONEncoder().encode($0) }
        self.page = page
        self.photo = photo
        self.thumbnail = thumbnail
        self.evensLight = evensLight
        quad = corners
    }

    public var quad: Quad {
        get { corners.count == 8 ? Quad((0..<4).map { V2(corners[$0 * 2], corners[$0 * 2 + 1]) }) ?? .unit : .unit }
        set { corners = newValue.corners.flatMap { [$0.x, $0.y] } }
    }
    public var scene: SceneSpec? { sceneData.flatMap { try? JSONDecoder().decode(SceneSpec.self, from: $0) } }
    /// "figure.gesture" for the drill "figure.gesture.2".
    public var conceptID: String { drillID.split(separator: ".").prefix(2).joined(separator: ".") }
    public var topicID: String { drillID.split(separator: ".").first.map(String.init) ?? "" }
    public var place: V2? { latitude.flatMap { a in longitude.map { V2(a, $0) } } }
}

/// A name the learner, or the map, gave to a place.
@Model public final class PlaceName {
    public var name: String = ""
    public var latitude: Double = 0
    public var longitude: Double = 0
    public init(name: String, latitude: Double, longitude: Double) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Drawings made at about the same place.
public struct Place: Identifiable, Sendable, Hashable {
    /// Degrees of latitude and longitude.
    public var centre: V2
    /// Which of the given points belong here.
    public var members: [Int]
    public var id: Int { members.first ?? 0 }

    /// Metres over the ground.
    public static func distance(_ a: V2, _ b: V2) -> Double {
        let p = a.x.radians, q = b.x.radians, u = sin((q - p) / 2), v = sin((b.y - a.y).radians / 2)
        return 2 * 6_371_000 * asin(min(1, (u * u + cos(p) * cos(q) * v * v).squareRoot()))
    }

    /// Joins the two closest groups until all are further apart than `reach` metres. Phones are off by tens of metres,
    /// so one kitchen table gives a cloud of points. The most used place comes first.
    public static func clusters(_ points: [V2], reach: Double = 150) -> [Place] {
        var groups: [Place] = []
        // First into groups on the way, which keeps the slow part small.
        for (i, p) in points.enumerated() {
            if let k = groups.indices.min(by: { distance(groups[$0].centre, p) < distance(groups[$1].centre, p) }), distance(groups[k].centre, p) < reach / 3 {
                groups[k] = joined(groups[k], Place(centre: p, members: [i]))
            } else { groups.append(Place(centre: p, members: [i])) }
        }
        while true {
            var best: (Int, Int, Double)?
            for i in groups.indices { for j in groups.indices.dropFirst(i + 1) { let d = distance(groups[i].centre, groups[j].centre); if d < best?.2 ?? reach { best = (i, j, d) } } }
            guard let (i, j, _) = best else { break }
            groups[i] = joined(groups[i], groups[j])
            groups.remove(at: j)
        }
        return groups.map { Place(centre: $0.centre, members: $0.members.sorted()) }.sorted { ($0.members.count, $1.id) > ($1.members.count, $0.id) }
    }

    private static func joined(_ a: Place, _ b: Place) -> Place {
        let n = Double(a.members.count), m = Double(b.members.count)
        // The short way round at the date line.
        var y = b.centre.y
        if y - a.centre.y > 180 { y -= 360 } else if a.centre.y - y > 180 { y += 360 }
        let c = (a.centre * n + V2(b.centre.x, y) * m) / (n + m)
        return Place(centre: V2(c.x, c.y > 180 ? c.y - 360 : c.y < -180 ? c.y + 360 : c.y), members: a.members + b.members)
    }
}
