import Analysis
import Exercises
import Geometry
import Interaction
import Journal
import StageEngine
import SwiftUI
import simd

/// A page of practice after it was photographed: everything that was found on it, the best and what could be better, and any one of
/// them alone with its guide lines while the rest of the page steps back.
struct PageReviewPane: View {
    let entry: JournalEntry
    let page: CGImage?
    let kind: PageKind
    @State private var reading: PageReading?
    @State private var chosen: Int?
    @State private var show = Show.all
    @State private var zoom = Zoom(isKept: false)
    @State private var showsGuides = true
    @AppStorage("feedbackGoesCloser") private var goesCloser = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Show: Hashable { case all, great, improve }
    private struct Subject: Equatable { var page: Data; var isReady: Bool }
    private var item: PageItem? { chosen.flatMap { i in reading?.items.first { $0.id == i } } }
    private var listed: [PageItem] { guard let r = reading else { return [] }; return switch show { case .all: r.items; case .great: r.great; case .improve: r.improve } }

    var body: some View {
        VStack(spacing: 10) { drawing; card }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: Subject(page: entry.page, isReady: page != nil)) {
                guard let page else { return }
                (reading, chosen, show) = (nil, nil, .all)
                let r = await PageReader.read(page, as: kind)
                guard !Task.isCancelled else { return }
                gently { reading = r }
                #if DEBUG
                if let i = UserDefaults.standard.string(forKey: "item").flatMap(Int.init) { chosen = i }
                #endif
            }
            #if DEBUG && os(macOS)
            .task { await act() }
            #endif
            .onChange(of: chosen) { look() }
            .onChange(of: goesCloser) { look() }
    }

    #if DEBUG && os(macOS)
    /// The App Store preview: one box alone, then the next one, which has something to improve.
    private func act() async {
        let demo = Demo.shared
        guard demo.plays("page") else { return }
        while reading == nil { await demo.rest(0.05) }
        let first = max((reading?.improve.first?.id ?? 6) - 1, 0)
        await demo.begin()
        await demo.rest(0.45)
        let p = demo.places["badge \(first)"] ?? .zero
        await demo.point(at: CGPoint(x: p.midX, y: p.midY), in: 0.6)
        await demo.press { chosen = first }
        await demo.rest(1.0)
        let q = demo.places["after"] ?? .zero
        await demo.point(at: CGPoint(x: q.midX, y: q.midY), in: 0.5)
        await demo.press { step(1) }
    }
    #endif

    private func look() {
        guard !zoom.isLocked else { return }
        guard goesCloser, let item else { zoom.go(to: .fit); return }
        let lo = item.region.reduce(item.centre) { simd_min($0, $1) }, hi = item.region.reduce(item.centre) { simd_max($0, $1) }, m = max((hi - lo).max() * 0.45, 0.07)
        zoom.go(to: .area(CGRect(x: lo.x - m, y: lo.y - m, width: hi.x - lo.x + 2 * m, height: hi.y - lo.y + 2 * m)))
    }

    // MARK: The page

    private var drawing: some View {
        Group {
            if let page {
                let aspect = Double(page.width) / Double(page.height)
                ZoomStage(aspect: aspect, zoom: zoom, onTap: pick) { frame, _ in
                    Image(page, scale: 1, label: Text("Your page, \(entry.title)")).resizable().placed(over: frame)
                } labels: { frame in
                    if let item { light(item, frame).transition(.opacity) } else { badges(frame) }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: chosen)
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .overlay(alignment: .bottomLeading) { ZoomMenu(zoom: zoom).padding(8) }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 2) {
                icon("Go to the one that is chosen", "scope", $goesCloser)
                icon("Guide lines", "line.3.crossed.swirl.circle", $showsGuides)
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

    /// The nearest one within a finger's reach. Beside all of them, the whole page comes back.
    private func pick(_ p: V2) {
        let near = (reading?.items ?? []).map { ($0.id, $0.distance(to: p)) }.min { $0.1 < $1.1 }
        if let near, near.1 < 0.03, near.0 != chosen { chosen = near.0; if !listed.contains(where: { $0.id == near.0 }) { show = .all } } else { chosen = nil }
    }

    /// One item in full light with its own lines.
    private func light(_ item: PageItem, _ frame: PlateFrame) -> some View {
        Canvas { c, _ in
            func at(_ p: V2) -> CGPoint { frame.view(p) }
            let m = item.centre, room = item.region.map { p in p + (length(p - m) > 0 ? normalize(p - m) * 0.014 : .zero) }
            c.drawLayer { l in
                l.clip(to: Path(frame.rect))
                l.addFilter(.blur(radius: 6))
                l.fill(Path { p in p.addRect(frame.rect.insetBy(dx: -40, dy: -40)); p.addLines(room.map(at)); p.closeSubpath() }, with: .color(Theme.paper.opacity(0.78)), style: FillStyle(eoFill: true))
            }
            if showsGuides {
                let colours = [Color(red: 0.8, green: 0.27, blue: 0.13), Color(red: 0.1, green: 0.38, blue: 0.8), Color(red: 0.16, green: 0.5, blue: 0.28)]
                for g in item.guides { c.stroke(Path { $0.addLines(g.points.map(at)) }, with: .color(colours[g.family % 3].opacity(g.isHidden ? 0.75 : 0.6)), style: StrokeStyle(lineWidth: g.isHidden ? 1.6 : 1.2, lineCap: .round, dash: g.isHidden ? [2, 4] : [])) }
            }
            for r in [Finding.Mark.Role.drawn, .right] {
                let p = Path { p in for k in item.marks where k.role == r { p.addLines(k.points.map(at)) } }
                c.stroke(p, with: .color(.white.opacity(0.5)), style: MarkLayer.style(r, 4.4))
                c.stroke(p, with: .color(MarkLayer.colour(r).opacity(0.9)), style: MarkLayer.style(r, 2.4))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func badges(_ frame: PlateFrame) -> some View {
        ForEach(listed) { i in
            let corner = i.region.max { $0.x - $0.y < $1.x - $1.y } ?? i.centre, p = frame.view(corner)
            Button { chosen = i.id } label: {
                Image(systemName: symbol(i)).font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(colour(i), in: .circle).overlay { Circle().stroke(.white, lineWidth: 1.2) }.padding(4).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .demoPlace("badge \(i.id)")
            .position(x: p.x + 4, y: p.y - 4)
            .accessibilityLabel("\(reading?.noun.one.capitalized ?? "") \(i.id + 1), \(i.title)")
        }
    }
    private func symbol(_ i: PageItem) -> String { switch i.verdict { case .great: "star.fill"; case .fine: "checkmark"; case .improve: "pencil"; case .unread: "questionmark" } }
    private func colour(_ i: PageItem) -> Color { switch i.verdict { case .great: Theme.bluePencil; case .fine: Color(white: 0.55); case .improve: Theme.sanguine; case .unread: Color(white: 0.7) } }

    // MARK: Words

    private var card: some View {
        HStack(spacing: 14) {
            Button("Before", systemImage: "chevron.left") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: []).disabled(listed.isEmpty)
            VStack(alignment: .leading, spacing: 5) {
                if let r = reading {
                    if let item {
                        let title = HStack(spacing: 8) { Image(systemName: symbol(item)).foregroundStyle(colour(item)); Text(item.title).font(.cardTitle) }, place = HStack(spacing: 8) {
                            if let n = listed.firstIndex(where: { $0.id == item.id }) { Text("\(n + 1) of \(listed.count)").font(.caption).foregroundStyle(Theme.quiet).monospacedDigit() }
                            Button("Whole page") { chosen = nil }.font(.caption.weight(.semibold)).buttonStyle(.plain).foregroundStyle(Theme.sanguine).keyboardShortcut(.cancelAction)
                        }
                        // Beside each other where there is room, otherwise one above the other.
                        ViewThatFits(in: .horizontal) { HStack { title; Spacer(minLength: 12); place }.lineLimit(1); VStack(alignment: .leading, spacing: 4) { place; title.wraps() } }
                        Text(item.statement).font(.callout).wraps()
                        Text(item.advice).font(.callout).foregroundStyle(Theme.quiet).wraps()
                    } else {
                        Text(r.summary).font(.cardTitle).wraps()
                        Text(([r.items.isEmpty ? nil : "Tap any \(r.noun.one) to see it alone."].compactMap(\.self) + r.remarks).joined(separator: " ")).font(.callout).foregroundStyle(Theme.quiet).wraps()
                        if !r.great.isEmpty || !r.improve.isEmpty {
                            HStack(spacing: 8) {
                                if !r.great.isEmpty { Button("The best", systemImage: "star") { show = .great; chosen = r.great[0].id }.buttonStyle(.glass) }
                                if !r.improve.isEmpty { Button("What to improve", systemImage: "pencil") { show = .improve; chosen = r.improve[0].id }.buttonStyle(.glass) }
                                if show != .all { Button("All") { show = .all }.buttonStyle(.glass) }
                            }
                            .labelStyle(.titleAndIcon)
                        }
                    }
                } else { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading your page") }.foregroundStyle(Theme.quiet) }
            }
            .frame(maxWidth: 760, minHeight: 92, alignment: .leading)
            Button("After", systemImage: "chevron.right") { step(1) }.keyboardShortcut(.rightArrow, modifiers: []).disabled(listed.isEmpty).demoPlace("after")
        }
        .labelStyle(.iconOnly).buttonStyle(.glass)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .frame(maxWidth: 900)
    }

    private func step(_ n: Int) {
        guard !listed.isEmpty else { return }
        guard let i = listed.firstIndex(where: { $0.id == chosen }) else { chosen = (n > 0 ? listed.first : listed.last)?.id; return }
        chosen = listed[(i + n + listed.count) % listed.count].id
    }
}
