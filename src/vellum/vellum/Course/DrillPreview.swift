import Exercises
import Interaction
import Geometry
import SceneCore
import StageEngine
import SwiftUI

/// A drill to open: from the course with a seed, or one of the learner's own.
struct DrillItem: Hashable, Identifiable {
    var drill: Drill
    var seed: UInt64
    /// Set for the learner's own drills, which have one fixed scene.
    var scene: SceneSpec?
    var title: String { ownTitle ?? drill.title }
    var ownTitle: String?
    var id: String { "\(drill.id).\(seed).\(ownTitle ?? "")" }

    init(_ drill: Drill, seed: UInt64) {
        self.drill = drill
        self.seed = seed
    }

    init(own title: String, scene: SceneSpec, basedOn drill: Drill) {
        self.drill = drill
        seed = 0
        self.scene = scene
        ownTitle = title
    }

    static func fresh(_ drill: Drill) -> DrillItem { DrillItem(drill, seed: .random(in: 1...999_999)) }
}

/// The finished drawing of a drill, small, for cards. Made once and kept while the app runs.
struct DrillPreview: View {
    let drill: Drill
    var seed: UInt64 = 1
    @State private var picture: (strokes: [Stroke], aspect: Double)?
    private static var made: [String: (strokes: [Stroke], aspect: Double)] = [:]

    var body: some View {
        GeometryReader { g in
            if let picture {
                let height = min(g.size.height, g.size.width / picture.aspect)
                StrokeCanvas(strokes: picture.strokes, frame: PlateFrame(rect: CGRect(x: (g.size.width - height * picture.aspect) / 2, y: (g.size.height - height) / 2, width: height * picture.aspect, height: height)), scale: 1.5)
                    .transition(.opacity)
            }
        }
        .task(id: drill.id) {
            let key = "\(drill.id).\(seed)"
            if let p = Self.made[key] { picture = p; return }
            let p = await Self.make(drill, seed)
            Self.made[key] = p
            withAnimation(.easeOut(duration: 0.25)) { picture = p }
        }
        .accessibilityHidden(true)
    }

    @concurrent private static func make(_ d: Drill, _ seed: UInt64) async -> (strokes: [Stroke], aspect: Double) {
        if let p = d.page { return (p.example(seed: seed), PageTask.aspect) }
        let scene = Generator.scene(d, seed: seed)
        return (finished(d, scene), scene.camera.frame.aspect)
    }

    /// The last step of a drill with its construction under it.
    nonisolated static func finished(_ d: Drill, _ scene: SceneSpec) -> [Stroke] {
        let builder = StageBuilder(scene, quality: .quick)
        let last = d.stages[d.stages.count - 1]
        // Construction faintly under the last step, as on a real sheet.
        let under = d.stages.dropLast().filter(\.staysOnSheet).flatMap { k in builder.stage(k).strokes.map { s in var t = s; t.strength *= k == .contour ? 0.8 : 0.4; return t } }
        return (last == .thumbnails || last == .formats ? [] : under) + builder.stage(last).strokes
    }
}

/// Paper with a drawing on it, the look of every card in the studio.
struct PaperCard<Content: View>: View {
    var aspect = 4.0 / 3
    @ViewBuilder let content: Content
    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { content.padding(6) }
            .sheetOfPaper()
            .clipShape(.rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).stroke(Theme.ink.opacity(0.08)) }
    }
}

/// Three marks for the three levels of a concept.
struct LevelMarks: View {
    let level: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(i < level ? Theme.sanguine : Theme.ink.opacity(0.15)).frame(width: 16, height: 4)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(level) of 3 levels done")
    }
}

extension View {
    /// Light paper, also in dark mode: a drawing with light and dark swapped would teach the wrong thing.
    func sheetOfPaper() -> some View { background(Theme.card).background(Theme.paper).environment(\.colorScheme, .light) }

    /// Lifts a card under the pointer.
    func cardHover() -> some View {
        #if os(iOS)
        contentShape(.rect).hoverEffect(.lift)
        #else
        contentShape(.rect).modifier(MacHover())
        #endif
    }
}

#if os(macOS)
private struct MacHover: ViewModifier {
    @State private var isOver = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.scaleEffect(isOver && !reduceMotion ? 1.015 : 1).animation(.snappy(duration: 0.2), value: isOver).onHover { isOver = $0 }
    }
}
#endif
