import Journal
import Interaction
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// The way in: scenes to explore and the plates kept from them.
struct StudioView: View {
    enum Route: Hashable { case lab(LabStarter), plate(PlateRecord) }
    @State private var path: [Route]
    @Query(sort: \PlateRecord.created, order: .reverse) private var plates: [PlateRecord]
    @Environment(\.modelContext) private var context

    init() {
        #if DEBUG
        // Lets screenshots start at a given screen: -open lab:two
        let open = UserDefaults.standard.string(forKey: "open")?.split(separator: ":").map(String.init) ?? []
        if open.first == "lab", let s = LabStarter.all.first(where: { $0.id == open.last }) { _path = State(initialValue: [.lab(s)]); return }
        #endif
        _path = State(initialValue: [])
    }

    #if DEBUG
    /// Launch arguments for screenshots, such as -look lines -medium charcoal -show zones,rays -values 3 -day YES
    private static func prepare(_ m: LabModel) {
        let d = UserDefaults.standard, show = d.string(forKey: "show")?.split(separator: ",").map(String.init) ?? []
        if let l = d.string(forKey: "look").flatMap(LabModel.Look.init) { m.look = l }
        if let x = Medium.all.first(where: { $0.id == d.string(forKey: "medium") }) { m.medium = x }
        if d.integer(forKey: "select") > 0 { m.selection = d.integer(forKey: "select") }
        if d.bool(forKey: "day") { m.setDaylight(true) }
        m.valueSteps = d.integer(forKey: "values")
        m.showsCrossContours = show.contains("contours")
        m.showsEdges = show.contains("edges")
        m.showsLightRays = show.contains("rays")
        m.showsZones = show.contains("zones")
        if d.bool(forKey: "plain") { m.showsHorizon = false; m.showsConvergence = false }
    }
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Perspective").font(.studioTitle)
                        Text("Move around a scene, see where its lines meet, then draw it on paper.").foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 20, alignment: .top)], spacing: 20) {
                        ForEach(LabStarter.all) { s in
                            NavigationLink(value: Route.lab(s)) { StarterCard(starter: s) }.buttonStyle(.plain)
                        }
                    }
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
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .lab(let s):
                    #if DEBUG
                    LabView(title: s.title, scene: s.scene, panel: UserDefaults.standard.string(forKey: "panel").flatMap(LabView.Panel.init), stepsBack: UserDefaults.standard.bool(forKey: "back"), setUp: Self.prepare)
                    #else
                    LabView(title: s.title, scene: s.scene)
                    #endif
                case .plate(let p): PlateView(record: p)
                }
            }
        }
    }

    @ViewBuilder private var plateSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your plates").font(.cardTitle)
            if plates.isEmpty {
                Text("Freeze a view in any scene and it is kept here to draw from.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: 16, alignment: .top)], spacing: 16) {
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

private struct StarterCard: View {
    let starter: LabStarter
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScenePreview(scene: starter.scene)
                .aspectRatio(4 / 3, contentMode: .fit)
                .background(Theme.ink.opacity(0.035))
                .clipShape(.rect(cornerRadius: 14))
            Text(starter.title).font(.cardTitle)
            Text(starter.idea).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
        }
        .contentShape(.rect)
        #if os(iOS)
        .hoverEffect(.lift)
        #endif
        .accessibilityElement(children: .combine)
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
            Text(record.created, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

#Preview { StudioView().modelContainer(for: PlateRecord.self, inMemory: true) }
