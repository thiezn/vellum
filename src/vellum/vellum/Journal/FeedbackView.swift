import Analysis
import Exercises
import Geometry
import Journal
import SceneCore
import StageEngine
import SwiftUI
import simd

/// The feedback that fits a drawing: against the scene it was made from, or on everything that fills a page of practice.
struct Feedback: View {
    let entry: JournalEntry
    let page: CGImage?
    var body: some View { if let p = Course.drill(entry.drillID)?.page { PageReviewPane(entry: entry, page: page, kind: p.kind) } else { FeedbackPane(entry: entry, page: page) } }
}

/// What was measured in a drawing, shown on the drawing itself: one thing at a time with the picture as large as it can be,
/// or everything in a list beside it.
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
    @State private var zoom = Zoom(isKept: false)
    @AppStorage("feedbackIsList") private var isList = false
    /// Goes to the part of the drawing that a finding is about.
    @AppStorage("feedbackGoesCloser") private var goesCloser = true
    @State private var hidden: Set<Finding.Mark.Role> = []

    private struct Subject: Equatable { var page: Data; var isReady: Bool }

    var body: some View {
        Group {
            if !isList { VStack(spacing: 10) { drawing; if critique?.sureness == Critique.Sureness.none || critique == nil { cards } else { oneAtATime } } } else if isWide {
                HStack(alignment: .top, spacing: 20) { drawing; ScrollView { cards.padding(.vertical, 4) }.frame(width: 330).scrollBounceBehavior(.basedOnSize) }
            } else {
                VStack(spacing: 12) { drawing.frame(maxHeight: max(height * 0.52, 160)); ScrollView { cards.padding(.bottom, 8) }.scrollBounceBehavior(.basedOnSize) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { isWide = $0.width > 700; height = $0.height }
        .task(id: Subject(page: entry.page, isReady: page != nil)) { await review() }
        .onChange(of: chosen) { look() }
        .onChange(of: goesCloser) { look() }
    }

    private var all: [Finding] { critique.map { ($0.strength.map { [$0] } ?? []) + $0.fixes } ?? [] }
    private var shown: Finding? { (critique?.findings ?? []).first { $0.id == chosen } ?? all.first { $0.id == chosen } }
    private var marks: [Finding.Mark] { (shown?.marks ?? []).filter { !hidden.contains($0.role) } }

    /// The part of the page that the chosen finding is about, with some room around it.
    private var area: CGRect? {
        let p = (shown?.marks ?? []).flatMap(\.points)
        guard let first = p.first else { return nil }
        let lo = p.reduce(first) { simd_min($0, $1) }, hi = p.reduce(first) { simd_max($0, $1) }, m = 0.06
        return CGRect(x: lo.x - m, y: lo.y - m, width: hi.x - lo.x + 2 * m, height: hi.y - lo.y + 2 * m)
    }
    private func look() { if !zoom.isLocked { zoom.go(to: goesCloser ? area.map { .area($0) } ?? .fit : .fit) } }

    // MARK: The drawing

    private var drawing: some View {
        Group {
            if let page {
                ZoomStage(aspect: Double(page.width) / Double(page.height), zoom: zoom) { frame, seen in
                    Image(page, scale: 1, label: Text("Your drawing, \(entry.title)")).resizable().placed(over: frame)
                    // The rest of the page steps back.
                    if let area, !marks.isEmpty {
                        Canvas { c, size in
                            let k = size.height / seen.height, r = CGRect(x: (area.minX - seen.minX) * k, y: (area.minY - seen.minY) * k, width: area.width * k, height: area.height * k).insetBy(dx: 8, dy: 8)
                            c.addFilter(.blur(radius: 14))
                            c.fill(Path { p in p.addRect(CGRect(origin: .zero, size: size).insetBy(dx: -60, dy: -60)); p.addRoundedRect(in: r, cornerSize: CGSize(width: 24, height: 24)) }, with: .color(Theme.paper.opacity(0.62)), style: FillStyle(eoFill: true))
                        }
                        .placed(seen, in: frame)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    MarkLayer(marks: marks, seen: seen).placed(seen, in: frame)
                } labels: { _ in }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .overlay(alignment: .bottomLeading) { ZoomMenu(zoom: zoom).padding(8) }
        .overlay(alignment: .bottomTrailing) { legends.padding(8) }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 2) {
                icon("Go to the part it is about", "scope", $goesCloser)
                icon("Show everything in a list", "list.bullet.rectangle", $isList)
            }
            .padding(3).background(Theme.paper.opacity(0.92), in: .capsule).overlay { Capsule().stroke(Theme.ink.opacity(0.2)) }.padding(8)
        }
        .environment(\.colorScheme, .light)
    }

    private func icon(_ title: String, _ symbol: String, _ isOn: Binding<Bool>) -> some View {
        Button { gently { isOn.wrappedValue.toggle() } } label: {
            Image(systemName: symbol).frame(width: 36, height: 30).foregroundStyle(isOn.wrappedValue ? Theme.paper : Theme.ink).background { if isOn.wrappedValue { Capsule().fill(Theme.ink) } }.contentShape(.capsule)
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    /// Says what the two kinds of line are. A tap takes one away, to see the pencil line under it.
    @ViewBuilder private var legends: some View {
        if let all = shown?.marks, !all.isEmpty {
            VStack(alignment: .trailing, spacing: 6) {
                if all.contains(where: { $0.role == .drawn }) { legend("What you drew", .drawn) }
                legend(shown?.kind == .values ? "Edge of the shadow" : "Where it belongs", .right)
            }
        }
    }
    private func legend(_ s: LocalizedStringKey, _ r: Finding.Mark.Role) -> some View {
        let isHidden = hidden.contains(r)
        return Button { if isHidden { hidden.remove(r) } else { hidden.insert(r) } } label: {
            HStack(spacing: 7) {
                Path { $0.move(to: CGPoint(x: 1, y: 5)); $0.addLine(to: CGPoint(x: 23, y: 5)) }.stroke(MarkLayer.colour(r), style: MarkLayer.style(r, 2.5)).frame(width: 24, height: 10).opacity(isHidden ? 0.25 : 1)
                Text(s).strikethrough(isHidden)
            }
            .font(.caption.weight(.medium)).foregroundStyle(isHidden ? Theme.quiet : Theme.ink)
            .padding(.horizontal, 10).frame(height: 26).background(Theme.paper.opacity(0.92), in: .capsule).overlay { Capsule().stroke(Theme.ink.opacity(0.2)) }.contentShape(.capsule)
        }
        .buttonStyle(.plain).help("Show or hide these lines").accessibilityValue(isHidden ? "Hidden" : "Shown")
    }

    // MARK: One at a time

    private var oneAtATime: some View {
        let items = all, i = items.firstIndex { $0.id == chosen }
        return HStack(spacing: 14) {
            Button("Before", systemImage: "chevron.left") { chosen = items[max((i ?? 1) - 1, 0)].id }.disabled(items.isEmpty || i == 0).keyboardShortcut(.leftArrow, modifiers: [])
            ZStack(alignment: .topLeading) {
                // All of them take part in the layout, so that the picture keeps its size from one to the next.
                ForEach(items) { f in single(f, isStrength: f.id == critique?.strength?.id).opacity(f.id == chosen ? 1 : 0).accessibilityHidden(f.id != chosen) }
                if i == nil, let f = shown { single(f, isStrength: f.error < 1).background(Theme.card) }
                if items.isEmpty { Text(critique?.remarks.joined(separator: " ") ?? "").foregroundStyle(Theme.quiet) }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                if items.count > 1 {
                    HStack(spacing: 6) { ForEach(Array(items.enumerated()), id: \.element.id) { k, f in Circle().fill(f.id == critique?.strength?.id ? Theme.bluePencil : Theme.sanguine).opacity(k == i ? 1 : 0.28).frame(width: 7, height: 7) } }.accessibilityHidden(true)
                }
            }
            Button("After", systemImage: "chevron.right") { chosen = items[min((i ?? -1) + 1, items.count - 1)].id }.disabled(items.isEmpty || i == items.count - 1).keyboardShortcut(.rightArrow, modifiers: [])
        }
        .labelStyle(.iconOnly).buttonStyle(.glass)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .frame(maxWidth: 900)
    }

    private func single(_ f: Finding, isStrength: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: isStrength ? "checkmark.seal" : "pencil.and.outline").foregroundStyle(isStrength ? Theme.bluePencil : Theme.sanguine)
                Text(f.title).font(.cardTitle)
                Text(isStrength ? "What works" : "Work on this").font(.caption.weight(.semibold)).foregroundStyle(isStrength ? Theme.bluePencil : Theme.sanguine)
            }
            Text(f.statement).font(.callout).wraps()
            if !isStrength { Text(words[f.id] ?? f.advice).font(.callout).foregroundStyle(Theme.quiet).wraps() }
        }
        .multilineTextAlignment(.leading)
        .padding(.trailing, 40)
    }

    // MARK: Everything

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

/// Findings drawn over the page. The two kinds of line differ in colour and in style, and stay equally thin at every size.
struct MarkLayer: View {
    let marks: [Finding.Mark]
    /// The part of the page that this view covers, in page heights.
    let seen: CGRect

    static func colour(_ r: Finding.Mark.Role) -> Color { r == .drawn ? Color(red: 0.8, green: 0.27, blue: 0.13) : Color(red: 0.1, green: 0.38, blue: 0.8) }
    static func style(_ r: Finding.Mark.Role, _ w: Double) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round, dash: r == .drawn ? [] : [w * 3, w * 2.2]) }

    var body: some View {
        Canvas { c, size in
            let k = size.height / seen.height, w = Double(size.height / 240).clamped(1.8, 2.6)
            for r in [Finding.Mark.Role.drawn, .right] {
                var p = Path()
                for m in marks where m.role == r { p.addLines(m.points.map { CGPoint(x: ($0.x - seen.minX) * k, y: ($0.y - seen.minY) * k) }) }
                c.stroke(p, with: .color(.white.opacity(0.55)), style: Self.style(r, w * 1.9))
                c.stroke(p, with: .color(Self.colour(r).opacity(0.9)), style: Self.style(r, w))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
