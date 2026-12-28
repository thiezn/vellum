import Interaction
import Journal
import Renderer
import Geometry
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// A frozen view to draw from: the shaded picture, the outline and the construction, each on or off.
struct PlateView: View {
    let record: PlateRecord
    @State private var showsShading = false
    @State private var showsTone = true
    @ChosenMarks private var marks
    @State private var showsOutline = true
    @State private var showsConstruction = false
    @State private var layers: (outline: [Stroke], construction: [Stroke], tone: [Stroke], lights: [Stroke]) = ([], [], [], [])
    @State private var shaded: CGImage?
    @State private var problem: String?
    @State private var isRenaming = false
    @State private var isCapturing = false
    @State private var overlay: OverlaySubject?
    @State private var name = ""
    @Environment(\.horizontalSizeClass) private var width

    #if DEBUG
    /// Launch arguments for screenshots: -construction YES
    init(record: PlateRecord) {
        self.record = record
        if UserDefaults.standard.bool(forKey: "construction") { _showsConstruction = State(initialValue: true) }
    }
    #endif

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
            if PaperOverlay.isAvailable, let scene = record.scene { ToolbarItem { Button("On my paper", systemImage: "camera.viewfinder") { overlay = OverlaySubject(title: record.title, scene: scene, kinds: StageKind.standard(for: scene)) } } }
            if let scene = record.scene { ToolbarItem { ExportMenu(subject: ExportSubject(title: record.title, scene: scene, kinds: StageKind.standard(for: scene))) } }
            ToolbarItem { Button("Photograph my drawing", systemImage: "camera") { isCapturing = true } }
            ToolbarItem { Button("Rename", systemImage: "character.cursor.ibeam") { name = record.title; isRenaming = true } }
        }
        .paperOverlay($overlay)
        .sheet(isPresented: $isCapturing) { CaptureView([CaptureSubject(title: record.title, scene: record.scene)]) }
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
                        Image(shaded, scale: 1, label: Text("Shaded scene")).resizable().opacity(showsOutline || showsConstruction || showsTone ? 0.55 : 1)
                    }
                    DrawingView([DrawingLayer(layers.lights, opacity: showsTone && marks.medium.lights != nil ? 1 : 0, tint: marks.medium.lights), DrawingLayer(layers.tone, opacity: showsTone ? 1 : 0), DrawingLayer(layers.outline, opacity: showsOutline ? 1 : 0)], medium: marks.medium, aspect: aspect, showsPaper: !showsShading || shaded == nil) { problem = $0.localizedDescription }
                    if showsConstruction { StrokeCanvas(strokes: layers.construction, frame: frame, ink: Theme.bluePencil, scale: 1.7) }
                }
                .frame(width: height * aspect, height: height)
                .clipShape(.rect(cornerRadius: 4))
                // A plate is a sheet of paper: it stays light in dark mode.
                .environment(\.colorScheme, .light)
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.quiet) }
            MarksMenu(medium: $marks.medium, hatch: $marks.hatch, showsHatch: showsTone)
            HStack {
                Toggle("Outline", systemImage: "scribble.variable", isOn: $showsOutline)
                Toggle("Tone", systemImage: "line.3.horizontal", isOn: $showsTone)
                Toggle("Render", systemImage: "circle.lefthalf.filled", isOn: $showsShading)
                Toggle("Construction", systemImage: "point.topleft.down.to.point.bottomright.curvepath", isOn: $showsConstruction)
            }
            .toggleStyle(OnOffStyle(isCompact: width == .compact))
        }
        .padding()
        .onChange(of: marks.hatch) { _, h in Task { layers = await Self.layers(scene, h) } }
        .task(id: record.sceneData) {
            layers = await Self.layers(scene, marks.hatch)
            do {
                let height = 1100.0, renderer = try SceneRenderer()
                // A quick version first, then the fine one.
                for samples in [4, 160] {
                    shaded = try await renderer.image(of: scene, width: Int(height * scene.camera.frame.aspect), height: Int(height), samples: samples)
                }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    @concurrent private static func layers(_ scene: SceneSpec, _ hatch: HatchStyle) async -> (outline: [Stroke], construction: [Stroke], tone: [Stroke], lights: [Stroke]) {
        let b = StageBuilder(scene, hatch: hatch)
        return (b.stage(.contour).strokes, b.buildingLines(), b.fullTone(), b.lights())
    }
}

#Preview("Plate") {
    if let record = try? PlateRecord(title: "Four solids, 50 mm", scene: .basicForms, thumbnail: nil) {
        NavigationStack { PlateView(record: record) }.frame(minWidth: 800, minHeight: 650)
    }
}
