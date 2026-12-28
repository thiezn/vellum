import Geometry
import Interaction
import SwiftUI
import simd
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// How large a centimetre is on this screen. Screens report their size, but not always correctly, so it can be checked
/// with a bank card and corrected.
enum Ruler {
    /// Points per centimetre as the system reports it.
    @MainActor static var reported: Double {
        #if os(macOS)
        guard let screen = NSApp?.keyWindow?.screen ?? NSScreen.main, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return 44 }
        let size = CGDisplayScreenSize(id)
        return size.width > 10 ? screen.frame.width / (size.width / 10) : 44
        #else
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        // Pixels per inch: 326 on the small iPads and the older phones, 264 on other iPads, 460 on recent phones.
        let minis: Set = ["iPad14,1", "iPad14,2", "iPad16,1", "iPad16,2"], scale = screen?.nativeScale ?? 2
        let ppi = UIDevice.current.userInterfaceIdiom == .pad ? (minis.contains(machine) ? 326.0 : 264) : scale > 2.5 ? 460 : 326
        return ppi / scale / 2.54
        #endif
    }

    @MainActor private static var key: String {
        #if os(macOS)
        "ruler.\((NSApp?.keyWindow?.screen ?? NSScreen.main)?.localizedName ?? "screen")"
        #else
        "ruler"
        #endif
    }
    /// What the reported size has to be multiplied with on this screen.
    @MainActor static var correction: Double {
        get { let k = UserDefaults.standard.double(forKey: key); return k > 0.3 ? k : 1 }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    @MainActor static var pointsPerCentimetre: Double { reported * correction }
}

/// A sheet to draw on. The picture is shown as large as it would fill this sheet.
enum PaperSize: String, CaseIterable, Identifiable {
    case a6, a5, a4, a3, letter
    var id: Self { self }
    var title: String { self == .letter ? "Letter" : rawValue.uppercased() }
    /// Short and long side in centimetres.
    private var sides: (Double, Double) { switch self { case .a6: (10.5, 14.8); case .a5: (14.8, 21); case .a4: (21, 29.7); case .a3: (29.7, 42); case .letter: (21.6, 27.9) } }
    /// Height of a picture of this shape that just fits on the sheet, turned the best way.
    func height(aspect: Double) -> Double { let (s, l) = sides; return aspect > 1 ? min(s, l / aspect) : min(l, s / aspect) }
}

/// How large a sheet is shown, and which part of it. The choice is kept for the next sheet.
@Observable final class Zoom {
    enum Level: Hashable {
        case fit, paper(PaperSize), width(Double)
        /// As large as this part of the sheet fits in the view, in plate heights.
        case area(CGRect)

        init(_ text: String) {
            let p = text.split(separator: ".", maxSplits: 1).map(String.init)
            if p.count == 2, p[0] == "paper", let s = PaperSize(rawValue: p[1]) { self = .paper(s) } else if p.count == 2, p[0] == "width", let w = Double(p[1]), w > 1 { self = .width(w) } else { self = .fit }
        }
        var text: String { switch self { case .fit, .area: "fit"; case .paper(let s): "paper.\(s.rawValue)"; case .width(let w): "width.\(w)" } }
    }

    private(set) var level: Level { didSet { if isKept { UserDefaults.standard.set(level.text, forKey: "zoom") } } }
    /// Pinching and scrolling keep the size as it is.
    var isLocked: Bool { didSet { if isKept { UserDefaults.standard.set(isLocked, forKey: "zoomLocked") } } }
    /// A size of one's own to come back to, as a width in centimetres.
    private(set) var own: Double? { didSet { UserDefaults.standard.set(own ?? 0, forKey: "zoomOwn") } }
    /// The place on the sheet in the middle of the view. Nil for the middle of the sheet.
    private var centre: V2?
    /// Height in points while it changes.
    private var moving: Double?
    /// Unsnapped height of a pinch.
    private var raw: Double?
    private var size = CGSize.zero
    private var aspect = 1.0
    private var slide: Task<Void, Never>?
    /// False for a view that always begins with the whole sheet.
    private let isKept: Bool

