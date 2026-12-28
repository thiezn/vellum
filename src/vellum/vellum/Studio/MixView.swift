import Exercises
import Journal
import SwiftData
import SwiftUI

/// Today's mix: one drill from every topic, the same all day.
struct MixView: View {
    @Query private var records: [PracticeRecord]

    var body: some View {
        let mix = records.progress.dailyMix(on: .now), today = Set(records.filter { Calendar.current.isDateInToday($0.date) }.map(\.drillID))
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Today's mix").font(.studioTitle)
                    Text("One drill from every topic. About \(mix.reduce(0) { $0 + $1.drill.minutes }) minutes.").foregroundStyle(Theme.quiet)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 440), spacing: 20, alignment: .top)], alignment: .leading, spacing: 24) {
                    ForEach(mix, id: \.drill.id) { m in
                        NavigationLink(value: Route.drill(DrillItem(m.drill, seed: m.seed))) { DrillCard(drill: m.drill, isDone: today.contains(m.drill.id)) }.buttonStyle(.plain)
                    }
                }
                Text("Everything at once").font(.studioSection)
                Text("Longer exercises that use several topics together.").foregroundStyle(Theme.quiet)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 440), spacing: 20, alignment: .top)], alignment: .leading, spacing: 24) {
                    ForEach(Course.combined) { d in
                        NavigationLink(value: Route.drill(.fresh(d))) { DrillCard(drill: d, isDone: records.progress.isDone(d)) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1400, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
        .navigationTitle("Today's mix")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
