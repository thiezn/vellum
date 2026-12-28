import Exercises
import Figure
import Interaction
import Journal
import Renderer
import Geometry
import SceneCore
import StageEngine
import SwiftData
import SwiftUI
import simd

/// A lab: a live scene that fills the window, with glass controls on top.
struct LabView: View {
    enum Panel: String, CaseIterable, Identifiable {
        case figure, drape, view, lens, guides, forms, light, study, frame
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var symbol: String { switch self { case .figure: "figure.arms.open"; case .drape: "tshirt"; case .view: "cube"; case .lens: "camera.aperture"; case .guides: "point.topleft.down.to.point.bottomright.curvepath"; case .forms: "square.on.circle"; case .light: "lightbulb"; case .study: "circle.lefthalf.filled"; case .frame: "crop" } }
    }

    let starter: LabStarter
    private var title: String { starter.title }
    @State private var model: LabModel
    @State private var interaction: LabInteraction
    @State private var panel: Panel?
    @State private var drapery = Drapery()
    @State private var canvas = CGSize.zero
    @State private var controlsSize = CGSize.zero
    @State private var isFramed = false
    @State private var frozen: PlateRecord?
    @State private var problem: String?
    @State private var isNaming = false
    @State private var name = ""
    @State private var note: String?
    @ChosenMarks private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(starter: LabStarter, panel: Panel? = nil) {
        self.starter = starter
        let m = LabModel(starter.scene)
        m.show(starter.overlays)
        var panel = panel
        #if DEBUG
        Self.prepare(m)
        panel = UserDefaults.standard.string(forKey: "panel").flatMap(Panel.init) ?? panel
        #endif
        _model = State(initialValue: m)
        _interaction = State(initialValue: LabInteraction(m))
        _panel = State(initialValue: panel)
    }

    /// Figures get their own panel; the guides are about straight edges, which a figure or a cloth has none of.
    private var panels: [Panel] {
        let hasFigure = model.spec.forms.contains { $0.shape.isFigure }, hasEdges = model.spec.forms.contains { !$0.shape.isFigure && !Drapery.isCloth($0) && !["Seat", "Hook"].contains($0.name) }
        let isPart = model.spec.forms.contains { if case .figure(let f) = $0.shape { f.part != .body } else { false } }
        return Panel.allCases.filter { $0 == .figure ? hasFigure : $0 == .drape ? !isPart : $0 == .guides ? hasEdges || model.spec.forms.isEmpty : true }
    }

    private var guided: Set<Int> { model.selection.map { [$0] } ?? [] }

