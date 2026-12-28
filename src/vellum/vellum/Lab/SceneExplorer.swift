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
    let overlays: [Overlay]
    private let start: SceneSpec

    init(scene: SceneSpec, overlays: [Overlay]) {
        let m = LabModel(scene)
        m.show(overlays)
        start = scene
        self.overlays = overlays
        _model = State(initialValue: m)
        _interaction = State(initialValue: LabInteraction(m))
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
                guard size.height > 8 else { return }
                model.setView(aspect: size.width / size.height)
                if !isFramed { isFramed = true; model.frameIfCropped() }
            }
        }
        .environment(\.colorScheme, .light)
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                if model.canUndo { Button("Start again", systemImage: "arrow.counterclockwise") { while model.canUndo { model.undo() } } }
                if !overlays.isEmpty {
                    Button(isShowing ? "Hide the lesson" : "Show the lesson", systemImage: isShowing ? "eye" : "eye.slash") { isShowing.toggle(); model.show(isShowing ? overlays : []) }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .padding(10)
        }
        .overlay(alignment: .top) { if let problem { Text(problem).font(.footnote).padding(8).background(Theme.paper, in: .rect(cornerRadius: 8)).padding() } }
    }
}
