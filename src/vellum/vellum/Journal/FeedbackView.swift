import Analysis
import Exercises
import Geometry
import Journal
import SceneCore
import StageEngine
import SwiftUI

/// What was measured in a drawing: one thing that is right, and at most two to work on, shown on the drawing itself.
struct FeedbackPane: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let entry: JournalEntry
    let page: CGImage?
    @State private var critique: Critique?
    @State private var words: [String: String] = [:]
    @State private var chosen: String?
    @State private var isWide = false
    @State private var height = 600.0
    @State private var showsAll = false

    private struct Subject: Equatable { var page: Data; var isReady: Bool }

    var body: some View {
        Group {
            if isWide {
                HStack(alignment: .top, spacing: 24) { drawing; ScrollView { cards.padding(.vertical, 4) }.frame(width: 340).scrollBounceBehavior(.basedOnSize) }
            } else {
                VStack(spacing: 12) { drawing.frame(maxHeight: max(height * 0.52, 160)); ScrollView { cards.padding(.bottom, 8) }.scrollBounceBehavior(.basedOnSize) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { isWide = $0.width > 700; height = $0.height }
        .task(id: Subject(page: entry.page, isReady: page != nil)) { await review() }
    }

    private var all: [Finding] { critique.map { ($0.strength.map { [$0] } ?? []) + $0.fixes } ?? [] }
    private var shown: Finding? { (critique?.findings ?? []).first { $0.id == chosen } ?? all.first { $0.id == chosen } }

    private var drawing: some View {
        VStack(spacing: 8) {
            ZoomablePage(image: page, title: entry.title, marks: shown?.marks ?? [])
                .aspectRatio(page.map { Double($0.width) / Double($0.height) }, contentMode: .fit)
                .animation(reduceMotion ? nil : .snappy, value: chosen)
            if let marks = shown?.marks, !marks.isEmpty {
                HStack(spacing: 18) {
                    if marks.contains(where: { $0.role == .drawn }) { legend("What you drew", .drawn) }
                    legend(shown?.kind == .values ? "Edge of the shadow" : "Where it belongs", .right)
                }
                .font(.caption).foregroundStyle(Theme.quiet)
            }
        }
    }
    private func legend(_ s: LocalizedStringKey, _ r: Finding.Mark.Role) -> some View {
        HStack(spacing: 6) { Path { $0.move(to: CGPoint(x: 0, y: 5)); $0.addLine(to: CGPoint(x: 24, y: 5)) }.stroke(MarkLayer.colour(r), style: MarkLayer.style(r, 2.5)).frame(width: 24, height: 10); Text(s) }
    }

    @ViewBuilder private var cards: some View {
        if let c = critique {
            VStack(alignment: .leading, spacing: 12) {
                if c.sureness == .none {
                    ContentUnavailableView { Label("No feedback for this one", systemImage: "questionmark.square.dashed") } description: { Text(c.remarks.joined(separator: " ")) }
                } else {
                    if let s = c.strength { card(s, "What works", "checkmark.seal", isStrength: true) }
                    ForEach(Array(c.fixes.enumerated()), id: \.element.id) { i, f in card(f, c.fixes.count > 1 ? "Work on this, \(i + 1) of \(c.fixes.count)" : "Work on this", "pencil.and.outline", isStrength: false) }
                    ForEach(c.remarks, id: \.self) { Label($0, systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.quiet) }
                    DisclosureGroup("All \(c.findings.count) measurements", isExpanded: $showsAll) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(c.findings) { f in
                                Button { chosen = f.id } label: {
                                    HStack(alignment: .firstTextBaseline) {
                                        Image(systemName: f.sureness < 0.5 ? "questionmark.circle" : f.error > 1 ? "circle.lefthalf.filled" : "checkmark.circle").foregroundStyle(f.error > 1 && f.sureness >= 0.5 ? Theme.sanguine : Theme.ink.opacity(0.6))
                                        Text(f.statement + (f.sureness < 0.5 ? " Hard to see, so this may be wrong." : "")).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .fontWeight(chosen == f.id ? .semibold : .regular)
                                .accessibilityAddTraits(chosen == f.id ? .isSelected : [])
                            }
                        }
                        .padding(.top, 8)
                    }
                    .font(.footnote)
                }
            }
        } else {
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Measuring your drawing") }.foregroundStyle(Theme.quiet).frame(maxWidth: .infinity).padding()
        }
    }

    private func card(_ f: Finding, _ heading: String, _ symbol: String, isStrength: Bool) -> some View {
        Button { chosen = f.id } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label(heading, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(isStrength ? Theme.bluePencil : Theme.sanguine)
                Text(f.title).font(.cardTitle)
                Text(f.statement).font(.callout).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if !isStrength { Text(words[f.id] ?? f.advice).font(.callout).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.card, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(chosen == f.id ? Theme.ink.opacity(0.55) : .clear, lineWidth: 1.5) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows this on your drawing")
        .accessibilityAddTraits(chosen == f.id ? .isSelected : [])
    }

    private func review() async {
        guard let page, let scene = entry.scene else { return }
        critique = nil
        words = [:]
        let tonal: Set<StageKind> = [.shadowShapes, .masses, .planes, .fullValue, .edges]
        let c = await Critic.review(page, scene: scene, judgesValues: Course.drill(entry.drillID).map { !tonal.isDisjoint(with: $0.stages) } ?? true)
        guard !Task.isCancelled else { return }
        gently { critique = c; chosen = c.fixes.first?.id ?? c.strength?.id }
        // The measurements are there at once; better sentences follow if this device can make them.
        for f in c.fixes {
            let w = await Coach.advice(for: f)
            guard !Task.isCancelled else { return }
            if let w { gently { words[f.id] = w } }
        }
    }
}

/// Findings drawn over the page. The two kinds of line differ in colour and in style.
struct MarkLayer: View {
    let marks: [Finding.Mark]

    static func colour(_ r: Finding.Mark.Role) -> Color { r == .drawn ? Color(red: 0.8, green: 0.27, blue: 0.13) : Color(red: 0.1, green: 0.38, blue: 0.8) }
    static func style(_ r: Finding.Mark.Role, _ w: Double) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round, dash: r == .drawn ? [] : [w * 3, w * 2.2]) }

    var body: some View {
        Canvas { c, size in
            // Page units: the height is 1.
            for r in [Finding.Mark.Role.drawn, .right] {
                var p = Path()
                for m in marks where m.role == r { p.addLines(m.points.map { CGPoint(x: $0.x * size.height, y: $0.y * size.height) }) }
                c.stroke(p, with: .color(Self.colour(r).opacity(0.85)), style: Self.style(r, max(size.height / 260, 1.6)))
            }
        }
        .accessibilityHidden(true)
    }
}
