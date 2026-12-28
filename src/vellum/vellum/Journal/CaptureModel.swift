import Analysis
import CoreLocation
import CoreTransferable
import Exercises
import Geometry
import Journal
import MapKit
import Observation
import SceneCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// What the photographed drawing is about: a drill, a plate, or nothing in particular.
struct CaptureSubject: Hashable, Identifiable {
    var title: String
    var drillID = ""
    var seed: UInt64 = 0
    var scene: SceneSpec?
    var id: String { "\(title).\(drillID).\(seed)" }
    static let free = CaptureSubject(title: "Free drawing")
}

/// Picture data from the photo library, a file, a drop or the camera of a nearby iPhone.
struct PictureFile: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation { DataRepresentation(importedContentType: .image) { PictureFile(data: $0) } }
}

/// From a photograph to a page in the journal.
@Observable final class CaptureModel {
    enum Step { case source, corners, page, feedback }

    /// One photograph for each: a timed set gives several drawings.
    let subjects: [CaptureSubject]
    private(set) var index = 0
    var subject: CaptureSubject { subjects[min(index, subjects.count - 1)] }

    private(set) var step = Step.source
    private(set) var photo: PagePhoto?
    var corners = Quad.unit
    private(set) var foundPage = false
    private(set) var isBusy = false
    /// The entry that was just made, to give feedback on.
    private(set) var kept: JournalEntry?
    private(set) var keptCount = 0
    private(set) var page: CGImage?
    var problem: String?

    var title = ""
    var date = Date.now
    var note = ""
    var evensLight = true { didSet { if oldValue != evensLight { flatten() } } }
    private(set) var spot: V2?
    private(set) var spotProblem: String?
    private(set) var isLocating = false
    private var work: Task<Void, Never>?

    init(_ subjects: [CaptureSubject]) {
        self.subjects = subjects.isEmpty ? [.free] : subjects
        title = self.subject.title
    }

    func take(_ data: Data) {
        guard let p = PagePhoto(data: data) else { problem = "This file is not a picture that can be read."; return }
        take(p)
    }

    func take(_ p: PagePhoto) {
        problem = nil
        photo = p
        date = p.taken ?? .now
        spot = nil
        isBusy = true
        step = .corners
        work?.cancel()
        work = Task {
            let found = await PageFinder.find(in: p.image)
            guard !Task.isCancelled else { return }
            foundPage = found != nil
            // A generous frame to start from when no sheet stands out.
            corners = found ?? Quad(V2(0.08, 0.08), V2(0.92, 0.08), V2(0.92, 0.92), V2(0.08, 0.92))
            isBusy = false
        }
    }

    func useWholePhoto() { corners = .unit }

    func flatten() {
        guard let photo, step != .source else { return }
        guard corners.isConvex, corners.area > 0.01 else { problem = "The corners cross. Put each on its own corner of the page."; return }
        problem = nil
        isBusy = true
        step = .page
        let quad = corners, evens = evensLight
        work?.cancel()
        work = Task {
            let made = await PageFlattener.flatten(photo, page: quad, evensLight: evens)
            guard !Task.isCancelled else { return }
            page = made
            isBusy = false
            if made == nil { problem = "The page could not be straightened. Move the corners and try again."; step = .corners }
        }
    }

    func back() {
        work?.cancel()
        isBusy = false
        problem = nil
        if step == .page { step = .corners; page = nil } else { step = .source; photo = nil }
    }

    // MARK: Place

    /// Where the photograph was made: from the photograph itself, or from the device when it was made just now.
    func locate() async {
        spotProblem = nil
        if let a = photo?.latitude, let b = photo?.longitude { spot = V2(a, b); return }
        guard abs(date.timeIntervalSinceNow) < 3600 else { spotProblem = "This photo has no place in it, and it is too old to use where you are now."; return }
        isLocating = true
        defer { isLocating = false }
        do { spot = try await Whereabouts.now() } catch is CancellationError {} catch { spotProblem = error.localizedDescription }
    }
    func forgetPlace() { (spot, spotProblem) = (nil, nil) }

    // MARK: Keeping

    /// Adds the page to the journal. True when there is nothing left to photograph.
    func keep(in context: ModelContext) async -> Bool {
        guard let page, let photo else { return false }
        isBusy = true
        defer { isBusy = false }
        guard let made = await Self.encode(page, photo.image) else { problem = "The page could not be saved."; return false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = JournalEntry(title: name.isEmpty ? subject.title : name, created: date, drillID: subject.drillID, seed: subject.seed, scene: subject.scene, page: made.page, photo: made.photo, thumbnail: made.small, corners: corners, evensLight: evensLight)
        entry.note = note
        entry.latitude = spot?.x
        entry.longitude = spot?.y
        context.insert(entry)
        do { try context.save() } catch { context.delete(entry); problem = "The page could not be saved. \(error.localizedDescription)"; return false }
        keptCount += 1
        if subjects.count == 1, entry.scene != nil || Course.drill(entry.drillID)?.page != nil { kept = entry; step = .feedback; return false }
        return skip()
    }

    /// On to the next drawing of the set. True when that was the last.
    func skip() -> Bool {
        guard index + 1 < subjects.count else { return true }
        index += 1
        (step, self.photo, page, note, spot, title) = (.source, nil, nil, "", nil, subject.title)
        return false
    }

    @concurrent static func encode(_ page: CGImage, _ photo: CGImage?) async -> (page: Data, photo: Data?, small: Data?)? {
        guard let p = PagePhoto.encode(page, quality: 0.88) else { return nil }
        return (p, photo.flatMap { PagePhoto.encode($0, quality: 0.8) }, PagePhoto.decode(p, maxSide: 560).flatMap { PagePhoto.encode($0, quality: 0.75) })
    }
}

/// The place of the device, asked once and only when the learner wants it in the journal.
enum Whereabouts {
    enum Failure: LocalizedError {
        case denied, notFound
        var errorDescription: String? {
            switch self {
            case .denied: "Vellum may not use your location. You can allow it in Settings, under Privacy."
            case .notFound: "Your location could not be found. The drawing can be kept without it."
            }
        }
    }

    static func now(patience: Duration = .seconds(12)) async throws -> V2 {
        try await withThrowingTaskGroup(of: V2.self) { group in
            group.addTask {
                for try await u in CLLocationUpdate.liveUpdates() {
                    if u.authorizationDenied || u.authorizationDeniedGlobally || u.authorizationRestricted { throw Failure.denied }
                    // A room is enough; a street is not needed.
                    if let l = u.location, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 150 { return V2(l.coordinate.latitude, l.coordinate.longitude) }
                }
                throw Failure.notFound
            }
            group.addTask {
                try await Task.sleep(for: patience)
                throw Failure.notFound
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw Failure.notFound }
            return first
        }
    }

    /// What the map calls this place, a street or a building.
    static func name(of p: V2) async -> String? {
        guard let items = try? await MKReverseGeocodingRequest(location: CLLocation(latitude: p.x, longitude: p.y))?.mapItems, let item = items.first else { return nil }
        return item.address?.shortAddress ?? item.name
    }
}
