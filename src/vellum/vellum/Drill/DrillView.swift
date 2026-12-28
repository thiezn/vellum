import Exercises
import Interaction
import Journal
import Renderer
import Geometry
import SceneCore
import StageEngine
import SwiftUI

/// An exercise: look at the subject, follow the steps, compare with the result.
struct DrillView: View {
    @State private var model: DrillModel
    @State private var zoom = Zoom()
    @ChosenMarks private var marks
    @AppStorage("drillShowsText") private var showsText = true
    @State private var showsNames = true
    @State private var showsForms = false
    @State private var overlay: OverlaySubject?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif
    /// Drawings waiting to be photographed.
    @State private var capture: [CaptureSubject] = []
    /// Text beside the sheet on a wide screen, below it on a tall one.
    @State private var isWide = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ item: DrillItem) {
        let m = DrillModel(item)
        #if DEBUG
        let d = UserDefaults.standard
        if let mode = d.string(forKey: "mode").flatMap(DrillModel.Mode.init) { m.mode = mode }
        if let look = d.string(forKey: "look").flatMap(DrillModel.Look.init) { m.look = look }
        if d.object(forKey: "stage") != nil { m.place = d.double(forKey: "stage") }
        if d.bool(forKey: "set") { m.startSet() }
        if d.bool(forKey: "finish") { m.finish() }
        #endif
        _model = State(initialValue: m)
    }

    var body: some View {
        Group {
            if !isWide {
                VStack(spacing: 0) {
                    sheet.aspectRatio(max(model.scene.camera.frame.aspect, 0.9), contentMode: .fit).padding(.horizontal, 12).padding(.top, 8).layoutPriority(1)
                    controls.padding(.top, 10)
                    ScrollView { text.padding(20).frame(maxWidth: .infinity, alignment: .leading) }
                }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 10) { sheet; controls }.padding(.horizontal, 16).padding(.vertical, 12)
                    if showsText {
                        ScrollView { text.padding(20).frame(maxWidth: .infinity, alignment: .leading) }
                            .frame(width: 310)
                            .background(Theme.ink.opacity(0.03))
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width > 760 && $0.size.width > $0.size.height } action: { isWide = $0 }
        .background(Theme.paper)
        .navigationTitle(model.item.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .task(id: model.item) {
            #if DEBUG
            let d = UserDefaults.standard
            if d.bool(forKey: "play") { model.play() }
            if d.string(forKey: "overlayPhoto") != nil { overlay = onPaper }
            if d.string(forKey: "capture") != nil { capture = subjects([model.item.seed]) }
            #endif
            await model.prepare(marks.hatch)
            #if DEBUG
            if d.object(forKey: "tapX") != nil { model.tap(V2(d.double(forKey: "tapX"), d.double(forKey: "tapY"))) }
            #endif
        }
        #if DEBUG && os(macOS)
        .task { await act() }
        #endif
        .task(id: marks.hatch) { await model.hatch(in: marks.hatch) }
        .onDisappear { model.stop() }
        .paperOverlay($overlay)
        .modifier(AfterDrawing(item: model.item, finished: $model.finished, capture: $capture, subjects: subjects) { fresh in if fresh { model.vary() } else { model.again() } })
    }

    #if DEBUG && os(macOS)
    /// The App Store preview: the finger goes along the steps from the first line to the last.
    private func act() async {
        let demo = Demo.shared
        guard demo.plays("steps") else { return }
        while model.stages.isEmpty { await demo.rest(0.05) }
        model.mode = .steps
        model.place = 0.12
        await demo.begin()
        let track = demo.places["track"] ?? .zero, n = Double(model.stages.count)
        demo.isDown = true
        await demo.glide(4.3) { t in
            model.place = (0.12 + (n - 0.12) * t)
            demo.pointer = CGPoint(x: track.minX + track.width * model.place / n, y: track.midY)
        }
        demo.isDown = false
    }
    #endif

    // MARK: Sheet

    private var sheet: some View {
        let isSteps = model.mode == .steps, aspect = model.scene.camera.frame.aspect
        return ZoomStage(aspect: aspect, zoom: zoom, onTap: model.tap) { frame, seen in
            // One lies over the other, so that a change is a fade and nothing moves.
            ZStack(alignment: .topLeading) {
                if let shaded = model.shaded {
                    Image(shaded, scale: 1, label: Text("The subject: \(model.scene.forms.map(\.name).formatted(.list(type: .and)))")).resizable()
                        .opacity(model.look == .construction ? 0.45 : 1)
                        .overlay { if let mask = model.mask { Theme.paper.opacity(0.88).mask { Image(decorative: mask, scale: 1).resizable() }.transition(.opacity) } }
                        .placed(over: frame)
                }
                if let h = model.hatched {
                    let back = model.setBack, medium = marks.medium
                    DrawingView([DrawingLayer(medium.lights == nil ? [] : h.lights.settingBack(back), tint: medium.lights), DrawingLayer(h.tone.settingBack(back)), DrawingLayer(h.lines.settingBack(back))], medium: medium, aspect: aspect, window: seen)
                        .placed(seen, in: frame)
                        .opacity(model.look == .hatched ? 1 : 0)
                    DrawingView(construction, medium: medium.lights == nil ? medium : .pencil, aspect: aspect, showsPaper: false, window: seen)
                        .placed(seen, in: frame)
                        .opacity(model.look == .construction ? 1 : 0)
                }
                DrawingView(isSteps ? layers : [], medium: marks.medium, aspect: aspect, window: seen)
                    .accessibilityElement()
                    .accessibilityLabel("Step \(model.index + 1), \(current?.title ?? "")")
                    .placed(seen, in: frame)
                    .opacity(isSteps ? 1 : 0)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.mode)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.look)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: model.setBack)
        } labels: { frame in
            if showsNames, model.inspected == nil, isSteps, let s = current, !s.callouts.isEmpty, !model.named.isEmpty {
                CalloutLabels(callouts: s.callouts, frame: frame, free: frame.rect, shown: model.named).id(model.index)
            }
            if (isSteps && model.stages.isEmpty) || (!isSteps && model.shaded == nil) { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            if let i = model.inspected {
                let p = frame.view(i.place)
                Circle().stroke(.white, lineWidth: 3).stroke(Theme.sanguine, lineWidth: 1.8).frame(width: 14, height: 14).offset(x: p.x - 7, y: p.y - 7).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay(alignment: (model.inspected?.place.y ?? 0) > 0.5 ? .top : .bottom) {
            if let a = model.inspected?.answer { PartCard(title: a.title, path: a.path, note: a.note) { model.inspect(at: nil) }.padding(10).environment(\.colorScheme, .light) }
        }
        .overlay(alignment: .topTrailing) { if !isSteps { looks.padding(8).environment(\.colorScheme, .light).transition(.opacity) } }
        .overlay(alignment: .bottomLeading) { ZoomMenu(zoom: zoom).padding(8).environment(\.colorScheme, .light) }
        .overlay(alignment: .bottomTrailing) { if !model.separable.isEmpty { forms.padding(8) } }
        .overlay(alignment: .top) { if let problem = model.problem { Text(problem).font(.footnote).padding(8).background(Theme.paper, in: .rect(cornerRadius: 8)) } }
    }

    /// As it looks, in hatching, or with the construction over it.
    private var looks: some View {
        HStack(spacing: 2) {
            ForEach(DrillModel.Look.allCases) { l in
                let isOn = model.look == l
                Button { model.look = l } label: {
                    Image(systemName: l.symbol).font(.body).frame(width: 38, height: 32)
                        .foregroundStyle(isOn ? Theme.paper : Theme.ink)
                        .background { if isOn { Capsule().fill(Theme.ink) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(l.title)
                .accessibilityLabel(l.title)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.paper.opacity(0.92), in: .capsule)
        .overlay { Capsule().stroke(Theme.ink.opacity(0.2)) }
        .disabled(model.hatched == nil)
    }

    /// Which forms are shown in full. A tap on a form in the picture does the same.
    private var forms: some View {
        HStack(spacing: 6) {
            if !model.setBack.isEmpty {
                Button("Show all") { model.showAll() }.font(.footnote.weight(.semibold)).buttonStyle(.plain).padding(.leading, 12)
            }
            Button { showsForms = true } label: { Label(model.setBack.isEmpty ? "Forms" : "\(model.setBack.count) set back", systemImage: "square.on.circle").font(.footnote.weight(.medium)).padding(.horizontal, 10).frame(height: 32).contentShape(.capsule) }
                .buttonStyle(.plain)
                .help("Set forms back to study the others alone. You can also tap a form in the picture.")
                .popover(isPresented: $showsForms) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Tap a form here or in the picture to set it back with its guide lines. Tap again to bring it forward.").font(.footnote).foregroundStyle(Theme.quiet).wraps()
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(model.separable) { f in
                                    let isBack = model.setBack.contains(f.id)
                                    HStack {
                                        Button { model.toggle(f.id) } label: {
                                            Label(f.name, systemImage: isBack ? "eye.slash" : "eye").foregroundStyle(isBack ? Theme.quiet : Theme.ink).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityValue(isBack ? "Set back" : "Shown")
                                        Button("Only this") { model.showOnly(f.id) }.buttonStyle(.glass).controlSize(.small)
                                    }
                                }
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: 300)
                        Button("Show all") { model.showAll() }.disabled(model.setBack.isEmpty)
                    }
                    .padding(16)
                    .frame(width: 280)
                    .presentationCompactAdaptation(.popover)
                }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.opacity(0.92), in: .capsule)
        .overlay { Capsule().stroke(Theme.ink.opacity(0.2)) }
        .environment(\.colorScheme, .light)
    }

    private var current: Stage? { model.stages.indices.contains(model.index) ? model.stages[model.index] : nil }

    /// Construction and outline together, to compare with the subject and with the own drawing.
    private var construction: [DrawingLayer] {
        let kinds = model.item.drill.stages
        return model.stages.indices.filter { kinds[$0].staysOnSheet }.map { DrawingLayer(model.stages[$0].strokes.settingBack(model.setBack), opacity: kinds[$0] == .contour ? 1 : 0.8) }
    }

    /// Earlier steps as a ghost, the current one as far as it is drawn.
    private var layers: [DrawingLayer] {
        let kinds = model.item.drill.stages, back = model.setBack
        guard !model.stages.isEmpty else { return [] }
        let i = model.index
        let ghosts = model.stages.indices.prefix(i).filter { kinds[$0].staysOnSheet }.map { DrawingLayer(model.stages[$0].strokes.settingBack(back), opacity: kinds[$0] == .contour ? 0.9 : $0 == i - 1 ? 0.42 : 0.26) }
        return (kinds[i] == .thumbnails || kinds[i] == .formats ? [] : ghosts) + [DrawingLayer(model.stages[i].strokes.settingBack(back), progress: model.fraction)]
    }

    // MARK: Controls

    /// Always the same height, so that the sheet above never changes its size.
    @ViewBuilder private var controls: some View {
        let picker = Picker("Show", selection: $model.mode) { ForEach(DrillModel.Mode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
        VStack(spacing: 10) {
            if let set = model.set { setBar(set) }
            if isWide {
                HStack(alignment: .bottom, spacing: 20) { picker.frame(width: 170).padding(.bottom, 3); StepScrubber(model: model, isNarrow: false) }
            } else {
                picker.frame(maxWidth: 360)
                StepScrubber(model: model, isNarrow: true)
            }
        }
        .padding(.horizontal, isWide ? 0 : 16)
        .onChange(of: model.mode) { _, mode in
            // Coming to the steps, begin to draw. With reduced motion, show the first step at once.
            if mode != .steps { model.stop() } else if model.place == 0, !model.isPlaying { if reduceMotion { model.show(step: 0) } else { model.play() } }
        }
    }

    private func setBar(_ set: DrillModel.TimedSet) -> some View {
        HStack(spacing: 16) {
            TimelineView(.periodic(from: set.started, by: 1)) { t in
                let left = set.ends.timeIntervalSince(t.date)
                Label(left > 0 ? Duration.seconds(left).formatted(.time(pattern: .minuteSecond)) : "Time is up", systemImage: "timer")
                    .monospacedDigit()
                    .foregroundStyle(left > 0 ? Theme.ink : Theme.sanguine)
            }
            Text("\(set.done + 1) of \(set.goal)").foregroundStyle(Theme.quiet)
            Spacer(minLength: 0)
            Button("Stop") { model.endSet() }.buttonStyle(.glass)
            Button(set.done + 1 >= set.goal ? "Finish" : "Next") { model.nextInSet() }.buttonStyle(.glassProminent).keyboardShortcut(.return, modifiers: [])
        }
        .font(.headline)
        .frame(maxWidth: 560)
    }

    // MARK: Text

    private var text: some View {
        let drill = model.item.drill
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(drill.goal).font(.cardTitle)
                Text(Course.concept(drill.conceptID).map { "\($0.title), level \(drill.level)" } ?? "Combined exercise").font(.caption).foregroundStyle(Theme.quiet)
            }
            Text(drill.task).fixedSize(horizontal: false, vertical: true)
            Label(drill.showsShadows ? "Draw light and shadow too." : "Lines only. Leave shading and shadows out.", systemImage: drill.showsShadows ? "circle.lefthalf.filled" : "scribble").font(.footnote.weight(.medium))
            if model.hasFigure { Label("Tap a part of the figure for its name.", systemImage: "hand.tap").font(.footnote).foregroundStyle(Theme.quiet) } else if !model.separable.isEmpty { Label("Tap a form to set it back and study the others alone.", systemImage: "hand.tap").font(.footnote).foregroundStyle(Theme.quiet) }
            if model.mode == .subject, model.look == .construction {
                Text("Hold your drawing beside the screen. Compare the envelope first, then angles, then the smaller parts. Look for one thing that works and one thing to change in the next drawing.")
                    .font(.subheadline).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            if model.mode == .subject, model.look == .hatched {
                VStack(alignment: .leading, spacing: 8) {
                    MarksMenu(medium: $marks.medium, hatch: $marks.hatch)
                    Text(marks.hatch.effect).font(.subheadline).foregroundStyle(Theme.quiet).wraps()
                }
            }
            if model.mode == .steps {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(model.stages.enumerated()), id: \.offset) { i, s in
                        Button { model.show(step: i) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(i + 1). \(s.title)").font(.headline).foregroundStyle(i == model.index ? Theme.sanguine : Theme.ink)
                                if i == model.index { Text(s.note).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.8)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 5)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(i == model.index ? .isSelected : [])
                    }
                }
            }
            if model.set == nil {
                VStack(alignment: .leading, spacing: 10) {
                    Button("I have drawn this one", systemImage: "checkmark") { model.finish() }.buttonStyle(.glassProminent)
                    Button("Photograph my drawing", systemImage: "camera") { capture = subjects([model.item.seed]) }.buttonStyle(.glass)
                    if model.item.scene == nil { Button("Something else to draw", systemImage: "dice") { model.vary() }.buttonStyle(.glass).help("The same lesson with a new scene") }
                    if drill.count > 1 && model.item.scene == nil {
                        Button("Timed set: \(drill.count) in \(drill.minutes) minutes", systemImage: "timer") { model.startSet() }.buttonStyle(.glass)
                    }
                }
            }
            DrillHistory(drill: drill)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            if model.item.scene == nil {
                Button("Another variation", systemImage: "dice") { model.vary() }
                    .help("The same lesson with a new scene")
                    .keyboardShortcut("r")
                    .disabled(model.set != nil)
            }
            NavigationLink(value: Route.lab(LabStarter(id: model.item.id, title: model.item.title, idea: "", scene: model.scene, overlays: Course.concept(model.item.drill.conceptID)?.explore ?? [], drillID: model.item.drill.id))) {
                Label("Change the scene", systemImage: "slider.horizontal.3")
            }
            .help("Change this scene and keep it as your own drill")
        }
        if PaperOverlay.isAvailable, !isNarrow { ToolbarItem { Button("On my paper", systemImage: "camera.viewfinder") { model.stop(); overlay = onPaper }.help("See the steps on your own paper through the camera") } }
        ToolbarItem { ExportMenu(subject: ExportSubject(title: model.item.title, scene: model.scene, kinds: model.item.drill.stages, drill: model.item.drill)) }
        ToolbarItem {
            Menu("Drawing", systemImage: "pencil.tip") {
                if PaperOverlay.isAvailable, isNarrow { Button("On my paper", systemImage: "camera.viewfinder") { model.stop(); overlay = onPaper } }
                Picker("Medium", selection: $marks.medium) { ForEach(Medium.all) { Text($0.name).tag($0) } }
                Picker("Hatching", selection: $marks.hatch) { ForEach(HatchStyle.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } }
                Toggle("Names in the drawing", isOn: $showsNames)
            }
        }
        if isWide { ToolbarItem { Button(showsText ? "Hide the text" : "Show the text", systemImage: "sidebar.trailing") { gently(.smooth(duration: 0.3)) { showsText.toggle() } }.help("More room for the drawing") } }
    }

    private var isNarrow: Bool {
        #if os(iOS)
        width == .compact
        #else
        false
        #endif
    }

    private var onPaper: OverlaySubject { OverlaySubject(title: model.item.title, scene: model.scene, kinds: model.item.drill.stages, start: model.mode == .steps ? model.index : 0) }

    /// One page for every drawing, each with its own scene.
    private func subjects(_ seeds: [UInt64]) -> [CaptureSubject] {
        let i = model.item
        return seeds.map { CaptureSubject(title: i.title, drillID: i.drill.id, seed: $0, scene: i.scene ?? Generator.scene(i.drill, seed: $0)) }
    }
}
