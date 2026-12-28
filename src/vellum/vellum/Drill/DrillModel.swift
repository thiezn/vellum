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
        case subject, steps
        var id: Self { self }
        var title: String { switch self { case .subject: "Subject"; case .steps: "Steps" } }
    }
    /// What the subject is shown as.
    enum Look: String, CaseIterable, Identifiable {
        case rendered, hatched, construction
        var id: Self { self }
        var title: String { switch self { case .rendered: "As it looks"; case .hatched: "Hatched values"; case .construction: "Construction over it" } }
        var symbol: String { switch self { case .rendered: "circle.lefthalf.filled"; case .hatched: "line.3.horizontal"; case .construction: "point.topleft.down.to.point.bottomright.curvepath" } }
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
    /// Moments of rest in every step.
    private(set) var beats: [[Beat]] = []
    private(set) var shaded: CGImage?
    /// The whole subject in outline and tone, and the white chalk for toned paper.
    private(set) var hatched: (lines: [Stroke], tone: [Stroke], lights: [Stroke])?
    private(set) var map: FormMap?
    private(set) var problem: String?
    var mode = Mode.subject
    var look = Look.rendered
    /// Step and how much of it is drawn: 2.4 is the third step, 40% done.
    var place = 0.0
    /// How fast steps are drawn: 1 is a calm pace.
    var speed = 1.0
    var set: TimedSet?
    /// A finished set, waiting for the learner's verdict.
    var finished: (seconds: Double, seeds: [UInt64])?
    /// The part of a figure that was tapped, and where.
    private(set) var inspected: (answer: FigureProbe.Answer, place: V2)?
    /// Forms that are set back, so that the others can be studied alone.
    private(set) var setBack: Set<Int> = [] { didSet { if setBack != oldValue { mask = map?.mask(of: setBack) } } }
    /// Covers the forms that are set back in the picture.
    private(set) var mask: CGImage?
    private var opened = Date.now
    private var player: Task<Void, Never>?
    private var hatch = HatchStyle.form

    init(_ item: DrillItem) {
        self.item = item
        scene = item.scene ?? Generator.scene(item.drill, seed: item.seed)
    }

    var hasFigure: Bool { scene.forms.contains { $0.shape.isFigure } }
    func inspect(at plate: V2?) { inspected = plate.flatMap { p in FigureProbe(scene).answer(at: p).map { ($0, p) } } }

    // MARK: One form at a time

    /// The forms that can be set back. A single one has nothing to be studied beside.
    var separable: [FormSpec] { scene.forms.count > 1 ? scene.forms : [] }
    func toggle(_ id: Int) { if setBack.contains(id) { setBack.remove(id) } else { setBack.insert(id) } }
    func showAll() { setBack = [] }
    func showOnly(_ id: Int) { setBack = Set(scene.forms.map(\.id)).subtracting([id]) }

    /// A tap names a part of a figure, and sets any other form back or brings it forward again.
    func tap(_ p: V2) {
        if inspected != nil { inspect(at: nil); return }
        let id = map?.form(near: p)
        if hasFigure, id == nil || scene.forms.first(where: { $0.id == id })?.shape.isFigure == true { inspect(at: p); return }
        if let id, !separable.isEmpty { toggle(id) } else { showAll() }
    }

    // MARK: Steps

    var index: Int { min(Int(place), max(stages.count - 1, 0)) }
    var fraction: Double { stages.isEmpty ? 0 : place - Double(index) }
    var isPlaying: Bool { player != nil }
    var beat: Beat? { beats.indices.contains(index) ? beats[index].first { $0.at >= fraction - 0.003 } : nil }
    /// Names whose line is drawn.
    var named: Set<Int> { beats.indices.contains(index) ? Set(beats[index].filter { min($0.at, 0.999) <= fraction + 0.003 }.flatMap(\.callouts)) : [] }

    /// Works out the steps and the shaded picture. Called again for every new variation.
    func prepare(_ hatch: HatchStyle) async {
        let spec = scene
        self.hatch = hatch
        stages = []
        beats = []
        shaded = nil
        hatched = nil
        map = nil
        async let work = Self.work(spec, item.drill.stages, hatch)
        func take(_ w: Work) {
            guard spec == scene else { return }
            stages = w.stages
            beats = w.beats
            hatched = (w.lines, w.tone, w.lights)
            map = w.map
        }
        do {
            let renderer = try SceneRenderer(), aspect = spec.camera.frame.aspect, height = 1400.0
            // A quick picture first, then the clean one.
            for samples in [4, 160] {
                let image = try await renderer.image(of: spec, width: Int(height * aspect), height: Int(height), samples: samples)
                guard spec == scene else { return }
                shaded = image
                if samples == 4 { take(await work) }
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription; take(await work) }
    }

    /// Other hatching for the same subject. The place in the steps stays.
    func hatch(in style: HatchStyle) async {
        guard style != hatch, !stages.isEmpty else { return }
        hatch = style
        let spec = scene, w = await Self.work(spec, item.drill.stages, style)
        guard spec == scene, style == hatch else { return }
        stages = w.stages
        beats = w.beats
        hatched = (w.lines, w.tone, w.lights)
    }

    private struct Work { var stages: [Stage]; var beats: [[Beat]]; var lines, tone, lights: [Stroke]; var map: FormMap }
    @concurrent private static func work(_ spec: SceneSpec, _ kinds: [StageKind], _ hatch: HatchStyle) async -> Work {
        let b = StageBuilder(spec, hatch: hatch), stages = b.stages(kinds), names = Dictionary(uniqueKeysWithValues: spec.forms.map { ($0.id, $0.name) })
        return Work(stages: stages, beats: stages.map { $0.beats(names) }, lines: b.stage(.contour).strokes, tone: b.fullTone(), lights: b.lights(), map: FormMap(spec))
    }

    func vary() {
        guard item.scene == nil else { return }
        begin(.fresh(item.drill))
    }

    /// Another drawing of this very scene.
    func again() { begin(item) }

    private func begin(_ next: DrillItem) {
        stop()
        inspected = nil
        setBack = []
        opened = .now
        place = 0
        mode = .subject
        guard next != item else { return }
        item = next
        scene = next.scene ?? Generator.scene(next.drill, seed: next.seed)
    }

    // MARK: Playing

    /// Draws at a pace that a hand could follow, and rests wherever something is complete.
    func play() {
        stop()
        if !stages.isEmpty, place >= Double(stages.count) - 0.001 { place = 0 }
        player = Task { [weak self] in
            // Asked to draw before the steps are worked out: begin when they are.
            while let self, !Task.isCancelled, self.stages.isEmpty, self.problem == nil { try? await Task.sleep(for: .milliseconds(50)) }
            while let self, !Task.isCancelled, !self.stages.isEmpty {
                // At the end of a step, go on with the next.
                if self.fraction > 0.999 {
                    guard self.index < self.stages.count - 1 else { break }
                    self.place = Double(self.index + 1)
                }
                let step = self.index, from = self.fraction, beat = self.beats[step].first { $0.at > from + 0.003 } ?? Beat(at: 1, title: "", callouts: [])
                let length = self.stages[step].strokes.reduce(0) { $0 + $1.length } * (beat.at - from), seconds = (0.7 + length * 0.55).clamped(0.9, 4)
                var last = ContinuousClock.now, t = 0.0
                while t < 1, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(16))
                    let now = ContinuousClock.now
                    t = min(t + (now - last) / .seconds(1) / seconds * self.speed, 1)
                    last = now
                    if Task.isCancelled { return }
                    // Start and land softly.
                    self.place = Double(step) + min(from + (beat.at - from) * t * t * (3 - 2 * t), 0.9999)
                }
                // Longer where there is something to read.
                let rest = beat.at > 0.999 ? 1.8 : beat.callouts.isEmpty ? 0.45 : 1.3
                try? await Task.sleep(for: .seconds(rest / self.speed))
            }
            if !Task.isCancelled { self?.player = nil }
        }
    }

    func stop() { player?.cancel(); player = nil }

    /// Shows a whole step.
    func show(step i: Int) {
        stop()
        mode = .steps
        place = Double(i.clamped(0, max(stages.count - 1, 0))) + 0.9999
    }

    /// Goes to the next or the previous moment, across steps.
    func move(_ by: Int) {
        stop()
        mode = .steps
        let all = beats.enumerated().flatMap { i, b in b.map { Double(i) + min($0.at, 0.9999) } }
        if let next = by > 0 ? all.first(where: { $0 > place + 0.004 }) : all.last(where: { $0 < place - 0.004 }) { place = next } else if by < 0 { place = 0 }
    }

    /// Puts the place where a finger is, but lets it rest on a moment that is near. Returns whether it holds.
    @discardableResult func scrub(to p: Double, reach: Double) -> Bool {
        stop()
        mode = .steps
        let p = p.clamped(0, Double(stages.count) - 0.0001), i = min(Int(p), stages.count - 1)
        // The end of the previous step counts as near as well.
        let near = [i - 1, i].filter(beats.indices.contains).flatMap { k in beats[k].map { Double(k) + min($0.at, 0.9999) } }.min { abs($0 - p) < abs($1 - p) }
        if let near, abs(near - p) < reach { place = near; return true }
        place = p
        return false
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
    }

    func endSet(now: Date = .now) {
        guard let s = set else { return }
        finished = (min(now, s.ends).timeIntervalSince(s.started), s.seeds)
        set = nil
    }

    /// A single drawing without a clock.
    func finish(now: Date = .now) { finished = (now.timeIntervalSince(opened), [item.seed]) }
}
