import Analysis
import Exercises
import Geometry
import Journal
import MapKit
import SwiftData
import SwiftUI

/// The learner's own drawings, by time, by exercise and by place.
struct JournalView: View {
    enum Order: String, CaseIterable { case time = "Time", exercises = "Exercises", places = "Places" }
    @Query(sort: \JournalEntry.created, order: .reverse) private var entries: [JournalEntry]
    @State private var order = Order.time
    @State private var isAdding = false
    @State private var film: FilmSubject?

    init() {
        #if DEBUG
        if let o = UserDefaults.standard.string(forKey: "order").flatMap({ Order(rawValue: $0.capitalized) }) { _order = State(initialValue: o) }
        #endif
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("Your journal is empty", systemImage: "book.closed")
                } description: {
                    Text("Photograph a drawing and it is kept here with its exercise, so that you can see yourself improve.")
                } actions: { Button("Add a drawing", systemImage: "camera") { isAdding = true }.buttonStyle(.glassProminent) }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        Picker("Order", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 380, alignment: .leading)
                        switch order {
                        case .time: byTime
                        case .exercises: byExercise
                        case .places: PlacesView(entries: entries)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 1400, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Journal")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { ToolbarItem { Button("Add a drawing", systemImage: "plus") { isAdding = true }.keyboardShortcut("n", modifiers: [.command, .shift]) } }
        .sheet(isPresented: $isAdding) { CaptureView([.free]) }
        .sheet(item: $film) { TimeLapseView(subject: $0) }
        #if DEBUG
        .task(id: entries.count) { if entries.count > 10, UserDefaults.standard.bool(forKey: "film") { film = Self.kinds(entries).first?.kinds.first.map { FilmSubject(title: $0.title, entries: $0.entries) } } }
        #endif
    }

    // MARK: Time

    private var byTime: some View {
        let months = Dictionary(grouping: entries) { Calendar.current.dateInterval(of: .month, for: $0.created)?.start ?? $0.created }
        return ForEach(months.keys.sorted(by: >), id: \.self) { m in
            VStack(alignment: .leading, spacing: 12) {
                Text(m, format: .dateTime.month(.wide).year()).font(.studioSection)
                EntryGrid(entries: months[m] ?? [])
            }
        }
    }

    // MARK: Exercises

    struct Kind: Identifiable { var id: String, title: String, entries: [JournalEntry] }
    struct Family: Identifiable { var id: String, title: String, symbol: String, kinds: [Kind] }

    /// Topics in the order of the course, then what belongs to no drill. Entries from old to new.
    static func kinds(_ entries: [JournalEntry]) -> [Family] {
        let old = Array(entries.reversed()), byConcept = Dictionary(grouping: old.filter { Course.drill($0.drillID) != nil }, by: \.conceptID)
        var out = Course.topics.compactMap { t -> Family? in
            let kinds = t.concepts.compactMap { c in byConcept[c.id].map { Kind(id: c.id, title: c.title, entries: $0) } }
            return kinds.isEmpty ? nil : Family(id: t.id, title: t.title, symbol: t.symbol, kinds: kinds)
        }
        let known = Set(out.flatMap(\.kinds).flatMap(\.entries).map(\.persistentModelID)), rest = old.filter { !known.contains($0.persistentModelID) }
        // Combined exercises have no concept; plates and free drawings have no drill.
        let combined = Dictionary(grouping: rest.filter { Course.drill($0.drillID) != nil }, by: \.drillID).sorted { $0.key < $1.key }.map { Kind(id: $0.key, title: Course.drill($0.key)?.title ?? $0.key, entries: $0.value) }
        if !combined.isEmpty { out.append(Family(id: "combined", title: "Combined exercises", symbol: "square.stack.3d.up", kinds: combined)) }
        let free = rest.filter { Course.drill($0.drillID) == nil }
        if !free.isEmpty { out.append(Family(id: "free", title: "Other drawings", symbol: "scribble.variable", kinds: [Kind(id: "free", title: "Plates and free drawings", entries: free)])) }
        return out
    }

    private var byExercise: some View {
        ForEach(Self.kinds(entries)) { g in
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(g.title, systemImage: g.symbol).font(.studioSection)
                    Spacer()
                    let all = g.kinds.flatMap(\.entries).sorted { $0.created < $1.created }
                    if g.kinds.count > 1 { filmButton("All of \(g.title.lowercased())", all, title: g.title) }
                }
                ForEach(g.kinds) { k in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(k.title).font(.cardTitle)
                            Text(span(k.entries)).font(.subheadline).foregroundStyle(Theme.quiet)
                            Spacer()
                            if k.entries.count > 1 { filmButton("Time-lapse", k.entries, title: k.title) }
                        }
                        ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14) { ForEach(k.entries) { e in EntryCard(entry: e).frame(width: 150) } }.padding(.vertical, 4) }.scrollIndicators(.hidden).scrollClipDisabled()
                    }
                }
            }
        }
    }

    private func filmButton(_ label: String, _ entries: [JournalEntry], title: String) -> some View {
        Button(label, systemImage: "film") { film = FilmSubject(title: title, entries: entries) }.buttonStyle(.glass).controlSize(.small)
    }

    private func span(_ e: [JournalEntry]) -> String {
        guard let a = e.first?.created, let b = e.last?.created else { return "" }
        let days = Calendar.current.dateComponents([.day], from: a, to: b).day ?? 0
        return e.count == 1 ? "1 drawing" : days < 1 ? "\(e.count) drawings on one day" : "\(e.count) drawings in \(Duration.seconds(Double(days) * 86400).formatted(.units(allowed: [.days, .weeks], width: .wide, maximumUnitCount: 1)))"
    }
}

