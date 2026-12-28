import Exercises
import Journal
import SwiftData
import SwiftUI

extension Array where Element == PracticeRecord {
    var progress: Exercises.Progress {
        Exercises.Progress(map { Practised(drillID: $0.drillID, date: $0.date, feeling: Feeling(rawValue: $0.feeling) ?? .right) })
    }
}

/// One topic: its concepts as drawings, in the order in which they build on each other.
struct TopicView: View {
    let topic: Topic
    @Query private var records: [PracticeRecord]
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let progress = records.progress, next = progress.next(in: topic)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(topic.title).font(.studioTitle)
                    Text(topic.summary).foregroundStyle(Theme.quiet)
                }
                if let next {
                    NavigationLink(value: Route.drill(.fresh(next))) {
                        HStack(spacing: 16) {
                            DrillPreview(drill: next).frame(width: 92, height: 70).sheetOfPaper().clipShape(.rect(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Next: \(next.title)").font(.cardTitle)
                                Text(next.goal).font(.subheadline).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Theme.ink.opacity(0.04), in: .rect(cornerRadius: 18))
                        .cardHover()
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 300 : width == .compact ? 158 : 215, maximum: typeSize.isAccessibilitySize ? 440 : 320), spacing: 18, alignment: .top)], alignment: .leading, spacing: 24) {
                    ForEach(topic.concepts) { c in
                        NavigationLink(value: Route.concept(c.id)) { card(c, progress) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1400, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
        .navigationTitle(topic.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func card(_ c: Concept, _ progress: Exercises.Progress) -> some View {
        let missing = progress.missing(c)
        return VStack(alignment: .leading, spacing: 8) {
            PaperCard { DrillPreview(drill: c.drills[min(progress.level(c), 2)]) }
            Text(c.title).font(.cardTitle).multilineTextAlignment(.leading).wraps()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                LevelMarks(level: progress.level(c))
                // Nothing is locked: this only says what would help.
                if let m = missing.first { Text("after \(m.title.lowercased())").font(.caption).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading).wraps() }
            }
        }
        .cardHover()
        .accessibilityElement(children: .combine)
    }
}
