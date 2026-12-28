import Interaction
import Journal
import Renderer
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// The perspective lab: a live scene that fills the window, with glass controls on top.
struct LabView: View {
    enum Panel: String, CaseIterable, Identifiable {
        case view, lens, guides, forms
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var symbol: String { switch self { case .view: "cube"; case .lens: "camera.aperture"; case .guides: "point.topleft.down.to.point.bottomright.curvepath"; case .forms: "square.on.circle" } }
    }

    let title: String
    @State private var model: LabModel
    @State private var interaction: LabInteraction
    @State private var panel: Panel?
    @State private var canvas = CGSize.zero
    @State private var controlsSize = CGSize.zero
    @State private var isFramed = false
    @State private var frozen: PlateRecord?
    @State private var problem: String?
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: String, scene: SceneSpec, panel: Panel? = nil, stepsBack: Bool = false) {
        self.title = title
        let m = LabModel(scene)
        m.stepsBack = stepsBack
        _model = State(initialValue: m)
        _interaction = State(initialValue: LabInteraction(m))
        _panel = State(initialValue: panel)
    }

    private var guided: Set<Int> { model.selection.map { [$0] } ?? [] }

    var body: some View {
        let guide = PerspectiveGuide(model.spec, forms: guided)
        let aspect = model.spec.camera.frame.aspect
        let far = model.stepsBack ? guide.points(within: 7, of: V2(aspect / 2, 0.5)) : []
        let frame = PlateFrame.fitting(canvas, free: freeArea, aspect: aspect, including: far)

        // The picture is an overlay, so that its size never influences the layout of the controls.
        Theme.paper.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if canvas.width > 8 {
                    picture(frame)
                    if !model.lines.isEmpty { StrokeCanvas(strokes: model.lines, frame: frame) }
                    GuideOverlay(spec: model.spec, selection: model.selection, tool: model.tool, frame: frame, guide: guide, showsHorizon: model.showsHorizon, showsConvergence: model.showsConvergence)
                }
            }
        }
        .clipped()
        .overlay {
            InputSurface { event in
                interaction.frame = frame
                interaction.handle(event)
            }
            .accessibilityElement()
            .accessibilityLabel("Scene")
            .accessibilityValue(summary(guide))
            .accessibilityAdjustableAction { model.edit { [d = $0] s in s.camera.orbit(yaw: d == .increment ? 0.2 : -0.2, pitch: 0) } }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            canvas = size
            guard size.height > 8 else { return }
            model.setAspect(size.width / size.height)
            if !isFramed { isFramed = true; model.frameIfCropped() }
        }
        .ignoresSafeArea()
        .overlay(alignment: width == .compact ? .bottom : .bottomTrailing) { controls(guide) }
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .focusedSceneValue(\.lab, model)
        .navigationDestination(item: $frozen) { PlateView(record: $0) }
        .alert("The scene cannot be shown", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {} message: { Text(problem ?? "") }
    }

    @ViewBuilder private func picture(_ frame: PlateFrame) -> some View {
        SceneView(model.spec, accent: Theme.sanguine) { problem = $0.localizedDescription }
            .opacity(model.look == .lines ? 0 : model.look == .both ? 0.45 : 1)
            .frame(width: frame.rect.width, height: frame.rect.height)
            .overlay { if model.stepsBack { Rectangle().stroke(Theme.ink.opacity(0.35), lineWidth: 1) } }
            .offset(x: frame.rect.minX, y: frame.rect.minY)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.stepsBack)
            .accessibilityHidden(true)
    }

    /// The canvas less the title bar and the controls.
    private var freeArea: CGRect {
        let top = 100.0
        return width == .compact
            ? CGRect(x: 0, y: top, width: canvas.width, height: canvas.height - top - controlsSize.height - 30)
            : CGRect(x: 0, y: top, width: canvas.width - (panel == nil ? 0 : controlsSize.width), height: canvas.height - top - 90)
    }

    private func summary(_ guide: PerspectiveGuide) -> String {
        let n = Set(guide.families.filter { $0.vanishing.point != nil }.map(\.axis)).count
        let name = model.selectedForm?.name ?? "Nothing"
        return "\(name) selected. \(n) vanishing point\(n == 1 ? "" : "s"). \(Int(model.spec.camera.focalLength)) millimetre lens, \(model.spec.camera.distance.formatted(.number.precision(.fractionLength(1)))) metres away."
    }

    // MARK: Controls

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo)
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Freeze", systemImage: "pencil.and.outline") { freeze() }
                .help("Keep this view as a reference plate to draw from")
        }
    }

    @ViewBuilder private func controls(_ guide: PerspectiveGuide) -> some View {
        GlassEffectContainer(spacing: 12) {
            VStack(alignment: width == .compact ? .center : .trailing, spacing: 12) {
                if let panel {
                    LabPanel(panel: panel, model: model, guide: guide)
                        .padding(18)
                        .frame(maxWidth: 380)
                        .glassEffect(.regular, in: .rect(cornerRadius: 28))
                        .transition(.opacity)
                }
                HStack(spacing: 4) {
                    ForEach(Panel.allCases) { p in
                        Button { withAnimation(reduceMotion ? nil : .snappy) { panel = panel == p ? nil : p } } label: {
                            VStack(spacing: 3) {
                                Image(systemName: p.symbol).font(.title3).frame(height: 24)
                                Text(p.title).font(.caption2)
                            }
                            .frame(width: 66, height: 50)
                            .foregroundStyle(panel == p ? Theme.sanguine : Theme.ink)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(panel == p ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .padding()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { controlsSize = $0 }
    }

    private func freeze() {
        do {
            let scene = model.spec
            let picture = PlateThumbnail.image(scene, height: 480)
            let record = try PlateRecord(title: "\(title), \(Int(scene.camera.focalLength)) mm", scene: scene, thumbnail: picture.flatMap(PlateThumbnail.encode))
            context.insert(record)
            try context.save()
            frozen = record
        } catch { problem = error.localizedDescription }
    }
}

// MARK: - Menu commands

extension FocusedValues {
    @Entry var lab: LabModel?
}

struct LabCommands: Commands {
    @FocusedValue(\.lab) private var lab

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { lab?.undo() }.keyboardShortcut("z").disabled(lab?.canUndo != true)
            Button("Redo") { lab?.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(lab?.canRedo != true)
        }
        CommandMenu("Scene") {
            Group {
                Button("One-Point Perspective") { lab?.setPicturePlane(.frontal) }.keyboardShortcut("1")
                Button("Two-Point Perspective") { lab?.setPicturePlane(.vertical) }.keyboardShortcut("2")
                Button("Three-Point Perspective") { lab?.setPicturePlane(.free) }.keyboardShortcut("3")
                Button("Orthographic On or Off") { lab?.toggleProjection() }.keyboardShortcut("4")
                Divider()
                Button("Show Vanishing Points Outside the Picture") { lab?.stepsBack.toggle() }.keyboardShortcut("b")
                Button("Frame Everything") { lab?.frameAll() }.keyboardShortcut("0")
                Divider()
                Button("Orbit Left") { lab?.edit { $0.camera.orbit(yaw: -0.1, pitch: 0) } }.keyboardShortcut(.leftArrow)
                Button("Orbit Right") { lab?.edit { $0.camera.orbit(yaw: 0.1, pitch: 0) } }.keyboardShortcut(.rightArrow)
                Button("Orbit Up") { lab?.edit { $0.camera.orbit(yaw: 0, pitch: 0.08) } }.keyboardShortcut(.upArrow)
                Button("Orbit Down") { lab?.edit { $0.camera.orbit(yaw: 0, pitch: -0.08) } }.keyboardShortcut(.downArrow)
                Divider()
            }
            .disabled(lab == nil)
            Button("Duplicate Form") { lab?.duplicateSelection() }.keyboardShortcut("d").disabled(lab?.selection == nil)
            Button("Delete Form") { lab?.deleteSelection() }.keyboardShortcut(.delete).disabled(lab?.selection == nil)
        }
    }
}

#Preview("Lab") {
    NavigationStack { LabView(title: "On its corner", scene: LabStarter.all[1].scene, panel: .view) }
        .frame(minWidth: 1100, minHeight: 760)
        .modelContainer(for: PlateRecord.self, inMemory: true)
}
