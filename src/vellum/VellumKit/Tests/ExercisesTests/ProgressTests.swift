import Exercises
import Foundation
import Testing

struct ProgressTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func beginnersStartWithForm() {
        let s = Progress([]).suggestion(now: now)
        #expect(s.drill.id == "form.strokes.1")
    }

    @Test func hardDrillsComeBack() {
        let s = Progress([Practised(drillID: "form.box.1", date: now.addingTimeInterval(-60), feeling: .hard)]).suggestion(now: now)
        #expect(s.drill.id == "form.box.1")
    }

    /// Following every suggestion visits the whole course, never before its prerequisites.
    @Test func suggestionsLeadThroughTheWholeCourse() {
        var history: [Practised] = [], seen: Set<String> = [], date = now
        let all = Course.concepts.flatMap(\.drills)
        for _ in all {
            let p = Progress(history), d = p.suggestion(now: date).drill
            let concept = Course.concept(d.conceptID)
            #expect(concept.map { p.missing($0).isEmpty } == true, "\(d.id) came too early")
            #expect(seen.insert(d.id).inserted, "\(d.id) twice")
            date += 600
            history.append(Practised(drillID: d.id, date: date, feeling: .right))
        }
        #expect(seen.count == all.count)
        #expect(Progress(history).suggestion(now: date).drill.id.hasPrefix("combined"))
    }

    @Test func theDailyMixIsStableForADay() {
        let calendar = Calendar(identifier: .gregorian), morning = calendar.startOfDay(for: now).addingTimeInterval(3600)
        let a = Progress([]).dailyMix(on: morning, calendar: calendar)
        let people: Set = ["figure", "portrait", "hands"], topics = a.map(\.drill.topicID)
        #expect(a.count == Set(topics).count && topics.count >= 2)
        // Once the basics are known, half of the mix is about people.
        let known = Course.concepts.filter { !people.contains(String($0.id.split(separator: ".")[0])) }.flatMap(\.drills).map { Practised(drillID: $0.id, date: now.addingTimeInterval(-200_000), feeling: .right) }
        let later = Progress(known).dailyMix(on: morning, calendar: calendar).map(\.drill.topicID)
        #expect(later.count == 4 && later.filter(people.contains).count == 2, "\(later)")
        let done = a.map { Practised(drillID: $0.drill.id, date: morning, feeling: .easy) }
        let b = Progress(done).dailyMix(on: morning.addingTimeInterval(7200), calendar: calendar)
        #expect(a.map(\.drill.id) == b.map(\.drill.id) && a.map(\.seed) == b.map(\.seed))
        // A single day may bring the same drills back for review, but not the whole week.
        #expect((1...6).contains { day in a.map(\.drill.id) != Progress(done).dailyMix(on: morning.addingTimeInterval(86_400 * Double(day)), calendar: calendar).map(\.drill.id) })
        #expect(a.map(\.seed) != Progress(done).dailyMix(on: morning.addingTimeInterval(86_400), calendar: calendar).map(\.seed))
    }
}
