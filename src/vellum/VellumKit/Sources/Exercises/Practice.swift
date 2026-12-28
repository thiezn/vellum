import Foundation
import Geometry
import SceneCore

/// How a drill felt. The learner decides, not the app.
public enum Feeling: Int, Codable, Sendable, CaseIterable {
    case hard, right, easy
    public var title: String { switch self { case .hard: "Hard"; case .right: "About right"; case .easy: "Easy" } }
}

/// One finished drill or set.
public struct Practised: Hashable, Sendable {
    public var drillID: String
    public var date: Date
    public var feeling: Feeling
    public init(drillID: String, date: Date, feeling: Feeling) {
        self.drillID = drillID
        self.date = date
        self.feeling = feeling
    }
}

/// Reads the practice history: what is mastered, what comes next, and what today's mix is.
public struct Progress: Sendable {
    private let last: [String: Practised]

    public init(_ history: [Practised]) {
        last = Dictionary(history.map { ($0.drillID, $0) }) { $0.date > $1.date ? $0 : $1 }
    }

    /// Done, and not too hard the last time.
    public func isDone(_ d: Drill) -> Bool { last[d.id].map { $0.feeling != .hard } ?? false }
    public func lastTime(_ d: Drill) -> Practised? { last[d.id] }
    /// Levels done, 0 to 3.
    public func level(_ c: Concept) -> Int { c.drills.prefix { isDone($0) }.count }
    public func missing(_ c: Concept) -> [Concept] { c.needs.compactMap(Course.concept).filter { level($0) == 0 } }

    /// The next step in a concept, or nil when all levels are done.
    public func next(in c: Concept) -> Drill? { c.drills.first { !isDone($0) } }

    /// The next drill in a topic: the first concept that is ready and not finished, one level at a time across the topic.
    public func next(in t: Topic) -> Drill? {
        for level in 0..<3 {
            for c in t.concepts where self.level(c) == level && missing(c).isEmpty { return c.drills[level] }
        }
        return nil
    }

    /// Where to go when a drill is done: the next level of its concept, then the next concept of its topic, then whatever has waited longest.
    public func after(_ d: Drill, now: Date = .now) -> Drill {
        let options = [Course.concept(d.conceptID).flatMap(next(in:)), Course.topic(d.topicID).flatMap(next(in:)), suggestion(now: now).drill] + Course.topics.map(next(in:)) + Course.combined
        return options.compactMap(\.self).first { $0.id != d.id } ?? d
    }

    public struct Suggestion: Hashable, Sendable {
        public var drill: Drill
        public var reason: String
    }

    /// What to draw next. Stays with something that was hard, otherwise moves to the topic that has waited longest.
    public func suggestion(now: Date = .now) -> Suggestion {
        if let recent = last.values.max(by: { $0.date < $1.date }), recent.feeling == .hard, let d = Course.drill(recent.drillID) {
            return Suggestion(drill: d, reason: "This one was hard last time. A new variation will help.")
        }
        func waited(_ t: Topic) -> TimeInterval { t.concepts.flatMap(\.drills).compactMap { last[$0.id]?.date }.max().map { now.timeIntervalSince($0) } ?? .infinity }
        let open = Course.topics.enumerated().filter { next(in: $0.element) != nil }
        // Form comes first for a beginner, because the other topics build on it.
        if let t = open.max(by: { (waited($0.element), -$0.offset) < (waited($1.element), -$1.offset) })?.element, let d = next(in: t) {
            let c = Course.concept(d.conceptID)
            return Suggestion(drill: d, reason: last.isEmpty ? "A good place to begin." : d.level == 1 ? "New in \(t.title): \(c?.title.lowercased() ?? "")." : "One step up in \(c?.title.lowercased() ?? t.title).")
        }
        let day = Int(now.timeIntervalSince1970 / 86_400)
        return Suggestion(drill: Course.combined[day % Course.combined.count], reason: "You have done every drill. Put it all together.")
    }

    /// Four drills for a day, the same all day long: two from the fundamentals and two from figure, portrait and hands.
    /// What comes next in some topics, review in others.
    public func dailyMix(on date: Date, calendar: Calendar = .current) -> [(drill: Drill, seed: UInt64)] {
        let c = calendar.dateComponents([.year, .month, .day], from: date), start = calendar.startOfDay(for: date)
        let day = UInt64(c.year! * 10_000 + c.month! * 100 + c.day!)
        var rng = SeededRandom(seed: day)
        // Only what was done before today counts, so that finishing a drill does not change the mix.
        let before = Progress(last.values.filter { $0.date < start })
        // A topic whose first lessons still need others has nothing to offer yet. The fundamentals take its place.
        func isOpen(_ t: Topic) -> Bool { before.next(in: t) != nil || t.concepts.flatMap(\.drills).contains(where: before.isDone) }
        let people = Course.topics.filter { ["figure", "portrait", "hands"].contains($0.id) }.shuffled(using: &rng).filter(isOpen).prefix(2)
        let basics = Course.topics.filter { !["figure", "portrait", "hands"].contains($0.id) }.shuffled(using: &rng).filter(isOpen)
        let today = Set((people + basics.prefix(4 - people.count)).map(\.id))
        return Course.topics.filter { today.contains($0.id) }.enumerated().compactMap { i, t in
            let review = t.concepts.flatMap(\.drills).filter(before.isDone), fresh = before.next(in: t)
            let wantsReview = rng.chance(0.4), seed = rng.next() >> 40
            let pick = wantsReview && !review.isEmpty ? rng.pick(review) : fresh ?? (review.isEmpty ? nil : rng.pick(review))
            return pick.map { ($0, seed + UInt64(i)) }
        }
    }
}
