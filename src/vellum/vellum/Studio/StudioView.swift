import Exercises
import Journal
import Geometry
import SceneCore
import SwiftData
import SwiftUI

/// The studio: what to draw next, the topics, the labs and the learner's own work.
struct StudioView: View {
    @State private var path: [Route]
    @State private var showsCredits = false
    @Query(sort: \PlateRecord.created, order: .reverse) private var plates: [PlateRecord]
    @Query(sort: \OwnDrill.created, order: .reverse) private var own: [OwnDrill]
    @Query private var records: [PracticeRecord]
    @Query(sort: \JournalEntry.created, order: .reverse) private var entries: [JournalEntry]
    @State private var isAdding = false
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    init() {
        #if DEBUG
        _path = State(initialValue: Self.launchPath)
        #else
        _path = State(initialValue: [])
        #endif
    }

    #if DEBUG
    /// Lets screenshots start at a given screen: -open lab:two, topic:form, concept:form.box, drill:form.box.1, mix
    private static var launchPath: [Route] {
        let open = UserDefaults.standard.string(forKey: "open")?.split(separator: ":").map(String.init) ?? []
        guard let kind = open.first, let id = open.last else { return [] }
        switch kind {
        case "lab": return LabStarter.all.first { $0.id == id }.map { [.lab($0)] } ?? []
        case "topic": return [.topic(id)]
        case "concept": return [.concept(id)]
        case "drill": return Course.drill(id).map { [.drill(DrillItem($0, seed: UInt64(max(UserDefaults.standard.integer(forKey: "seed"), 1))))] } ?? []
        case "mix": return [.mix]
        case "journal": return [.journal]
        case "compare": return [.compare("lab." + id)]
        default: return []
        }
    }
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    if width == .compact { VStack(spacing: 14) { suggestion; mix } } else {
                        HStack(spacing: 20) { suggestion; mix.frame(width: 270) }.frame(height: typeSize.isAccessibilitySize ? 420 : 280)
                    }
                    topics
                    journal
                    labs
                    if !own.isEmpty { ownDrills }
                    plateSection
                }
                .padding(24)
                .frame(maxWidth: 1400, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.paper)
            .navigationTitle("Vellum")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem { Button("Credits", systemImage: "info.circle") { showsCredits = true } } }
            .sheet(isPresented: $showsCredits) { CreditsView() }
            .sheet(isPresented: $isAdding) { CaptureView([.free]) }
            #if os(macOS)
            .focusedSceneValue(\.addsDrawing, $isAdding)
            .sheet(isPresented: Binding { PhoneImport.shared.arrived != nil } set: { if !$0 { PhoneImport.shared.arrived = nil } }) { CaptureView([.free], picture: PhoneImport.shared.arrived) }
            #endif
            .navigationDestination(for: Route.self) { $0.destination }
            #if DEBUG
            .onChange(of: entries.count) { _, n in if n == 11, UserDefaults.standard.string(forKey: "open") == "entry", let e = entries.first(where: { !$0.note.isEmpty }) { path = [.entry(e)] } }
            #endif
        }
        .environment(\.navigator, Navigator(path: $path))
        #if os(macOS)
        .receivesPhonePictures()
        #endif
    }

    // MARK: What to draw next

    private var suggestion: some View {
        let s = records.progress.suggestion()
        return NavigationLink(value: Route.drill(.fresh(s.drill))) {
            let layout = width == .compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 24))
            layout {
                PaperCard { DrillPreview(drill: s.drill, seed: 2) }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Draw next").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sanguine)
                    Text(s.drill.title).font(.studioTitle).multilineTextAlignment(.leading).minimumScaleFactor(0.7)
                    Text(s.drill.goal).multilineTextAlignment(.leading).wraps()
                    Text(s.reason).font(.subheadline).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading).wraps()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.card, in: .rect(cornerRadius: 22))
            .cardHover()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var mix: some View {
        let mix = records.progress.dailyMix(on: .now), done = Set(records.filter { Calendar.current.isDateInToday($0.date) }.map(\.drillID)), n = mix.count { done.contains($0.drill.id) }
        return NavigationLink(value: Route.mix) {
            VStack(alignment: .leading, spacing: 10) {
                if width == .compact {
                    HStack(spacing: 10) { ForEach(mix, id: \.drill.id) { preview($0.drill, $0.seed) } }
                } else {
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(0..<2) { row in GridRow { ForEach(mix.dropFirst(row * 2).prefix(2), id: \.drill.id) { preview($0.drill, $0.seed) } } }
                    }
                    .frame(maxHeight: .infinity)
                }
                Text("Today's mix").font(.cardTitle)
                Text(n == mix.count ? "All done for today." : "Four drills from different topics. \(n) of \(mix.count) done.").font(.subheadline).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading).wraps()
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 22))
            .cardHover()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func preview(_ d: Drill, _ seed: UInt64) -> some View { DrillPreview(drill: d, seed: seed).padding(3).aspectRatio(4 / 3, contentMode: .fit).sheetOfPaper().clipShape(.rect(cornerRadius: 6)) }

    // MARK: Topics

    /// The drawing that stands for each topic.
    private static let covers = ["form": "form.objects.1", "perspective": "perspective.places.2", "light": "light.shadows.3", "composition": "composition.thumbnails.1", "figure": "figure.connect.2", "portrait": "portrait.features.2", "hands": "hands.fingers.1", "drapery": "drapery.swing.1"]

    private var topics: some View {
        let progress = records.progress
        return VStack(alignment: .leading, spacing: 14) {
            Text("Topics").font(.studioSection)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: (width == .compact ? 2 : 4) / (typeSize.isAccessibilitySize ? 2 : 1)), alignment: .leading, spacing: 22) {
                ForEach(Course.topics) { t in
                    let done = t.concepts.reduce(0) { $0 + progress.level($1) }, all = t.concepts.count * 3
                    NavigationLink(value: Route.topic(t.id)) {
                        VStack(alignment: .leading, spacing: 8) {
                            PaperCard { if let d = Course.drill(Self.covers[t.id] ?? "") { DrillPreview(drill: d, seed: 4) } }
                            Label(t.title, systemImage: t.symbol).font(.cardTitle)
                            Text(t.summary).font(.subheadline).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading).wraps()
                            ProgressView(value: Double(done), total: Double(all)).tint(Theme.sanguine).accessibilityLabel("\(done) of \(all) drills done")
                        }
                        .cardHover()
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Journal

    private var journal: some View {
        VStack(alignment: .leading, spacing: 14) {
            let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            row {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Journal").font(.studioSection)
                    Text(entries.isEmpty ? "Photograph what you draw. The app straightens the page and keeps it with its exercise." : entries.count == 1 ? "1 drawing" : "\(entries.count) drawings").foregroundStyle(Theme.quiet)
                }
                if !typeSize.isAccessibilitySize { Spacer() }
                Button("Add a drawing", systemImage: "camera") { isAdding = true }.buttonStyle(.glass)
                if !entries.isEmpty { NavigationLink("Open", value: Route.journal).buttonStyle(.glass) }
            }
            if !entries.isEmpty {
                ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 16) { ForEach(entries.prefix(12)) { EntryCard(entry: $0).frame(width: 140) } }.padding(.vertical, 6) }.scrollIndicators(.hidden).scrollClipDisabled()
            }
        }
    }

    // MARK: Labs

    private var labs: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Open lab").font(.studioSection)
                Text("Build a scene, move the eye and the light, and freeze what you want to draw.").foregroundStyle(Theme.quiet)
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(LabStarter.all) { s in
                        NavigationLink(value: Route.lab(s)) {
                            VStack(alignment: .leading, spacing: 6) {
                                PaperCard { ScenePreview(scene: s.scene) }
                                Text(s.title).font(.cardTitle)
                                Text(s.idea).font(.subheadline).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading)
                            }
                            .frame(width: 220)
                            .cardHover()
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    // MARK: Own work

    private var ownDrills: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your drills").font(.studioSection)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 158, maximum: 260), spacing: 16, alignment: .top)], alignment: .leading, spacing: 18) {
                ForEach(own) { o in
                    if let scene = o.scene, let base = Course.drill(o.basedOn) {
                        NavigationLink(value: Route.drill(DrillItem(own: o.title, scene: scene, basedOn: base))) {
                            VStack(alignment: .leading, spacing: 6) {
                                PaperCard { ScenePreview(scene: scene, showsGuide: false) }
                                Text(o.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            }
                            .cardHover()
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { context.delete(o) } }
                    }
                }
            }
        }
    }

    private var plateSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your plates").font(.studioSection)
            if plates.isEmpty {
                Text("Freeze a view in the lab and it is kept here to draw from.").foregroundStyle(Theme.quiet)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 158, maximum: 240), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(plates) { p in
                        NavigationLink(value: Route.plate(p)) { PlateCard(record: p) }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { context.delete(p) } }
                    }
                }
            }
        }
    }
}

private struct PlateCard: View {
    let record: PlateRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let data = record.thumbnail, let image = PlateThumbnail.decode(data) {
                    Image(image, scale: 1, label: Text(record.title)).resizable().scaledToFill()
                } else {
                    Image(systemName: "pencil.and.outline").font(.largeTitle).foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 140)
            .clipShape(.rect(cornerRadius: 10))
            Text(record.title).font(.subheadline).lineLimit(1)
            Text(record.created, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(Theme.quiet)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

#Preview { StudioView().modelContainer(for: JournalSchema.models, inMemory: true) }