    init(isKept: Bool = true) {
        self.isKept = isKept
        let d = UserDefaults.standard
        level = isKept ? Level(d.string(forKey: "zoom") ?? "") : .fit
        isLocked = isKept && d.bool(forKey: "zoomLocked")
        let w = d.double(forKey: "zoomOwn")
        own = w > 1 ? w : nil
    }

    private func height(of l: Level) -> Double { Self.height(of: l, size, aspect) }
    private static func height(of l: Level, _ size: CGSize, _ aspect: Double) -> Double {
        let fit = max(min(size.height, size.width / aspect), 1)
        return switch l {
        case .fit: fit
        case .paper(let s): s.height(aspect: aspect) * Ruler.pointsPerCentimetre
        case .width(let w): w * Ruler.pointsPerCentimetre / aspect
        case .area(let r): min(size.height / max(r.height, 0.01), size.width / max(r.width, 0.01)).clamped(fit, fit * 4)
        }
    }
    /// The place in the middle of the view when nobody moved the sheet.
    private static func middle(of l: Level, _ aspect: Double) -> V2 { if case .area(let r) = l { V2(r.midX, r.midY) } else { V2(aspect, 1) / 2 } }
    private var height: Double { moving ?? height(of: level) }

    /// Where the sheet lies in the view.
    func rect(in size: CGSize, aspect: Double) -> CGRect {
        self.size == size && self.aspect == aspect ? place(height, centre) : with(size, aspect)
    }
    private func with(_ s: CGSize, _ a: Double) -> CGRect {
        Self.place(moving ?? Self.height(of: level, s, a), centre ?? Self.middle(of: level, a), s, a)
    }
    private func place(_ h: Double, _ c: V2?) -> CGRect { Self.place(h, c ?? Self.middle(of: level, aspect), size, aspect) }
    private static func place(_ h: Double, _ c: V2, _ size: CGSize, _ aspect: Double) -> CGRect {
        let w = h * aspect
        // A sheet smaller than the view lies in its middle; a larger one never leaves a gap at its edge.
        func start(_ length: Double, _ view: Double, _ middle: Double) -> Double { length <= view ? (view - length) / 2 : (view / 2 - middle * h).clamped(view - length, 0) }
        return CGRect(x: start(w, size.width, c.x), y: start(h, size.height, c.y), width: w, height: h)
    }
    func lay(out size: CGSize, aspect: Double) {
        guard size.width > 8, size.height > 8 else { return }
        self.size = size
        if abs(aspect - self.aspect) > 1e-6 { centre = nil }
        self.aspect = aspect
    }

    /// Width of the sheet as it is shown now, in centimetres.
    var centimetres: Double { height * aspect / Ruler.pointsPerCentimetre }
    var title: String {
        switch level {
        case .fit: "Fit"
        case .area: "Closer"
        case .paper(let s): "\(s.title), true size"
        case .width: "\(centimetres.formatted(.number.precision(.fractionLength(centimetres < 10 ? 1 : 0)))) cm wide"
        }
    }
    var isLargerThanView: Bool { height > size.height + 1 || height * aspect > size.width + 1 }

    func go(to l: Level) {
        slide?.cancel()
        raw = nil
        let start = height, from = centre ?? Self.middle(of: level, aspect), goal = height(of: l), middle = Self.middle(of: l, aspect)
        level = l
        #if os(macOS)
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        let isStill = UIAccessibility.isReduceMotionEnabled
        #endif
        var end: V2? = from
        if case .area = l { end = nil } else if l == .fit { end = nil }
        guard !isStill, size.height > 8, abs(goal - start) > 1 || distance(from, end ?? middle) > 0.005 else { moving = nil; centre = end; return }
        moving = start
        slide = Task { [weak self] in
            for k in 1...18 {
                let t = Double(k) / 18, e = t * t * (3 - 2 * t)
                guard let self, !Task.isCancelled else { return }
                moving = start * pow(goal / start, e)
                centre = mix(from, end ?? middle, t: e)
                try? await Task.sleep(for: .milliseconds(16))
            }
            guard let self, !Task.isCancelled else { return }
            moving = nil
            centre = end
        }
    }

