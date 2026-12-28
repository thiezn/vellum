import Analysis
import Exercises
import Journal
import SwiftData
import SwiftUI

/// Moves around the studio from deep inside it.
struct Navigator {
    var path: Binding<[Route]>?
    func home() { path?.wrappedValue = [] }
    /// Goes to a place instead of the one that is open.
    func replace(_ r: Route) { if let path { path.wrappedValue = Array(path.wrappedValue.dropLast()) + [r] } }
}
extension EnvironmentValues { @Entry var navigator = Navigator() }

/// Shown when a drawing is recorded: that it was, what is known about this drill now, and where to go from here.
struct AfterDrill: View {
    struct Result: Identifiable {
        let id = UUID()
        /// Drawings that went into the journal just now.
        var kept = 0
        /// Nil when nobody has said yet how it felt.
        var feeling: Feeling?
    }

    let item: DrillItem
    let result: Result
    /// Records how it felt, for a drawing that was photographed without saying so.
    let record: (Feeling) -> Void
    let again: (_ fresh: Bool) -> Void
    @State private var said: Feeling?
    @Query private var records: [PracticeRecord]
    @Environment(\.navigator) private var navigator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let next = records.progress.after(item.drill), feeling = result.feeling ?? said
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 44)).foregroundStyle(Theme.sanguine).symbolEffect(.bounce, value: result.id).accessibilityHidden(true)
                    Text(result.kept > 0 ? (result.kept == 1 ? "In your journal" : "\(result.kept) drawings in your journal") : "Recorded").font(.studioTitle)
                    Text(item.title).foregroundStyle(Theme.quiet)
                }
                if feeling == nil {
                    VStack(spacing: 10) {
                        Text("How did it feel?").font(.headline)
                        HStack(spacing: 10) { ForEach(Feeling.allCases, id: \.self) { f in Button(f.title) { said = f; record(f) }.buttonStyle(.glass) } }
                    }
                }
                DrillHistory(drill: item.drill, isLinked: false)
                VStack(spacing: 10) {
                    Button { leave { navigator.replace(.drill(.fresh(next))) } } label: { choice("Next: \(next.title)", next.goal, "arrow.right") }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    Button { dismiss(); again(true) } label: { choice(item.scene == nil ? "Another attempt" : "Draw it again", item.scene == nil ? "The same exercise with something new to draw" : "The same scene once more", "arrow.clockwise") }.buttonStyle(.glass)
                    if item.scene == nil { Button { dismiss(); again(false) } label: { choice("Exactly this one again", "Compare it with your first drawing", "equal.square") }.buttonStyle(.glass) }
                    Button { leave(navigator.home) } label: { choice("Back to the studio", nil, "house") }.buttonStyle(.glass)
                }
                .frame(maxWidth: 420)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        #if os(macOS)
        .frame(width: 500, height: 640)
        #endif
        .overlay(alignment: .topTrailing) { Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass).padding(14).keyboardShortcut(.cancelAction) }
        .tint(Theme.sanguine)
        .presentationDetents([.large])
        .presentationBackground(Theme.paper)
    }

    private func leave(_ go: @escaping () -> Void) {
        dismiss()
        // The view under a sheet cannot be replaced while the sheet is still going away.
        Task { try? await Task.sleep(for: .milliseconds(450)); go() }
    }

    private func choice(_ title: String, _ detail: String?, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.footnote).opacity(0.85) }
            }
            .multilineTextAlignment(.leading).wraps()
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}

/// What was done before with this drill: the drawings, and how often and how it felt.
struct DrillHistory: View {
    let drill: Drill
    var isLinked = true
    @Query private var entries: [JournalEntry]
    @Query private var records: [PracticeRecord]

    init(drill: Drill, isLinked: Bool = true) {
        self.drill = drill
        self.isLinked = isLinked
        let id = drill.id
        _entries = Query(filter: #Predicate { $0.drillID == id }, sort: \.created, order: .reverse)
        _records = Query(filter: #Predicate { $0.drillID == id }, sort: \.date, order: .reverse)
    }

    var body: some View {
        if !entries.isEmpty || !records.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Your history with this one").font(.headline)
                if !entries.isEmpty {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .bottom, spacing: 14) {
                            ForEach(entries.prefix(20)) { e in
                                if isLinked { NavigationLink(value: Route.entry(e)) { HistoryPicture(entry: e) }.buttonStyle(.plain) } else { HistoryPicture(entry: e) }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.never)
                    .frame(height: 122)
                }
                ForEach(records.prefix(4)) { r in
                    HStack {
                        Text(r.date, format: .dateTime.day().month())
                        Text(Feeling(rawValue: r.feeling)?.title ?? "").foregroundStyle(r.feeling == Feeling.hard.rawValue ? Theme.sanguine : Theme.quiet)
                        Spacer()
                        Text("\(max(r.seeds.count, 1)) × , \(Duration.seconds(r.seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 1)))".replacing(" × ,", with: r.seeds.count > 1 ? " drawings," : " drawing,")).foregroundStyle(Theme.quiet)
                    }
                    .font(.subheadline)
                }
                if records.count > 4 { Text("and \(records.count - 4) more times").font(.footnote).foregroundStyle(Theme.quiet) }
            }
            .frame(maxWidth: 420, alignment: .leading)
        }
    }
}