/// Cards in as many columns as fit.
struct EntryGrid: View {
    let entries: [JournalEntry]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 210), spacing: 18, alignment: .top)], alignment: .leading, spacing: 20) { ForEach(entries) { EntryCard(entry: $0) } }
    }
}

struct EntryCard: View {
    let entry: JournalEntry
    @State private var picture: CGImage?
    @State private var asksToDelete = false
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationLink(value: Route.entry(entry)) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(1, contentMode: .fit).overlay(alignment: .bottomLeading) {
                    if let picture { Image(picture, scale: 1, label: Text(entry.title)).resizable().scaledToFit().clipShape(.rect(cornerRadius: 2)).shadow(color: .black.opacity(0.18), radius: 4, y: 2) } else { RoundedRectangle(cornerRadius: 2).fill(Theme.card) }
                }
                Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? 3 : 1).multilineTextAlignment(.leading)
                Text(entry.created, format: .dateTime.day().month().year()).font(.caption).foregroundStyle(Theme.quiet)
            }
            .cardHover()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .task(id: entry.thumbnail) { picture = await Self.read(entry.thumbnail) }
        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { asksToDelete = true } }
        .confirmationDialog("Delete this drawing from the journal?", isPresented: $asksToDelete, titleVisibility: .visible) { Button("Delete", role: .destructive) { context.delete(entry) } } message: { Text("The photo in it is deleted too.") }
    }

    @concurrent static func read(_ data: Data?) async -> CGImage? { data.flatMap { PagePhoto.decode($0) } }
}

/// Where the drawings were made: a map, and a row for every place.
private struct PlacesView: View {
    let entries: [JournalEntry]
    @Query private var names: [PlaceName]
    @Environment(\.modelContext) private var context
    @State private var camera = MapCameraPosition.automatic
    @State private var renaming: Place?
    @State private var newName = ""

    private var located: [JournalEntry] { entries.filter { $0.place != nil } }

    /// A stored name counts for every group whose middle is near it.
    private func stored(_ p: Place) -> PlaceName? {
        names.map { ($0, Place.distance(p.centre, V2($0.latitude, $0.longitude))) }.filter { $0.1 < 200 }.min { $0.1 < $1.1 }?.0
    }

    var body: some View {
        let located = located, places = Place.clusters(located.compactMap(\.place)), without = entries.count - located.count
        if places.isEmpty {
            ContentUnavailableView("No places yet", systemImage: "map", description: Text("Switch on Keep the place when you add a drawing. It stays off until you do.")).frame(maxWidth: .infinity, minHeight: 320)
        } else {
            Map(position: $camera) {
                ForEach(places) { p in
                    Annotation(stored(p)?.name ?? "", coordinate: CLLocationCoordinate2D(latitude: p.centre.x, longitude: p.centre.y)) {
                        Text("\(p.members.count)").font(.headline).foregroundStyle(.white).padding(10).background(Theme.sanguine, in: .circle).overlay { Circle().stroke(.white, lineWidth: 2) }
                            .accessibilityLabel("\(p.members.count) drawings")
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .frame(height: 300)
            .clipShape(.rect(cornerRadius: 18))
            ForEach(places) { p in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(stored(p)?.name ?? "Unnamed place").font(.studioSection)
                        Text(p.members.count == 1 ? "1 drawing" : "\(p.members.count) drawings").font(.subheadline).foregroundStyle(Theme.quiet)
                        Spacer()
                        Button("Rename", systemImage: "character.cursor.ibeam") { newName = stored(p)?.name ?? ""; renaming = p }.buttonStyle(.glass).controlSize(.small)
                    }
                    EntryGrid(entries: p.members.map { located[$0] })
                }
                .task(id: p.id) {
                    guard stored(p) == nil, let n = await Whereabouts.name(of: p.centre), stored(p) == nil else { return }
                    context.insert(PlaceName(name: n, latitude: p.centre.x, longitude: p.centre.y))
                }
            }
            .alert("Name this place", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
                TextField("Kitchen table", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    let n = newName.trimmingCharacters(in: .whitespaces)
                    guard let p = renaming, !n.isEmpty else { return }
                    if let s = stored(p) { s.name = n } else { context.insert(PlaceName(name: n, latitude: p.centre.x, longitude: p.centre.y)) }
                }
            }
            if without > 0 { Text(without == 1 ? "1 drawing has no place." : "\(without) drawings have no place.").font(.footnote).foregroundStyle(Theme.quiet) }
        }
    }
}