    /// Back and forth between the whole sheet and the last other size.
    func toggle() { if level == .fit { go(to: own.map { .width($0) } ?? .paper(.a4)) } else { go(to: .fit) } }
    func step(_ factor: Double) { go(to: .width((centimetres * factor).clamped(3, 200))) }
    func keep() { own = centimetres; level = .width(centimetres); isLocked = true }

    func handle(_ event: CanvasEvent, tap: (V2) -> Void) {
        let r = place(height, centre)
        switch event {
        case .tap(let p):
            let q = PlateFrame(rect: r).plate(p)
            if q.x >= 0, q.y >= 0, q.x <= aspect, q.y <= 1 { tap(q) }
        case .dragMoved(_, let d), .panned(let d):
            slide?.cancel()
            moving = nil
            // From where the sheet lies, not from a middle that its edge had already stopped.
            let c = V2((size.width / 2 - r.minX) / r.height, (size.height / 2 - r.minY) / r.height)
            centre = c - V2(d.width, d.height) / r.height
        case .pinched(let k):
            guard !isLocked else { return }
            slide?.cancel()
            moving = nil
            let fit = height(of: .fit), h = ((raw ?? r.height) * k).clamped(min(fit, 120), max(fit * 8, 400))
            if raw == nil { centre = V2((size.width / 2 - r.minX) / r.height, (size.height / 2 - r.minY) / r.height) }
            raw = h
            // Familiar sizes hold on a little.
            let near = [Level.fit] + PaperSize.allCases.map(Level.paper) + (own.map { [.width($0)] } ?? [])
            level = near.first { abs(log(height(of: $0) / h)) < 0.025 } ?? .width(h * aspect / Ruler.pointsPerCentimetre)
        case .pinchBegan, .pinchEnded: raw = nil
        default: break
        }
    }
}

/// A sheet that can be zoomed and moved, with marks under and labels over the layer that catches input.
struct ZoomStage<Picture: View, Labels: View>: View {
    let aspect: Double
    let zoom: Zoom
    var paper = Theme.paper
    var onTap: (V2) -> Void = { _ in }
    /// Gets the place of the whole sheet and the part of it that can be seen, in plate heights.
    @ViewBuilder let picture: (PlateFrame, CGRect) -> Picture
    @ViewBuilder let labels: (PlateFrame) -> Labels

    var body: some View {
        GeometryReader { g in
            let rect = zoom.rect(in: g.size, aspect: aspect), frame = PlateFrame(rect: rect)
            let seen = rect.intersection(CGRect(origin: .zero, size: g.size)), a = frame.plate(CGPoint(x: seen.minX, y: seen.minY))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(paper).frame(width: rect.width, height: rect.height).shadow(color: .black.opacity(0.15), radius: 10, y: 4).offset(x: rect.minX, y: rect.minY)
                if seen.width > 4, seen.height > 4 { picture(frame, CGRect(x: a.x, y: a.y, width: seen.width / rect.height, height: seen.height / rect.height)) }
                InputSurface { zoom.handle($0, tap: onTap) }.accessibilityHidden(true)
                labels(frame)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            // Room for the sheet's own shadow, but not for a sheet larger than the view.
            .clipShape(.rect.inset(by: zoom.isLargerThanView ? 0 : -14))
            .environment(\.colorScheme, .light)
            .onChange(of: g.size, initial: true) { zoom.lay(out: g.size, aspect: aspect) }
            .onChange(of: aspect) { zoom.lay(out: g.size, aspect: aspect) }
        }
    }
}

