import Exercises
import Interaction
import Renderer
import Geometry
import SceneCore
import StageEngine
import SwiftUI

extension LabModel {
    /// Turns on what a lesson wants to show.
    func show(_ overlays: [Overlay]) {
        showsHorizon = overlays.contains(.horizon)
        showsConvergence = overlays.contains(.convergence)
        showsHiddenEdges = overlays.contains(.hidden)
        showsCrossContours = overlays.contains(.crossContours)
        showsEdges = overlays.contains(.edges)
        showsLightRays = overlays.contains(.light)
        showsZones = overlays.contains(.zones)
        valueSteps = overlays.contains(.values) ? 3 : 0
    }
}

/// A small live scene inside a page: turn it, move its forms, switch the lesson's overlay on and off.
struct SceneExplorer: View {
    @State private var model: LabModel
    @State private var interaction: LabInteraction
    @State private var isShowing = true
    @State private var isFramed = false
    @State private var problem: String?
    @State private var isLarge = false
    @State private var size = CGSize.zero
    @Environment(\.dismiss) private var dismiss
    let overlays: [Overlay]
    /// Whether this one fills the window, opened from a small one that shares its scene.
    private let fills: Bool

    init(scene: SceneSpec, overlays: [Overlay]) {
        let m = LabModel(scene)
        m.show(overlays)
        self.overlays = overlays
        fills = false
        _model = State(initialValue: m)
        _interaction = State(initialValue: LabInteraction(m))
    }

    private init(large model: LabModel, overlays: [Overlay], isShowing: Bool) {
        self.overlays = overlays
        fills = true
        _model = State(initialValue: model)
        _interaction = State(initialValue: LabInteraction(model))
        _isShowing = State(initialValue: isShowing)
        _isFramed = State(initialValue: true)
    }

    var body: some View {
        let guide = PerspectiveGuide(model.spec, forms: overlays.contains(.convergence) ? model.selection.map { [$0] } ?? [] : [])
        GeometryReader { g in
            let frame = PlateFrame(rect: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                if g.size.height > 8 {
                    SceneView(model.spec, accent: Theme.sanguine, values: model.valueSteps > 1 ? model.study.values : nil) { problem = $0.localizedDescription }
                    if !model.study.hidden.isEmpty { StrokeCanvas(strokes: model.study.hidden, frame: frame, scale: 1.6) }
                    StudyOverlay(study: model.study, spec: model.spec, selectedLight: model.selectedLight, showsLamps: isShowing && overlays.contains(.light), frame: frame)
                    GuideOverlay(spec: model.spec, selection: model.selection, tool: .move, frame: frame, guide: guide, showsHorizon: model.showsHorizon, showsConvergence: model.showsConvergence, showsHandles: false)
                }
                InputSurface { event in
                    interaction.frame = frame
                    interaction.showsLamps = overlays.contains(.light)
                    interaction.showsHandles = false
                    interaction.handle(event)
                }
                .accessibilityElement()
                .accessibilityLabel("Scene to explore")
                .accessibilityHint("Drag to turn, pinch to come closer, drag a form to move it")
                .accessibilityAdjustableAction { model.edit { [d = $0] s in s.camera.orbit(yaw: d == .increment ? 0.2 : -0.2, pitch: 0) } }
                if !model.study.zones.isEmpty { CalloutLabels(callouts: model.study.zones.map(\.callout), frame: frame, free: frame.rect.insetBy(dx: 0, dy: 10)) }
            }
            .onChange(of: g.size, initial: true) { _, size in
                self.size = size
                guard size.height > 8 else { return }
                model.setView(aspect: size.width / size.height)
                if !isFramed { isFramed = true; model.frameIfCropped() }
            }
        }
        .environment(\.colorScheme, .light)
        // Back from the large view, which shaped the picture to its own size.
        .onAppear { if size.height > 8 { model.setView(aspect: size.width / size.height) } }
        #if DEBUG
        .task { if !fills, UserDefaults.standard.bool(forKey: "explorerFull") { try? await Task.sleep(for: .seconds(1)); isLarge = true } }
        #endif
        .navigationDestination(isPresented: $isLarge) {
            SceneExplorer(large: model, overlays: overlays, isShowing: isShowing).ignoresSafeArea(edges: .bottom).navigationTitle("Explore")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                if model.canUndo { Button("Start again", systemImage: "arrow.counterclockwise") { while model.canUndo { model.undo() } } }
                if !overlays.isEmpty {
                    Button(isShowing ? "Hide the lesson" : "Show the lesson", systemImage: isShowing ? "eye" : "eye.slash") { isShowing.toggle(); model.show(isShowing ? overlays : []) }
                }
                Button(fills ? "Back to the page" : "Fill the window", systemImage: fills ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { if fills { dismiss() } else { isLarge = true } }
                    .keyboardShortcut(fills ? .cancelAction : KeyboardShortcut("f", modifiers: [.command, .control, .shift]))
                    .help(fills ? "Back to the page" : "Fill the window with this scene")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .padding(10)
        }
        .overlay(alignment: .top) { if let problem { Text(problem).font(.footnote).padding(8).background(Theme.paper, in: .rect(cornerRadius: 8)).padding() } }
    }
}
