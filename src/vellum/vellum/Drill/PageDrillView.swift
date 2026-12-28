import Exercises
import Geometry
import Interaction
import Journal
import Renderer
import SceneCore
import StageEngine
import SwiftUI

/// A page to fill: an example sheet that can be watched being drawn, and what to do.
struct PageDrillView: View {
    @State private var item: DrillItem
    @State private var strokes: [Stroke]
    @State private var progress = 1.0
    @State private var playing: Task<Void, Never>?
    @State private var started = Date.now
    @State private var zoom = Zoom()
    @State private var finished: (seconds: Double, seeds: [UInt64])?
    @State private var capture: [CaptureSubject] = []
    @State private var isWide = false
    @ChosenMarks private var marks
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ item: DrillItem) {
        _item = State(initialValue: item)
        _strokes = State(initialValue: item.drill.page?.example(seed: item.seed) ?? [])
    }

    var body: some View {
        Group {
            if isWide {
                HStack(spacing: 0) {
                    VStack(spacing: 10) { sheet; controls }.padding(.horizontal, 16).padding(.vertical, 12)
                    ScrollView { text.padding(20).frame(maxWidth: .infinity, alignment: .leading) }.frame(width: 310).background(Theme.ink.opacity(0.03))
                }
            } else {
                VStack(spacing: 10) {
                    sheet.aspectRatio(PageTask.aspect, contentMode: .fit).padding(.horizontal, 12).padding(.top, 8).layoutPriority(1)
                    controls.padding(.horizontal, 16)
                    ScrollView { text.padding(20).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width > 760 && $0.size.width > $0.size.height } action: { isWide = $0 }
        .background(Theme.paper)
        .navigationTitle(item.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem { Button("Another example", systemImage: "dice") { vary() }.help("A new example of the same page").keyboardShortcut("r") }
            ToolbarItem { Menu("Drawing", systemImage: "pencil.tip") { Picker("Medium", selection: $marks.medium) { ForEach(Medium.all) { Text($0.name).tag($0) } }.pickerStyle(.inline) } }
        }
        .onDisappear { stop() }
        .modifier(AfterDrawing(item: item, finished: $finished, capture: $capture, subjects: { $0.map { CaptureSubject(title: item.title, drillID: item.drill.id, seed: $0) } }) { fresh in if fresh { vary() } else { started = .now } })
    }

    private var sheet: some View {
        ZoomStage(aspect: PageTask.aspect, zoom: zoom) { frame, seen in
            DrawingView([DrawingLayer(strokes, progress: progress)], medium: marks.medium, aspect: PageTask.aspect, window: seen)
                .placed(seen, in: frame)
                .accessibilityElement().accessibilityLabel("Example: \(item.drill.goal)")
        } labels: { _ in }
        .overlay(alignment: .bottomLeading) { ZoomMenu(zoom: zoom).padding(8).environment(\.colorScheme, .light) }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button(playing == nil ? "Watch it drawn" : "Pause", systemImage: playing == nil ? "play.fill" : "pause.fill") { if playing == nil { play() } else { stop() } }
                .labelStyle(.iconOnly).buttonStyle(.glass).keyboardShortcut(.space, modifiers: [])
            Slider(value: Binding { progress } set: { stop(); progress = $0 }, in: 0...1) { Text("How much is drawn") }.labelsHidden()
            Text("Example").font(.footnote).foregroundStyle(Theme.quiet)
        }
        .frame(height: 34)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.drill.goal).font(.cardTitle)
                Text(Course.concept(item.drill.conceptID).map { "\($0.title), level \(item.drill.level)" } ?? "").font(.caption).foregroundStyle(Theme.quiet)
            }
            Text(item.drill.task).wraps()
            Label("You need not copy the example. Fill your own page, then photograph it to see which ones came out best.", systemImage: "camera.viewfinder").font(.footnote).foregroundStyle(Theme.quiet)
            VStack(alignment: .leading, spacing: 10) {
                Button("Photograph my page", systemImage: "camera") { stop(); capture = [CaptureSubject(title: item.title, drillID: item.drill.id, seed: item.seed)] }.buttonStyle(.glassProminent)
                Button("I have filled a page", systemImage: "checkmark") { stop(); finished = (Date.now.timeIntervalSince(started), [item.seed]) }.buttonStyle(.glass)
                Button("Another example", systemImage: "dice") { vary() }.buttonStyle(.glass)
            }
            DrillHistory(drill: item.drill)
        }
    }

    private func vary() {
        stop()
        item = .fresh(item.drill)
        strokes = item.drill.page?.example(seed: item.seed) ?? []
        started = .now
        if reduceMotion { progress = 1 } else { progress = 0; play() }
    }
    private func stop() { playing?.cancel(); playing = nil }
    private func play() {
        if progress >= 1 { progress = 0 }
        // As fast as a practised hand would like to be, but never a rush.
        let seconds = (strokes.reduce(0) { $0 + $1.length } * 0.9).clamped(8, 30)
        playing = Task {
            var last = ContinuousClock.now
            while !Task.isCancelled, progress < 1 {
                try? await Task.sleep(for: .milliseconds(16))
                let now = ContinuousClock.now
                guard !Task.isCancelled else { return }
                progress = min(progress + (now - last) / .seconds(seconds), 1)
                last = now
            }
            if !Task.isCancelled { playing = nil }
        }
    }
}

/// The same forms in every style of hatching, to see what each one says.
struct HatchStyles: View {
    @State private var made: [HatchStyle: [Stroke]] = [:]
    private static let scene = Generator.scene(Course.drill("light.shadows.2") ?? Course.drills[0], seed: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One subject, four hatchings").font(.studioSection)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 440), spacing: 20, alignment: .top)], alignment: .leading, spacing: 20) {
                ForEach(HatchStyle.allCases, id: \.self) { h in
                    VStack(alignment: .leading, spacing: 6) {
                        PaperCard(aspect: Self.scene.camera.frame.aspect) { GeometryReader { g in if let s = made[h] { StrokeCanvas(strokes: s, frame: PlateFrame(rect: CGRect(origin: .zero, size: g.size)), scale: 1.2) } } }
                        Text(h.title).font(.cardTitle)
                        Text(h.effect).font(.subheadline).foregroundStyle(Theme.quiet).wraps()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .task { for h in HatchStyle.allCases where made[h] == nil { made[h] = await Self.draw(h) } }
    }
    @concurrent private static func draw(_ h: HatchStyle) async -> [Stroke] { let b = StageBuilder(await scene, quality: .quick, hatch: h); return b.fullTone() + b.stage(.contour).strokes }
}
