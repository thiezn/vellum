import Exercises
import Journal
import Geometry
import SceneCore
import SwiftData
import SwiftUI

/// One concept: a scene to turn around, a short explanation, and three drills.
struct ConceptView: View {
    let concept: Concept
    private let scene: SceneSpec
    @Query private var records: [PracticeRecord]
    @Environment(\.horizontalSizeClass) private var width

    init(concept: Concept) {
        self.concept = concept
        scene = Generator.scene(concept.drills[0], seed: 1)
    }

    var body: some View {
        let progress = records.progress
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if width == .compact {
                    explorer.frame(height: 320)
                    text(progress)
                } else {
                    HStack(alignment: .top, spacing: 28) {
                        explorer.frame(minWidth: 320, idealWidth: 640, maxWidth: .infinity).frame(height: 470)
                        text(progress).frame(width: 360)
                    }
                }
                if concept.id == "light.hatching" { HatchStyles() }
                Text("Drills").font(.studioSection)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 440), spacing: 20, alignment: .top)], alignment: .leading, spacing: 24) {
                    ForEach(concept.drills) { d in
                        NavigationLink(value: Route.drill(.fresh(d))) { DrillCard(drill: d, isDone: progress.isDone(d)) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1400, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
        .navigationTitle(concept.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if concept.drills[0].page == nil { ToolbarItem { NavigationLink(value: Route.lab(LabStarter(id: concept.id, title: concept.title, idea: "", scene: scene, overlays: concept.explore, drillID: concept.drills[0].id))) { Label("Open in the lab", systemImage: "arrow.up.left.and.arrow.down.right") } } }
        }
    }

    /// The scene to turn around, or an example of a page that is to be filled.
    @ViewBuilder private var explorer: some View {
        if concept.drills[0].page != nil { DrillPreview(drill: concept.drills[1]).padding(12).sheetOfPaper().clipShape(.rect(cornerRadius: 18)) } else {
            SceneExplorer(scene: scene, overlays: concept.explore).clipShape(.rect(cornerRadius: 18))
        }
    }

    private func text(_ progress: Exercises.Progress) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(concept.title).font(.studioTitle)
            Text(concept.idea).fixedSize(horizontal: false, vertical: true)
            section("Look for", concept.lookFor, "eye", Theme.bluePencil)
            section("Common mistakes", concept.mistakes, "exclamationmark.triangle", Theme.sanguine)
            let needs = concept.needs.compactMap(Course.concept)
            if !needs.isEmpty {
                HStack(spacing: 8) {
                    Text("Builds on").font(.subheadline).foregroundStyle(Theme.quiet)
                    ForEach(needs) { c in NavigationLink(c.title, value: Route.concept(c.id)).font(.subheadline).buttonStyle(.bordered) }
                }
            }
        }
    }

    private func section(_ title: String, _ lines: [String], _ symbol: String, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(colour)
            ForEach(lines, id: \.self) { Text($0).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct DrillCard: View {
    let drill: Drill
    let isDone: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PaperCard { DrillPreview(drill: drill) }
            HStack {
                Text(drill.title).font(.cardTitle)
                Spacer()
                if isDone { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.sanguine).accessibilityLabel("Done") }
            }
            Text(drill.goal).font(.subheadline).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading)
            Text("Level \(drill.level) · \(drill.page != nil ? "A page" : drill.count == 1 ? "1 drawing" : "\(drill.count) drawings") in \(drill.minutes) minutes").font(.caption).foregroundStyle(Theme.quiet)
        }
        .cardHover()
        .accessibilityElement(children: .combine)
    }
}
