import CoreGraphics
import Exercises
import Foundation
import Observation
import Renderer
import Geometry
import SceneCore
import StageEngine

/// One exercise on the easel: the scene, its steps, and a timed set when one is running.
@Observable final class DrillModel {
    enum Mode: String, CaseIterable, Identifiable {
        case subject, steps, check
        var id: Self { self }
        var title: String { switch self { case .subject: "Subject"; case .steps: "Steps"; case .check: "Check" } }
    }

    struct TimedSet {
        var started = Date.now
        var ends: Date
        var done = 0
        var goal: Int
        var seeds: [UInt64] = []
    }

    private(set) var item: DrillItem
    private(set) var scene: SceneSpec
    private(set) var stages: [Stage] = []
    private(set) var shaded: CGImage?
    private(set) var problem: String?
    var mode = Mode.subject
    /// Step and how much of it is drawn: 2.4 is the third step, 40% done.
    var place = 0.0
    var set: TimedSet?
    /// A finished set, waiting for the learner's verdict.
    var finished: (seconds: Double, seeds: [UInt64])?
    /// The part of a figure that was tapped, and where.
    private(set) var inspected: (answer: FigureProbe.Answer, place: V2)?
    var hasFigure: Bool { scene.forms.contains { $0.shape.isFigure } }
    func inspect(at plate: V2?) { inspected = plate.flatMap { p in FigureProbe(scene).answer(at: p).map { ($0, p) } } }
    private let opened = Date.now
    private var player: Task<Void, Never>?

    init(_ item: DrillItem) {
        self.item = item
        scene = item.scene ?? Generator.scene(item.drill, seed: item.seed)
    }

    var index: Int { min(Int(place), max(stages.count - 1, 0)) }
    var fraction: Double { stages.isEmpty ? 0 : place - Double(index) }
    var isPlaying: Bool { player != nil }

    /// Works out the steps and the shaded picture. Called again for every new variation.
    func prepare() async {
        let spec = scene
        stages = []
        shaded = nil
        async let steps = Self.stages(spec, item.drill.stages)
        do {
            let renderer = try SceneRenderer(), aspect = spec.camera.frame.aspect, height = 1000.0
            // A quick picture first, then the clean one.
            for samples in [4, 192] {
                let image = try await renderer.image(of: spec, width: Int(height * aspect), height: Int(height), samples: samples)
                guard spec == scene else { return }
                shaded = image
                if samples == 4 { let s = await steps; if spec == scene { stages = s } }
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription; stages = await steps }
    }

    @concurrent private static func stages(_ spec: SceneSpec, _ kinds: [StageKind]) async -> [Stage] { StageBuilder(spec).stages(kinds) }

    func vary() {
        guard item.scene == nil else { return }
        stop()
        inspected = nil
        item = .fresh(item.drill)
        scene = Generator.scene(item.drill, seed: item.seed)
        place = 0
    }

    // MARK: Playing

    /// Draws the current step, then goes on to the end.
    func play() {
        stop()
        if !stages.isEmpty, place >= Double(stages.count) - 0.001 { place = 0 }
        player = Task { [weak self] in
            var last = ContinuousClock.now
            while let self, !Task.isCancelled, self.stages.isEmpty || self.place < Double(self.stages.count) {
                try? await Task.sleep(for: .milliseconds(16))
                let now = ContinuousClock.now, seconds = (now - last) / .seconds(1)
                last = now
                // Asked to draw before the steps are worked out: begin when they are.
                if self.stages.isEmpty { if self.problem == nil { continue } else { break } }
                // Longer steps take longer, within reason.
                let length = (0.6 + self.stages[self.index].strokes.reduce(0) { $0 + $1.length } * 0.12).clamped(1.2, 5)
                self.place = min(self.place + seconds / length, Double(self.stages.count))
            }
            if !Task.isCancelled { self?.player = nil }
        }
    }

    func stop() { player?.cancel(); player = nil }

    /// Shows a whole step.
    func show(step i: Int) {
        stop()
        place = Double(i) + 0.9999
    }

    // MARK: Timed sets

    func startSet(now: Date = .now) {
        set = TimedSet(started: now, ends: now.addingTimeInterval(Double(item.drill.minutes) * 60), goal: item.drill.count, seeds: [item.seed])
        mode = .subject
    }

    /// The current drawing is done: on to the next variation, or to the end of the set.
    func nextInSet() {
        guard var s = set else { return }
        s.done += 1
        if s.done >= s.goal { set = s; endSet(); return }
        vary()
        s.seeds.append(item.seed)
        set = s
        mode = .subject
    }

    func endSet(now: Date = .now) {
        guard let s = set else { return }
        finished = (min(now, s.ends).timeIntervalSince(s.started), s.seeds)
        set = nil
    }

    /// A single drawing without a clock.
    func finish(now: Date = .now) { finished = (now.timeIntervalSince(opened), [item.seed]) }
}
