import Exercises
import Foundation
import Geometry
import SceneCore
import StageEngine
import Testing
import simd

struct CourseTests {
    @Test func everyTopicIsComplete() {
        #expect(Course.topics.count == 8)
        for t in Course.topics {
            #expect(t.concepts.count >= 6, "\(t.id)")
            for c in t.concepts {
                #expect(c.drills.map(\.level) == [1, 2, 3], "\(c.id)")
                #expect(c.lookFor.count >= 3 && c.mistakes.count >= 3, "\(c.id)")
                #expect(c.drills.allSatisfy { !$0.goal.isEmpty && !$0.task.isEmpty && (!$0.stages.isEmpty || $0.page != nil) && $0.count > 0 && $0.minutes > 0 }, "\(c.id)")
            }
        }
        #expect(Set(Course.drills.map(\.id)).count == Course.drills.count)
    }

    /// Prerequisites exist and never form a circle, so that there is always something to begin with.
    @Test func prerequisitesLeadSomewhere() {
        func depth(_ id: String, _ path: [String]) -> Int? {
            guard let c = Course.concept(id), !path.contains(id) else { return nil }
            var most = 0
            for n in c.needs { guard let d = depth(n, path + [id]) else { return nil }; most = max(most, d + 1) }
            return most
        }
        for c in Course.concepts { #expect(depth(c.id, []) != nil, "\(c.id)") }
    }

    @Test(arguments: Course.drills.filter { $0.page == nil }) func variationsStayWithinTheLimits(_ d: Drill) {
        for seed in UInt64(1)...6 {
            let s = Generator.scene(d, seed: seed), c = Check(s, d)
            #expect(c.problems.isEmpty, "\(d.id) seed \(seed): \(c.problems) \(c.cost)")
            #expect(d.limits.focal.contains(s.camera.focalLength.rounded()) || d.limits.focal.lowerBound.rounded() == s.camera.focalLength)
        }
    }

    /// Boards differ in number, length and spacing, some in direction, and never lie through each other.
    @Test func boardsAreNeverTheSameExercise() throws {
        let d = try #require(Course.drill("form.lines.1")), all = (UInt64(1)...40).map { Generator.scene(d, seed: $0) }
        #expect(Set(all.map(\.forms.count)).count >= 4)
        #expect(all.contains { s in Set(s.forms.map { $0.shape.size.x > $0.shape.size.z }).count == 2 })
        for s in all {
            #expect(!d.showsShadows)
            for (i, a) in s.forms.enumerated() { for b in s.forms.dropFirst(i + 1) {
                let q = a.transform.inversePoint(b.transform.position), room = (a.shape.size + b.shape.size) / 2
                #expect(abs(q.x) > room.x || abs(q.z) > room.z, "seed \(s.seed): \(a.name) and \(b.name)")
            } }
            // The lamp is never in the picture.
            if case .lamp(let at, let r, _)? = s.lights.first?.kind { #expect(distance(at, s.camera.position) > r) }
        }
    }

    @Test func somethingAlwaysComesAfter() throws {
        let first = try #require(Course.drill("form.lines.1"))
        let done = Progress([Practised(drillID: first.id, date: .now, feeling: .right)])
        #expect(done.after(first).id == "form.lines.2")
        for d in Course.drills.prefix(30) { #expect(Progress(Course.drills.map { Practised(drillID: $0.id, date: .now, feeling: .easy) }).after(d).id != d.id) }
    }

    /// Every page can be made from any seed, stays on its sheet, and is never twice the same.
    @Test(arguments: PageTask.allCases) func pagesAreVariedAndStayOnTheSheet(_ t: PageTask) {
        #expect(Course.drills.contains { $0.page == t })
        #expect(t.example(seed: 3) == t.example(seed: 3) && t.example(seed: 3) != t.example(seed: 4))
        for seed in UInt64(1)...30 {
            let s = t.example(seed: seed), p = s.flatMap(\.points).map(\.position)
            #expect(s.count > 8 && p.allSatisfy { $0.x > 0.03 && $0.y > 0.03 && $0.x < PageTask.aspect - 0.03 && $0.y < 0.97 }, "\(t) \(seed)")
        }
    }

    @Test(arguments: Course.drills.filter { $0.page == nil }) func seedsAreReproducibleAndVaried(_ d: Drill) throws {
        let a = Generator.scene(d, seed: 7), b = Generator.scene(d, seed: 7), other = Generator.scene(d, seed: 8)
        #expect(a == b)
        #expect(a != other)
        let copy = try JSONDecoder().decode(SceneSpec.self, from: JSONEncoder().encode(a))
        #expect(copy == a)
    }
}