    var body: some View {
        let guide = PerspectiveGuide(model.spec, forms: guided)
        let aspect = model.spec.camera.frame.aspect
        let isLighting = panel == .light, isFraming = panel == .frame, showsHandles = ![.light, .study, .frame, .drape].contains(panel)
        // Stepping back also brings lamps outside the picture into reach.
        let lamps = isLighting ? LabInteraction.lamps(model.spec).flatMap { [$0.place, $0.foot].compactMap(\.self) }.filter { distance($0, V2(aspect / 2, 0.5)) < 4 } : []
        let far = model.stepsBack ? guide.points(within: 7, of: V2(aspect / 2, 0.5)) + lamps : []
        let frame = PlateFrame.fitting(canvas, free: freeArea, aspect: aspect, including: far)

        // The picture is an overlay, so that its size never influences the layout of the controls.
        Theme.paper.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if canvas.width > 8 {
                    picture(frame)
                    if !model.study.hidden.isEmpty { StrokeCanvas(strokes: model.study.hidden, frame: frame) }
                    StudyOverlay(study: model.study, spec: model.spec, selectedLight: model.selectedLight, showsLamps: isLighting, frame: frame)
                    GuideOverlay(spec: model.spec, selection: model.selection, tool: model.tool, frame: frame, guide: guide, showsHorizon: model.showsHorizon && !isFraming, showsConvergence: model.showsConvergence && !isFraming, showsHandles: showsHandles)
                    if showsHandles { FigureOverlay(model: model, pulled: interaction.pulled, frame: frame) }
                    if let v = model.viewfinder { FinderOverlay(finder: v, frame: frame, showsThirds: model.showsThirds, showsDiagonals: model.showsDiagonals, isEditing: isFraming) }
                }
            }
        }
        .clipped()
        .overlay {
            InputSurface { event in
                interaction.frame = frame
                interaction.showsLamps = isLighting
                interaction.showsHandles = showsHandles
                interaction.showsFinder = isFraming
                interaction.handle(event)
            }
            .accessibilityElement()
            .accessibilityLabel("Scene")
            .accessibilityValue(summary(guide))
            .accessibilityAdjustableAction { model.edit { [d = $0] s in s.camera.orbit(yaw: d == .increment ? 0.2 : -0.2, pitch: 0) } }
        }
        .overlay { if !model.study.zones.isEmpty { CalloutLabels(callouts: model.study.zones.map(\.callout), frame: frame, free: freeArea) } }
        .overlay(alignment: .topLeading) {
            if let i = model.inspected {
                let p = frame.view(i.place)
                Circle().stroke(.white, lineWidth: 3).stroke(Theme.sanguine, lineWidth: 1.8).frame(width: 14, height: 14).offset(x: p.x - 7, y: p.y - 7).allowsHitTesting(false).accessibilityHidden(true)
                PartCard(title: i.answer.title, path: i.answer.path, note: i.answer.note) { model.inspect(at: nil) }
                    .padding(.top, freeArea.minY + 10).padding(.horizontal, 16)
            }
        }
        // The picture is on paper and stays light, and so do the marks on it.
        .environment(\.colorScheme, .light)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            canvas = size
            guard size.height > 8 else { return }
            model.setView(aspect: size.width / size.height)
            if !isFramed {
                isFramed = true
                model.frameIfCropped()
            }
            show(placing)
            #if DEBUG
            if panel == .frame { model.placeViewfinder() }
            #endif
        }
        .task(id: freeArea) { await slide() }
        .onAppear { model.medium = marks.medium; model.hatch = marks.hatch }
        .onChange(of: model.medium) { marks.medium = $1 }
        .onChange(of: model.hatch) { marks.hatch = $1 }
        .ignoresSafeArea()
        .overlay(alignment: width == .compact ? .bottom : .bottomTrailing) { controls(guide) }
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .focusedSceneValue(\.lab, model)
        #if DEBUG && os(macOS)
        .task { await act() }
        #endif
        #if DEBUG
        // Screenshots of the whole path from lab to plate: -freeze YES
        .task {
            let d = UserDefaults.standard
            guard d.bool(forKey: "freeze") || d.bool(forKey: "keep") else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            if d.bool(forKey: "freeze") { freeze(); return }
            // -keep YES: two versions and an own drill, as if made by hand.
            keepVersion()
            model.edit { $0.camera.orbit(yaw: 0.5, pitch: -0.12) }
            keepVersion()
            keepAsDrill()
        }
        #endif
        .navigationDestination(item: $frozen) { PlateView(record: $0) }
        .alert("Keep as my drill", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Keep") { keepAsDrill() }
        } message: { Text("You get the same steps as in the drill it came from, for the scene as it is now.") }
        .alert(note ?? "", isPresented: Binding { note != nil } set: { if !$0 { note = nil } }) {}
        .alert("The scene cannot be shown", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {} message: { Text(problem ?? "") }
    }

    @ViewBuilder private func picture(_ frame: PlateFrame) -> some View {
        ZStack {
            SceneView(model.spec, accent: Theme.sanguine, values: model.valueSteps > 1 ? model.study.values : nil, isResting: drapery.progress != nil) { problem = $0.localizedDescription }
                .opacity(model.look == .lines ? 0 : model.look == .both ? 0.55 : 1)
            if model.look != .shaded {
                DrawingView([DrawingLayer(model.study.lights, tint: model.medium.lights), DrawingLayer(model.study.tone), DrawingLayer(model.study.shadowEdges, opacity: 0.8), DrawingLayer(model.study.lines)], medium: model.medium, aspect: model.spec.camera.frame.aspect, showsPaper: model.look == .lines) { problem = $0.localizedDescription }
            }
        }
            .frame(width: frame.rect.width, height: frame.rect.height)
            .overlay { if model.stepsBack { Rectangle().stroke(Theme.ink.opacity(0.35), lineWidth: 1) } }
            .offset(x: frame.rect.minX, y: frame.rect.minY)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.stepsBack)
            .accessibilityHidden(true)
    }

    /// How far the middle of the free area lies from the middle of the canvas, in canvas heights.
    private var shift: V2 {
        guard canvas.height > 8, panel != nil, controlsSize != .zero, !model.stepsBack else { return .zero }
        return V2(canvas.width / 2 - freeArea.midX, canvas.height / 2 - freeArea.midY) / canvas.height
    }

    /// Slides the picture out from under a panel that opens.
    private func slide() async {
        guard canvas.height > 8 else { return }
        let start = (shift: model.shift, zoom: model.zoom), goal = placing
        guard distance(start.shift, goal.shift) > 1e-4 || abs(start.zoom - goal.zoom) > 1e-4 else { return }
        if !reduceMotion {
            for k in 1..<16 {
                let t = Double(k) / 16, ease = t * t * (3 - 2 * t)
                show((mix(start.shift, goal.shift, t: ease), start.zoom + (goal.zoom - start.zoom) * ease))
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
        show(goal)
    }

    /// Where the picture should be for the controls that are open now.
    private var placing: (shift: V2, zoom: Double) {
        guard canvas.height > 8, !model.stepsBack else { return (.zero, 1) }
        let h = canvas.height, f = freeArea
        return model.fitting(from: V2(f.minX, f.minY) / h, to: V2(f.maxX, f.maxY) / h, shift: shift)
    }
    private func show(_ p: (shift: V2, zoom: Double)) { model.setView(aspect: canvas.width / canvas.height, shift: p.shift, zoom: p.zoom) }

    /// The canvas less the title bar and the controls. Beside the panel in a wide window, above it in a tall one.
    private var freeArea: CGRect {
        let top = 100.0
        return width == .compact || canvas.width < canvas.height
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
        ToolbarItem {
            Button("Keep as my drill", systemImage: "square.and.arrow.down") { name = "\(title), my version"; isNaming = true }
                .help("Keep this scene as your own drill, with its steps")
        }
    }

    @ViewBuilder private func controls(_ guide: PerspectiveGuide) -> some View {
        GlassEffectContainer(spacing: 12) {
            VStack(alignment: width == .compact ? .center : .trailing, spacing: 12) {
                if let panel {
                    Group {
                        if panel == .frame { FramePanel(model: model, group: group, keep: keepVersion) } else { LabPanel(panel: panel, model: model, guide: guide, drapery: drapery, room: width == .compact ? canvas.height * 0.46 : canvas.height - 260) }
                    }
                        .padding(18)
                        .frame(maxWidth: 380)
                        .glassEffect(.regular.tint(Theme.paper.opacity(0.6)), in: .rect(cornerRadius: 28))
                        .transition(.opacity)
                }
                HStack(spacing: 4) {
                    ForEach(panels) { p in
                        Button { withAnimation(reduceMotion ? nil : .snappy) { panel = panel == p ? nil : p } } label: {
                            VStack(spacing: 3) {
                                Image(systemName: p.symbol).font(.title3).frame(height: 24)
                                Text(p.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(width: width == .compact ? 39 : 66, height: 50)
                            .foregroundStyle(Theme.ink)
                            .fontWeight(panel == p ? .bold : .regular)
                            .background { if panel == p { Capsule().fill(Theme.sanguine.opacity(0.22)).padding(.vertical, -2) } }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        // Like a tab bar, it stays small; a long press shows the name large.
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .accessibilityShowsLargeContentViewer { Label(p.title, systemImage: p.symbol) }
                        .accessibilityAddTraits(panel == p ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .glassEffect(.regular.tint(Theme.paper.opacity(0.6)).interactive(), in: .capsule)
            }
        }
        .padding()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { controlsSize = $0 }
    }

    /// Versions kept from the same start belong together.
    private var group: String { "lab.\(starter.id)" }

    private func keepVersion() {
        do {
            let scene = model.framed
            context.insert(try PlateRecord(title: title, scene: scene, thumbnail: PlateThumbnail.image(scene, height: 480, showsGuide: false).flatMap(PlateThumbnail.encode), group: group))
            try context.save()
        } catch { problem = error.localizedDescription }
    }

    private func keepAsDrill() {
        let title = name.trimmingCharacters(in: .whitespaces)
        do {
            context.insert(try OwnDrill(title: title.isEmpty ? "\(self.title), my version" : title, basedOn: starter.drillID ?? "form.objects.1", scene: model.framed))
            try context.save()
            note = "Kept under Your drills in the studio."
        } catch { problem = error.localizedDescription }
    }

    #if DEBUG
    /// Launch arguments for screenshots, such as -look lines -medium chalks -hatch crossed -show zones,rays -values 3 -day YES
    private static func prepare(_ m: LabModel) {
        let d = UserDefaults.standard
        if let show = d.string(forKey: "show") { m.show(show.split(separator: ",").compactMap { Overlay(rawValue: $0 == "contours" ? "crossContours" : $0 == "rays" ? "light" : String($0)) }) }
        if let l = d.string(forKey: "look").flatMap(LabModel.Look.init) { m.look = l }
        if d.integer(forKey: "select") > 0 { m.selection = d.integer(forKey: "select") }
        if d.bool(forKey: "day") { m.setDaylight(true) }
        if d.bool(forKey: "lock") { m.locked = [.hand(.left), .foot(.right)] }
        if d.integer(forKey: "values") > 0 { m.valueSteps = d.integer(forKey: "values") }
        m.stepsBack = d.bool(forKey: "back")
        if d.bool(forKey: "plain") { m.showsHorizon = false; m.showsConvergence = false }
    }
    #endif

    #if DEBUG && os(macOS)
    /// The scenes of the App Store preview that play in the lab.
    private func act() async {
        let demo = Demo.shared
        guard let scene = demo.name, starter.id != "" else { return }
        while canvas.height < 9 { await demo.rest(0.05) }
        await demo.rest(0.6)
        func touch(_ e: CanvasEvent) { interaction.frame = PlateFrame(rect: CGRect(origin: .zero, size: canvas)); interaction.showsHandles = model.isPosing; interaction.handle(e) }
        /// A drag along a line, as steps of a trackpad.
        func drag(from a: CGPoint, by d: CGSize, in seconds: Double) async {
            var last = a
            demo.isDown = true
            touch(.dragBegan(a))
            await demo.glide(seconds) { t in
                let p = CGPoint(x: a.x + d.width * t, y: a.y + d.height * t)
                touch(.dragMoved(p, CGSize(width: p.x - last.x, height: p.y - last.y)))
                (last, demo.pointer) = (p, p)
            }
            touch(.dragEnded)
            demo.isDown = false
        }
        let closer = (shift: -0.16, zoom: 0.62)
        func settled() async { await demo.rest(0.1); while drapery.progress != nil { await demo.rest(0.05) } }
        func at(_ h: PoseHandle) -> CGPoint {
            guard let p = model.poseHandles.first(where: { $0.handle == h })?.place, let q = Projector(model.spec.camera).project(p) else { return .zero }
            return PlateFrame(rect: CGRect(origin: .zero, size: canvas)).view(q)
        }

        switch scene {
        case "perspective":
            model.edit { $0.camera.orbit(yaw: -0.36, pitch: 0.03) }
            await demo.begin()
            await drag(from: CGPoint(x: canvas.width * 0.68, y: canvas.height * 0.82), by: CGSize(width: -canvas.width * 0.17, height: -14), in: 4.2)
        case "light":
            (model.showsHorizon, model.showsConvergence, panel, model.selection) = (false, false, .light, nil)
            func light(_ t: Double) { let a = (205 - 175 * t).radians; model.moveLight(to: V2(cos(a), sin(a)) * 0.62) }
            model.beginEditing()
            light(0)
            await demo.begin()
            await demo.glide(2.5) { t in
                light(t)
                if let pad = demo.places["pad"], case .lamp(let p, _, _) = model.light?.kind {
                    let q = LightDome.pad(p - model.spec.camera.target, model.spec.camera)
                    demo.pointer = CGPoint(x: pad.midX + q.x * pad.width / 2, y: pad.midY + q.y * pad.height / 2)
                    demo.isDown = true
                }
            }
            model.endEditing()
            (demo.pointer, demo.isDown) = (nil, false)
            (model.look, panel) = (.lines, nil)
        case "pose":
            model.showsBalance = false
            let id = model.selection
            model.setShape(BodyPreset.all.first { $0.id == "toned.man" }?.shape ?? BodyShape())
            drapery.choose(id, .skirt, model.spec)
            (drapery.size, drapery.colour) = (0.75, .cobalt)
            drapery.drape(model)
            await settled()
            (model.selection, panel) = (id, nil)
            await demo.rest(0.2)
            // Closer than the lab goes by itself, on the part that moves.
            model.setView(aspect: canvas.width / canvas.height, shift: V2(0, closer.shift), zoom: closer.zoom)
            await demo.begin()
            await demo.rest(0.2)
            await demo.point(at: at(.hand(.right)), in: 0.5)
            await demo.press { touch(.tap(at(.hand(.right)))) }
            await demo.point(at: at(.elbow(.right)), in: 0.45)
            await drag(from: at(.elbow(.right)), by: CGSize(width: -58, height: -78), in: 1.3)
            await demo.point(at: at(.hand(.left)), in: 0.4)
            await drag(from: at(.hand(.left)), by: CGSize(width: 190, height: -330), in: 1.5)
        case "drape":
            (model.showsHorizon, model.showsConvergence, panel) = (false, false, nil)
            for f in Drapery.solids(model.spec) { drapery.choose(f.id, nil, model.spec); drapery.drape(model); await settled() }
            for _ in 0..<4 { model.undo() }
            model.selection = nil
            await demo.begin()
            // One cloth on every beat of the music.
            await demo.rest(0.3)
            for _ in 0..<4 { model.redo(); await demo.rest(0.3) }
            await drag(from: CGPoint(x: canvas.width * 0.6, y: canvas.height * 0.85), by: CGSize(width: canvas.width * 0.13, height: -10), in: 2.1)
        default: break
        }
    }
    #endif

    private func freeze() {
        do {
            let scene = model.framed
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
                Button("Show What Lies Outside the Picture") { lab?.stepsBack.toggle() }.keyboardShortcut("b")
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
    NavigationStack { LabView(starter: LabStarter.all[1], panel: .view) }
        .frame(minWidth: 1100, minHeight: 760)
        .modelContainer(for: JournalSchema.models, inMemory: true)
}
