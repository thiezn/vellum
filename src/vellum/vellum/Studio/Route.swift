import Exercises
import Journal
import SwiftUI

/// Every place in the studio that can be opened.
enum Route: Hashable {
    case topic(String), concept(String), drill(DrillItem), mix, lab(LabStarter), plate(PlateRecord), compare(String), journal, entry(JournalEntry)

    @ViewBuilder var destination: some View {
        switch self {
        case .topic(let id): if let t = Course.topic(id) { TopicView(topic: t) } else { missing }
        case .concept(let id): if let c = Course.concept(id) { ConceptView(concept: c) } else { missing }
        case .drill(let item): if item.drill.page != nil { PageDrillView(item) } else { DrillView(item) }
        case .mix: MixView()
        case .lab(let s): LabView(starter: s)
        case .plate(let p): PlateView(record: p)
        case .journal: JournalView()
        case .entry(let e): EntryView(entry: e)
        case .compare(let group): CompareView(group: group)
        }
    }

    private var missing: some View { ContentUnavailableView("This lesson is not in the course", systemImage: "questionmark.folder").background(Theme.paper) }
}
