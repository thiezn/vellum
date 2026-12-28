import Geometry
import SceneCore
import StageEngine

/// The whole curriculum.
public enum Course {
    public static let topics: [Topic] = [form, perspective, light, composition, figure, portrait, hands, drapery]
    public static let concepts: [Concept] = topics.flatMap(\.concepts)
    public static let drills: [Drill] = concepts.flatMap(\.drills) + combined
    private static let byID = Dictionary(uniqueKeysWithValues: drills.map { ($0.id, $0) })
    private static let conceptByID = Dictionary(uniqueKeysWithValues: concepts.map { ($0.id, $0) })

    public static func drill(_ id: String) -> Drill? { byID[id] }
    public static func concept(_ id: String) -> Concept? { conceptByID[id] }
    public static func topic(_ id: String) -> Topic? { topics.first { $0.id == id } }

    static func topic(_ id: String, _ title: String, _ symbol: String, _ summary: String, _ concepts: [Concept]) -> Topic {
        Topic(id: id, title: title, summary: summary, symbol: symbol, concepts: concepts.map { $0.within(id) })
    }

    static func drill(_ title: String, _ setup: Setup, _ stages: [StageKind], _ count: Int, _ minutes: Int, goal: String, task: String, _ limit: (inout Limits) -> Void = { _ in }) -> Drill {
        var l = Limits()
        limit(&l)
        return Drill(id: "", title: title, level: 1, goal: goal, task: task, setup: setup, limits: l, stages: stages, count: count, minutes: minutes)
    }

    /// A page to fill. The example shows about as many as fit on A4.
    static func page(_ title: String, _ task: PageTask, _ minutes: Int, goal: String, task text: String) -> Drill {
        Drill(id: "", title: title, level: 1, goal: goal, task: text, setup: .page(task), limits: Limits(), stages: [], count: 1, minutes: minutes)
    }

    static func concept(_ id: String, _ title: String, _ idea: String, look: [String], mistakes: [String], needs: [String] = [], explore: [Overlay] = [], _ drills: Drill...) -> Concept {
        Concept(id: id, title: title, idea: idea, lookFor: look, mistakes: mistakes, needs: needs, explore: explore, drills: drills)
    }
}

private extension Concept {
    /// Completes the ids, which are written without their topic.
    func within(_ topic: String) -> Concept {
        var c = self
        c.id = "\(topic).\(id)"
        c.needs = needs.map { $0.contains(".") ? $0 : "\(topic).\($0)" }
        for i in c.drills.indices {
            c.drills[i].id = "\(c.id).\(i + 1)"
            c.drills[i].level = i + 1
        }
        return c
    }
}
