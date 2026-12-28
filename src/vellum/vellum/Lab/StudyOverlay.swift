import Interaction
import Geometry
import SceneCore
import StageEngine
import SwiftUI
import simd

/// Cross-contours, edge kinds, light rays and lamps, drawn over the picture.
struct StudyOverlay: View {
    let study: Study
    let spec: SceneSpec
    let selectedLight: Int?
    let showsLamps: Bool
    let frame: PlateFrame

    /// Each kind of edge has its own colour, width and dash, so that colour is never the only sign.
    static func style(_ q: EdgeQuality) -> (colour: Color, stroke: StrokeStyle) {
        switch q {
        case .hard: (Theme.sanguine, StrokeStyle(lineWidth: 3.5, lineCap: .round))
        case .firm: (Theme.ochre, StrokeStyle(lineWidth: 3, lineCap: .round))
        case .soft: (Theme.bluePencil, StrokeStyle(lineWidth: 5, lineCap: .butt, dash: [7, 4]))
        case .lost: (Theme.ink, StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 7]))
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !study.crossContours.isEmpty { StrokeCanvas(strokes: study.crossContours, frame: frame, ink: Theme.bluePencil, scale: 1.6) }
            Canvas { context, _ in
                func path(_ p: [V2]) -> Path { Path { $0.addLines(p.map(frame.view)) } }
                for r in study.edges {
                    let s = Self.style(r.quality)
                    context.stroke(path(r.points), with: .color(s.colour), style: s.stroke)
                }
                for r in study.light?.rays ?? [] {
                    if let plan = r.plan { context.stroke(path([plan.0, plan.1]), with: .color(Theme.ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])) }
                    context.stroke(path([r.line.0, r.line.1]), with: .color(Theme.ochre), lineWidth: 2)
                    let end = frame.view(r.line.1)
                    context.fill(Path(ellipseIn: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)), with: .color(Theme.ochre))
                }
                guard showsLamps else { return }
                for l in LabInteraction.lamps(spec) {
                    let p = frame.view(l.place), isSelected = l.id == selectedLight
                    if let foot = l.foot {
                        // A plumb line places the lamp above the ground.
                        context.stroke(path([l.place, foot]), with: .color(Theme.ink.opacity(0.6)), style: StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
                        let f = frame.view(foot)
                        context.fill(Path(ellipseIn: CGRect(x: f.x - 6, y: f.y - 2.5, width: 12, height: 5)), with: .color(Theme.ink.opacity(0.45)))
                    }
                    let disc = Path(ellipseIn: CGRect(x: p.x - 15, y: p.y - 15, width: 30, height: 30))
                    context.fill(disc, with: .color(l.isOn ? Theme.ochre : .gray))
                    context.stroke(disc, with: .color(.white), lineWidth: isSelected ? 3 : 1.5)
                    context.draw(Text(Image(systemName: l.isOn ? "lightbulb.fill" : "lightbulb.slash")).font(.system(size: 14)).foregroundStyle(.white), at: p)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Names attached to places in a picture. Tap one to read what it is.
struct CalloutLabels: View {
    let callouts: [Callout]
    let frame: PlateFrame
    /// The part of the canvas that no control covers.
    let free: CGRect
    /// The ones to show now. The others keep their room, so that nothing moves when they come.
    var shown: Set<Int>?
    @State private var open: Int?
    @State private var sizes: [String: CGSize] = [:]

    var body: some View {
        let anchors = callouts.map { m in frame.view(m.anchor) }.map { V2($0.x, $0.y) }
        let middle = anchors.isEmpty ? V2.zero : anchors.reduce(.zero, +) / Double(anchors.count)
        let tags = callouts.map { m in sizes[m.text].map { V2($0.width, $0.height) } ?? V2(110, 30) }
        let places = LabelLayout.place(anchors, sizes: tags, around: middle, in: V2(free.minX + 8, free.minY), V2(free.maxX - 8, free.maxY), reach: 30)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for i in callouts.indices where shown?.contains(i) ?? true {
                    let a = CGPoint(x: anchors[i].x, y: anchors[i].y), b = CGPoint(x: places[i].x, y: places[i].y)
                    let line = Path { $0.move(to: a); $0.addLine(to: b) }
                    context.stroke(line, with: .color(.white.opacity(0.8)), lineWidth: 3)
                    context.stroke(line, with: .color(Theme.ink), lineWidth: 1.2)
                    let dot = Path(ellipseIn: CGRect(x: a.x - 4, y: a.y - 4, width: 8, height: 8))
                    context.fill(dot, with: .color(Theme.ink))
                    context.stroke(dot, with: .color(.white), lineWidth: 1.5)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            ForEach(Array(callouts.enumerated()), id: \.offset) { i, m in
                Button { open = i } label: {
                    Text(m.text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.paper, in: .capsule)
                        .overlay { Capsule().stroke(Theme.ink.opacity(0.35)) }
                }
                .buttonStyle(.plain)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { sizes[m.text] = $0 }
                .popover(isPresented: Binding { open == i } set: { if !$0 { open = nil } }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(m.text).font(.headline)
                        if !m.detail.isEmpty { Text(m.detail).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                    }
                    .padding()
                    .frame(width: 280)
                    .presentationCompactAdaptation(.popover)
                }
                .accessibilityHint(m.detail)
                .opacity(shown?.contains(i) ?? true ? 1 : 0)
                .allowsHitTesting(shown?.contains(i) ?? true)
                .accessibilityHidden(!(shown?.contains(i) ?? true))
                .animation(.easeOut(duration: 0.2), value: shown)
                .position(x: places[i].x, y: places[i].y)
            }
        }
    }
}
