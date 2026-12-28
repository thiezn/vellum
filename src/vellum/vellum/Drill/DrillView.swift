import Exercises
import Interaction
import Journal
import Renderer
import Geometry
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// An exercise: look at the subject, follow the steps, check the result.
struct DrillView: View {
    @State private var model: DrillModel
    @State private var medium = Medium.pencil
    @State private var showsNames = true
    @State private var overlay: OverlaySubject?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif
    /// Drawings waiting to be photographed.
    @State private var capture: [CaptureSubject] = []
    @Environment(\.modelContext) private var context
    /// Text beside the sheet on a wide screen, below it on a tall one.
    @State private var isWide = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ item: DrillItem) {
        let m = DrillModel(item)
        #if DEBUG
        let d = UserDefaults.standard
        if let mode = d.string(forKey: "mode").flatMap(DrillModel.Mode.init) { m.mode = mode }
        if d.object(forKey: "stage") != nil { m.place = d.double(forKey: "stage") }
        if d.bool(forKey: "set") { m.startSet() }
        if d.bool(forKey: "finish") { m.finish() }
        if d.object(forKey: "tapX") != nil { m.inspect(at: V2(d.double(forKey: "tapX"), d.double(forKey: "tapY"))) }
        #endif
        _model = State(initialValue: m)
    }

    var body: some View {
        Group {
            if !isWide {
                VStack(spacing: 0) {
                    sheet.aspectRatio(max(model.scene.camera.frame.aspect, 0.9), contentMode: .fit).padding(.horizontal, 12).padding(.top, 8)
                    controls.padding(.top, 10)
                    ScrollView { text.padding(20).frame(maxWidth: .infinity, alignment: .leading) }
                }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 14) { sheet; controls }.padding(24)
                    ScrollView { text.padding(24).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(width: 330)
                        .background(Theme.ink.opacity(0.03))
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
            if UserDefaults.standard.bool(forKey: "play") { model.play() }
            if UserDefaults.standard.string(forKey: "overlayPhoto") != nil { overlay = onPaper }
            if UserDefaults.standard.string(forKey: "capture") != nil { capture = subjects([model.item.seed]) }
            #endif
            await model.prepare()
        }
        .onDisappear { model.stop() }
        .sheet(isPresented: Binding { model.finished != nil } set: { if !$0 { model.finished = nil } }) {
            if let f = model.finished { Verdict(drill: model.item.drill, seconds: f.seconds, count: f.seeds.count) { record(f, $0, photographs: $1) } }
        }
        .paperOverlay($overlay)
        .sheet(isPresented: Binding { !capture.isEmpty } set: { if !$0 { capture = [] } }) { CaptureView(capture) }
    }

    // MARK: Sheet

    private var sheet: some View {
        GeometryReader { g in
            let aspect = model.scene.camera.frame.aspect, height = min(g.size.height, g.size.width / aspect)
            let frame = PlateFrame(rect: CGRect(x: 0, y: 0, width: height * aspect, height: height))
            ZStack(alignment: .topLeading) {
                Theme.paper
                if model.mode != .steps, let shaded = model.shaded {
                    Image(shaded, scale: 1, label: Text("The subject: \(model.scene.forms.map(\.name).formatted(.list(type: .and)))")).resizable()
                        .opacity(model.mode == .check ? 0.45 : 1)
                }
                if model.mode != .subject {
                    DrawingView(layers, medium: medium, aspect: aspect, showsPaper: model.mode == .steps)
                        .accessibilityElement()
                        .accessibilityLabel(model.mode == .check ? "The drawing over the subject" : "Step \(model.index + 1), \(current?.title ?? "")")
                }
                if showsNames, model.inspected == nil, model.mode == .steps, let s = current, model.fraction > 0.9, !s.callouts.isEmpty {
                    CalloutLabels(callouts: s.callouts, frame: frame, free: frame.rect)
                }
                if (model.mode == .subject && model.shaded == nil) || (model.mode != .subject && model.stages.isEmpty) {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: height * aspect, height: height)
            .contentShape(.rect)
            .gesture(SpatialTapGesture().onEnded { v in model.inspect(at: frame.plate(v.location)) }, isEnabled: model.hasFigure)
            .overlay(alignment: .topLeading) {
                if let i = model.inspected {
                    let p = frame.view(i.place)
                    Circle().stroke(.white, lineWidth: 3).stroke(Theme.sanguine, lineWidth: 1.8).frame(width: 14, height: 14).offset(x: p.x - 7, y: p.y - 7).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay(alignment: (model.inspected?.place.y ?? 0) > 0.5 ? .top : .bottom) {
                if let a = model.inspected?.answer { PartCard(title: a.title, path: a.path, note: a.note) { model.inspect(at: nil) }.padding(10) }
            }
            .clipShape(.rect(cornerRadius: 4))
            .environment(\.colorScheme, .light)
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .top) { if let problem = model.problem { Text(problem).font(.footnote).padding(8).background(Theme.paper, in: .rect(cornerRadius: 8)) } }
    }

    private var current: Stage? { model.stages.indices.contains(model.index) ? model.stages[model.index] : nil }

    /// Earlier steps as a ghost, the current one as far as it is drawn.
    private var layers: [DrawingLayer] {
        let kinds = model.item.drill.stages
        guard !model.stages.isEmpty else { return [] }
        if model.mode == .check {
            // Construction and outline together, to compare with the subject and with the own drawing.
            return model.stages.indices.filter { kinds[$0].staysOnSheet }.map { DrawingLayer(model.stages[$0].strokes, opacity: kinds[$0] == .contour ? 1 : 0.8) }
        }
        let i = model.index
        let ghosts = model.stages.indices.prefix(i).filter { kinds[$0].staysOnSheet }.map { DrawingLayer(model.stages[$0].strokes, opacity: kinds[$0] == .contour ? 0.9 : $0 == i - 1 ? 0.42 : 0.26) }
        return (kinds[i] == .thumbnails || kinds[i] == .formats ? [] : ghosts) + [DrawingLayer(model.stages[i].strokes, progress: model.fraction)]
    }

    // MARK: Controls

    @ViewBuilder private var controls: some View {
        VStack(spacing: 12) {
            if let set = model.set { setBar(set) }
            Picker("Show", selection: $model.mode) { ForEach(DrillModel.Mode.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            if model.mode == .steps { scrubber }
        }
        .padding(.horizontal, isWide ? 0 : 16)
        .onChange(of: model.mode) { _, mode in
            // Coming to the steps, begin to draw. With reduced motion, show the first step at once.
            if mode != .steps { model.stop() } else if model.place == 0 { if reduceMotion { model.show(step: 0) } else { model.play() } }
        }
    }

    private var scrubber: some View {
        HStack(spacing: 12) {
            Button("Previous step", systemImage: "chevron.left") { model.show(step: max(model.index - 1, 0)) }
                .disabled(model.index == 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button(model.isPlaying ? "Pause" : "Draw", systemImage: model.isPlaying ? "pause.fill" : "play.fill") { if model.isPlaying { model.stop() } else { model.play() } }
                .keyboardShortcut(.space, modifiers: [])
            GeometryReader { g in
                let n = Double(max(model.stages.count, 1)), w = g.size.width
                HStack(spacing: 4) {
                    ForEach(model.stages.indices, id: \.self) { i in
                        let filled = (model.place - Double(i)).clamped(0, 1)
                        Capsule().fill(Theme.ink.opacity(0.13))
                            .overlay(alignment: .leading) { GeometryReader { c in Capsule().fill(Theme.sanguine).frame(width: max(c.size.width * filled, 0)) } }
                            .clipShape(.capsule)
                    }
                }
                .frame(height: 8)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    model.stop()
                    model.place = (Double(v.location.x / w) * n).clamped(0, n - 0.0001)
                })
            }
            .frame(height: 32)
            .accessibilityElement()
            .accessibilityLabel("Steps")
            .accessibilityValue("\(model.index + 1) of \(model.stages.count), \(current?.title ?? "")")
            .accessibilityAdjustableAction { model.show(step: (model.index + ($0 == .increment ? 1 : -1)).clamped(0, max(model.stages.count - 1, 0))) }
            Button("Next step", systemImage: "chevron.right") { model.show(step: min(model.index + 1, model.stages.count - 1)) }
                .disabled(model.index >= model.stages.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .frame(maxWidth: 560)
        .disabled(model.stages.isEmpty)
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
            if model.hasFigure { Label("Tap a part of the figure for its name.", systemImage: "hand.tap").font(.footnote).foregroundStyle(Theme.quiet) }
            if model.mode == .check {
                Text("Hold your drawing beside the screen. Compare the envelope first, then angles, then the smaller parts. Look for one thing that works and one thing to change in the next drawing.")
                    .font(.subheadline).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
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
                    if drill.count > 1 && model.item.scene == nil {
                        Button("Timed set: \(drill.count) in \(drill.minutes) minutes", systemImage: "timer") { model.startSet() }.buttonStyle(.glassProminent)
                    }
                    Button("I have drawn this one", systemImage: "checkmark") { model.finish() }.buttonStyle(.glass)
                    Button("Photograph my drawing", systemImage: "camera") { capture = subjects([model.item.seed]) }.buttonStyle(.glass)
                }
            }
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
                Picker("Medium", selection: $medium) { ForEach(Medium.all) { Text($0.name).tag($0) } }
                Toggle("Names in the drawing", isOn: $showsNames)
            }
        }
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

    private func record(_ f: (seconds: Double, seeds: [UInt64]), _ feeling: Feeling, photographs: Bool) {
        // Own drills count for the lesson they came from.
        context.insert(PracticeRecord(drillID: model.item.drill.id, seeds: f.seeds, seconds: f.seconds, feeling: feeling.rawValue))
        model.finished = nil
        guard photographs else { return }
        // The sheet with the question has to be gone before the next one can come.
        let next = subjects(f.seeds)
        Task { try? await Task.sleep(for: .milliseconds(600)); capture = next }
    }
}

/// Asks how it went. The answer steers what comes next.
private struct Verdict: View {
    let drill: Drill
    let seconds: Double
    let count: Int
    let choose: (Feeling, Bool) -> Void
    @AppStorage("photographsAfterDrill") private var photographs = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            Text(count == 1 ? "One drawing done" : "\(count) drawings done").font(.studioTitle)
            Text("\(drill.title), \(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2)))").foregroundStyle(Theme.quiet)
            Text("How did it feel?").font(.headline)
            HStack(spacing: 12) {
                ForEach(Feeling.allCases, id: \.self) { f in
                    Button(f.title) { choose(f, photographs) }.buttonStyle(.glass).controlSize(.large)
                }
            }
            Text("Hard brings this drill back soon. The others open the next step.").font(.footnote).foregroundStyle(Theme.quiet).multilineTextAlignment(.center)
            Toggle(count == 1 ? "Then photograph it for my journal" : "Then photograph them for my journal", isOn: $photographs).frame(maxWidth: 330)
            Button("Do not record", role: .cancel) { dismiss() }.buttonStyle(.plain).foregroundStyle(Theme.quiet).font(.subheadline)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .presentationDetents([.medium])
        .presentationBackground(Theme.paper)
    }
}