private struct HistoryPicture: View {
    let entry: JournalEntry
    @State private var picture: CGImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let picture { Image(picture, scale: 1, label: Text("Your drawing")).resizable().scaledToFit().clipShape(.rect(cornerRadius: 2)).shadow(color: .black.opacity(0.18), radius: 3, y: 1) } else { RoundedRectangle(cornerRadius: 2).fill(Theme.card).aspectRatio(1, contentMode: .fit) }
            Text(entry.created, format: .dateTime.day().month()).font(.caption2).foregroundStyle(Theme.quiet)
        }
        .contentShape(.rect)
        .task(id: entry.thumbnail) { picture = await EntryCard.read(entry.thumbnail) }
        .accessibilityElement(children: .combine)
    }
}

/// Asks how it went. The answer steers what comes next.
struct Verdict: View {
    let drill: Drill
    let seconds: Double
    let count: Int
    let choose: (Feeling, Bool) -> Void
    @AppStorage("photographsAfterDrill") private var photographs = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            Text(count == 1 ? "One drawing done" : "\(count) drawings done").font(.studioTitle)
            Text("\(drill.title), \(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2)))").foregroundStyle(Theme.quiet)
            Text("How did it feel?").font(.headline)
            HStack(spacing: 12) {
                ForEach(Feeling.allCases, id: \.self) { f in
                    Button(f.title) { choose(f, photographs) }.buttonStyle(.glass).controlSize(.large)
                }
            }
            Text("Hard brings this drill back soon. The others open the next step.").font(.footnote).foregroundStyle(Theme.quiet).multilineTextAlignment(.center)
            Toggle(count == 1 ? "Then photograph it for my journal" : "Then photograph them for my journal", isOn: $photographs).frame(maxWidth: 330)
            Button("Do not record", role: .cancel) { dismiss() }.buttonStyle(.plain).foregroundStyle(Theme.quiet).font(.subheadline)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .presentationDetents([.medium])
        .presentationBackground(Theme.paper)
    }
}

/// The three sheets that follow a drawing, one after the other: how it felt, the photograph, and what comes next.
struct AfterDrawing: ViewModifier {
    let item: DrillItem
    @Binding var finished: (seconds: Double, seeds: [UInt64])?
    @Binding var capture: [CaptureSubject]
    let subjects: ([UInt64]) -> [CaptureSubject]
    let again: (Bool) -> Void
    @State private var said: Feeling?
    @State private var kept = 0
    /// What to show when the sheet that is open has gone.
    @State private var queued: [CaptureSubject] = []
    @State private var result: AfterDrill.Result?
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding { finished != nil } set: { if !$0 { finished = nil } }, onDismiss: {
                if !queued.isEmpty { capture = queued; queued = [] } else if said != nil { conclude() }
            }) {
                if let f = finished {
                    Verdict(drill: item.drill, seconds: f.seconds, count: f.seeds.count) { feeling, photographs in
                        save(feeling, f.seeds, f.seconds)
                        said = feeling
                        if photographs { queued = subjects(f.seeds) }
                        finished = nil
                    }
                }
            }
            .sheet(isPresented: Binding { !capture.isEmpty } set: { if !$0 { capture = [] } }, onDismiss: { if kept > 0 || said != nil { conclude() } }) {
                CaptureView(capture) { kept += 1 }
            }
            .sheet(item: $result) { r in
                AfterDrill(item: item, result: r, record: { save($0, [item.seed], 0) }, again: again)
            }
            #if DEBUG
            .task { if UserDefaults.standard.bool(forKey: "after") { result = AfterDrill.Result(kept: 1) } }
            #endif
    }

    private func conclude() {
        result = AfterDrill.Result(kept: kept, feeling: said)
        kept = 0
        said = nil
    }
    // Own drills count for the lesson they came from.
    private func save(_ f: Feeling, _ seeds: [UInt64], _ seconds: Double) { context.insert(PracticeRecord(drillID: item.drill.id, seeds: seeds, seconds: seconds, feeling: f.rawValue)) }
}
