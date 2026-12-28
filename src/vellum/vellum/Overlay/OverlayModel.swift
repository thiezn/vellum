import CoreGraphics
import Exercises
import Geometry
import Observation
import SceneCore
import StageEngine
import SwiftUI

/// A drawing to lay over the learner's paper, step by step.
struct OverlaySubject: Identifiable, Hashable {
    var title: String
    var scene: SceneSpec
    var kinds: [StageKind]
    /// The step to begin with.
    var start = 0
    var id: String { title }
}

#if os(iOS)
import Analysis

/// What is laid over the paper, and where the paper is.
@Observable final class OverlayModel {
    /// How the page is found.
    enum Finder: String, CaseIterable, Identifiable {
        case page = "Page", marks = "Marks", hand = "By hand"
        var id: Self { self }
        var symbol: String { switch self { case .page: "doc.viewfinder"; case .marks: "smallcircle.filled.circle"; case .hand: "hand.draw" } }
    }
    enum Ink: String, CaseIterable, Identifiable {
        case blue = "Blue", red = "Red", black = "Black"
        var id: Self { self }
        var colour: CGColor { switch self { case .blue: CGColor(srgbRed: 0.05, green: 0.3, blue: 0.85, alpha: 1); case .red: CGColor(srgbRed: 0.8, green: 0.12, blue: 0.08, alpha: 1); case .black: CGColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1) } }
    }
    enum Condition: Equatable { case starting, moving, dark, searching, found, lost, denied, failed(String) }

    let subject: OverlaySubject
    private(set) var stages: [Stage] = []
    var step: Int { didSet { if step != oldValue { draw() } } }
    var ink = Ink.blue { didSet { draw() } }
    var showsEarlier = true { didSet { draw() } }
    var opacity = 0.75
    /// Size of the drawing against the largest that fits on the page.
    var scale = 1.0
    /// Move of the drawing over the page, in metres.
    var shift = V2.zero
    var hidesUnderHand = true
    /// Nil measures the sheet.
    var paper: Sheet?
    var finder = Finder.page { didSet { if finder != oldValue { finderChanged() } } }
    var isLocked = false
    var condition = Condition.starting
    private(set) var tracker = PageTracker()
    private(set) var picture: CGImage?
    private(set) var searchBegan = Date.now
    private var work: Task<Void, Never>?

    init(_ s: OverlaySubject) {
        subject = s
        step = s.start
    }

    var aspect: Double { subject.scene.camera.frame.aspect }
    var pose: PagePose? { tracker.isSure ? tracker.pose : nil }
    var stage: Stage? { stages.indices.contains(step) ? stages[step] : nil }

    func prepare() async {
        guard stages.isEmpty else { return }
        stages = await Self.build(subject)
        step = step.clamped(0, max(stages.count - 1, 0))
        draw()
    }
    @concurrent private static func build(_ s: OverlaySubject) async -> [Stage] { StageBuilder(s.scene).stages(s.kinds) }

    /// The current step as a picture with a clear ground.
    private func draw() {
        guard let stage else { return }
        let under = showsEarlier && stage.id != StageKind.thumbnails.rawValue && stage.id != StageKind.formats.rawValue ? zip(subject.kinds, stages).prefix(step).filter { $0.0.staysOnSheet }.flatMap(\.1.strokes) : []
        let strokes = stage.strokes, colour = ink.colour, aspect = aspect
        work?.cancel()
        work = Task {
            let made = await Self.render(strokes, under, colour, aspect)
            if !Task.isCancelled { picture = made }
        }
    }

    @concurrent private static func render(_ strokes: [Stroke], _ under: [Stroke], _ ink: CGColor, _ aspect: Double) async -> CGImage? {
        let long = 2400.0, w = aspect >= 1 ? long : long * aspect, h = w / aspect
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: h)
        c.scaleBy(x: 1, y: -1)
        // Seen through a camera thin lines vanish, so everything is a little stronger than on a sheet.
        func strong(_ s: [Stroke]) -> [Stroke] { s.map { var t = $0; t.weight = max(t.weight * 2, 1.7); t.strength = min(max(t.strength * 1.6, 0.75), 1.6); return t } }
        let r = CGRect(x: 0, y: 0, width: w, height: h)
        PlateRenderer.draw(strong(under), in: c, rect: r, ink: ink, opacity: 0.9)
        PlateRenderer.draw(strong(strokes), in: c, rect: r, ink: ink, opacity: 2)
        return c.makeImage()
    }

    /// Width and height of the drawing on this page, in metres.
    func size(on page: PagePose) -> V2 {
        // Between marks the drawing may use all the room; on a bare page it keeps a margin.
        let room = page.size * (finder == .marks ? 1 : 0.92), h = min(room.y, room.x / aspect)
        return V2(h * aspect, h) * scale
    }

    // MARK: Finding

    private func finderChanged() {
        isLocked = false
        if finder != .hand { tracker.reset(); condition = .searching }
        searchBegan = .now
    }
    func saw(_ p: PagePose, viewerUp: V3) {
        guard !isLocked, finder != .hand else { return }
        tracker.add(p, viewerUp: viewerUp, isUpright: finder == .marks)
        condition = .found
    }
    func put(_ p: PagePose) { tracker.set(p) }
    func turn() { tracker.turn(1) }
    func searchAgain() {
        tracker.reset()
        isLocked = false
        searchBegan = .now
        condition = .searching
    }

    func locate(_ corners: Quad, lens: Lens, up: V3, ground: (V3) -> Double?) -> PagePose? {
        PagePose.locate(corners, lens: lens, paper: paper, isMarks: finder == .marks, up: up, ground: ground)
    }

    var hint: String {
        switch condition {
        case .starting: "Move the device slowly over the table"
        case .moving: "Slower, please"
        case .dark: "More light or more table in view helps the camera"
        case .denied: "Vellum may not use the camera"
        case .failed(let s): s
        case .lost, .searching:
            finder == .hand ? "Drag each corner to a corner of your page"
                : finder == .marks ? "Show all four marks to the camera"
                : Date.now.timeIntervalSince(searchBegan) > 8 ? "The page does not stand out. Try marks, or set the corners by hand." : "Show the whole page to the camera"
        case .found: isLocked ? "Locked. Put the device on a stand and draw." : finder == .hand ? "Drag each corner to a corner of your page" : pose == nil ? "Hold still" : "Page found. Lock it before your hand covers it."
        }
    }
}
#endif