extension View {
    /// Lays a view that draws the seen part of a sheet where that part is.
    func placed(_ seen: CGRect, in f: PlateFrame) -> some View {
        frame(width: seen.width * f.rect.height, height: seen.height * f.rect.height)
            .offset(x: f.rect.minX + seen.minX * f.rect.height, y: f.rect.minY + seen.minY * f.rect.height)
    }
    /// Lays a view that draws the whole sheet, such as a picture, over it.
    func placed(over f: PlateFrame) -> some View { frame(width: f.rect.width, height: f.rect.height).offset(x: f.rect.minX, y: f.rect.minY) }
}

/// The size that a sheet is shown at, with sizes to return to.
struct ZoomMenu: View {
    @Bindable var zoom: Zoom
    @State private var isChecking = false

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Button("Fit the window", systemImage: "arrow.up.left.and.arrow.down.right") { zoom.go(to: .fit) }.keyboardShortcut("0")
                Section("As large as on paper") {
                    ForEach(PaperSize.allCases) { s in Button(s.title) { zoom.go(to: .paper(s)) } }
                    if let own = zoom.own { Button("My size, \(own.formatted(.number.precision(.fractionLength(1)))) cm wide") { zoom.go(to: .width(own)) }.keyboardShortcut("9") }
                }
                Section {
                    Button("Larger", systemImage: "plus.magnifyingglass") { zoom.step(1.25) }.keyboardShortcut("+")
                    Button("Smaller", systemImage: "minus.magnifyingglass") { zoom.step(0.8) }.keyboardShortcut("-")
                    Button("Keep this as my size", systemImage: "bookmark") { zoom.keep() }
                }
                Button("Check the size of this screen", systemImage: "ruler") { isChecking = true }
            } label: {
                Label(zoom.title, systemImage: "magnifyingglass").font(.footnote.weight(.medium)).monospacedDigit().lineLimit(1).padding(.horizontal, 10).frame(height: 32).contentShape(.capsule)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("How large the sheet is shown")
            .accessibilityLabel("Size").accessibilityValue(zoom.title)
            Button(zoom.isLocked ? "Unlock the size" : "Lock the size", systemImage: zoom.isLocked ? "lock.fill" : "lock.open") { zoom.isLocked.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.plain).font(.footnote).frame(width: 30, height: 32).contentShape(.rect)
                .foregroundStyle(zoom.isLocked ? Theme.sanguine : Theme.ink)
                .help(zoom.isLocked ? "The size is locked. Pinching does not change it." : "Lock this size, so that pinching does not change it")
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.opacity(0.92), in: .capsule)
        .overlay { Capsule().stroke(Theme.ink.opacity(0.2)) }
        .sheet(isPresented: $isChecking) { RulerCheck() }
    }
}

/// Holds a bank card against the screen and matches its outline.
private struct RulerCheck: View {
    @State private var correction = Ruler.correction
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let cm = Ruler.reported * correction
        VStack(spacing: 18) {
            Text("Check the size").font(.studioTitle)
            Text("Hold a bank card against the screen and move the slider until the outline is just as large. A sheet at true size then matches your paper.").multilineTextAlignment(.center).foregroundStyle(Theme.quiet).wraps()
            RoundedRectangle(cornerRadius: 0.32 * cm).stroke(Theme.sanguine, lineWidth: 2).background(Theme.card, in: .rect(cornerRadius: 0.32 * cm)).frame(width: 8.56 * cm, height: 5.398 * cm)
            Slider(value: $correction, in: 0.6...1.6) { Text("Size") }.labelsHidden().frame(maxWidth: 360)
            HStack {
                Button("As reported") { correction = 1 }.buttonStyle(.glass)
                Button("Done") { Ruler.correction = correction; dismiss() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(minWidth: 380)
        .presentationBackground(Theme.paper)
    }
}
