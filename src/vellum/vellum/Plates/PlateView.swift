import Interaction
import Journal
import Renderer
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// A frozen view to draw from: the shaded picture, the outline and the construction, each on or off.
struct PlateView: View {
    let record: PlateRecord
    @State private var showsShading = true
    @State private var showsOutline = true
    @State private var showsConstruction = false
    @State private var layers: (outline: [Stroke], construction: [Stroke]) = ([], [])
    @State private var shaded: CGImage?
    @State private var problem: String?
    @State private var isRenaming = false
    @State private var name = ""
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let scene = record.scene {
                content(scene)
            } else {
                ContentUnavailableView("This plate cannot be read", systemImage: "exclamationmark.triangle", description: Text("Its scene data is damaged. You can delete it in the studio."))
            }
        }
        .background(Theme.paper)
        .navigationTitle(record.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem { Button("Rename", systemImage: "character.cursor.ibeam") { name = record.title; isRenaming = true } }
        }
        .alert("Rename plate", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if !name.trimmingCharacters(in: .whitespaces).isEmpty { record.title = name } }
        }
    }

    private func content(_ scene: SceneSpec) -> some View {
        VStack(spacing: 16) {
            GeometryReader { g in
                let aspect = scene.camera.frame.aspect, height = min(g.size.height, g.size.width / aspect)
                let frame = PlateFrame(rect: CGRect(x: 0, y: 0, width: height * aspect, height: height))
                ZStack {
                    Theme.paper
                    if showsShading, let shaded {
                        Image(shaded, scale: 1, label: Text("Shaded scene")).resizable().opacity(showsOutline || showsConstruction ? 0.55 : 1)
                    }
                    if showsConstruction { StrokeCanvas(strokes: layers.construction, frame: frame) }
                    if showsOutline { StrokeCanvas(strokes: layers.outline, frame: frame) }
                }
                .frame(width: height * aspect, height: height)
                .clipShape(.rect(cornerRadius: 4))
                // A plate is a sheet of paper: it stays light in dark mode.
                .environment(\.colorScheme, .light)
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
            HStack {
                Toggle("Shading", isOn: $showsShading)
                Toggle("Outline", isOn: $showsOutline)
                Toggle("Construction", isOn: $showsConstruction)
            }
            .toggleStyle(.button)
            .buttonStyle(.glass)
        }
        .padding()
        .task(id: record.sceneData) {
            layers = await Self.layers(scene)
            do {
                let height = 1100.0, renderer = try SceneRenderer()
                // A quick version first, then the fine one.
                for samples in [4, 160] {
                    shaded = try await renderer.image(of: scene, width: Int(height * scene.camera.frame.aspect), height: Int(height), samples: samples)
                }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    @concurrent private static func layers(_ scene: SceneSpec) async -> (outline: [Stroke], construction: [Stroke]) {
        let drawing = LineDrawing(ResolvedScene(scene))
        let lines = drawing.extractor.outlines() + drawing.extractor.intersections()
        let guide = PerspectiveGuide(scene, forms: Set(scene.forms.map(\.id)))
        return (drawing.visible(lines), guide.strokes(aspect: scene.camera.frame.aspect) + drawing.hidden(lines))
    }
}

#Preview("Plate") {
    if let record = try? PlateRecord(title: "Four solids, 50 mm", scene: .basicForms, thumbnail: nil) {
        NavigationStack { PlateView(record: record) }.frame(minWidth: 800, minHeight: 650)
    }
}
