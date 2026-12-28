import SwiftUI
#if os(iOS)
import Analysis
import CoreTransferable
import Geometry
import StageEngine
import UniformTypeIdentifiers

/// The exercise on the learner's own paper, through the camera.
struct OverlayView: View {
    @State private var model: OverlayModel
    /// Made once, when the view appears: every stage has its own camera session.
    @State private var stage: OverlayStage?
    @State private var corners: [CGPoint] = []
    @State private var held: Int?
    @State private var showsMarks = false
    @State private var showsSettings = false
    @State private var lastDrag: CGPoint?
    @State private var startScale: Double?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.openURL) private var openURL

    init(_ subject: OverlaySubject) {
        let m = OverlayModel(subject)
        #if DEBUG
        if let f = UserDefaults.standard.string(forKey: "finder").flatMap({ n in OverlayModel.Finder.allCases.first { "\($0)" == n } }) { m.finder = f }
        if UserDefaults.standard.bool(forKey: "panelOpen") { _showsSettings = State(initialValue: true) }
        #endif
        _model = State(initialValue: m)
    }

    var body: some View {
        ZStack {
            if let stage { StageHost(stage: stage)
                .gesture(SimultaneousGesture(slide, pinch))
                .onTapGesture(count: 2) { withAnimation { model.scale = 1; model.shift = .zero } }
                .accessibilityLabel("Camera view of your paper") }
            if model.finder == .hand, !model.isLocked { handles }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) { top }
        .overlay(alignment: width == .compact ? .bottom : .bottomTrailing) { panel }
        .statusBarHidden()
        .task {
            await model.prepare()
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "thenHand") { try? await Task.sleep(for: .seconds(3)); model.finder = .hand }
            #endif
        }
        .onAppear {
            let new = stage ?? OverlayStage(model)
            new.moved = { corners = $0 }
            stage = new
            // The learner draws for minutes without touching the screen.
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { stage?.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $showsMarks) { MarksHelp() }
        .tint(Theme.sanguine)
    }

    // MARK: Hands on the picture

    private var slide: some Gesture {
        DragGesture(minimumDistance: 6).onChanged { v in
            stage?.slide(from: lastDrag ?? v.startLocation, to: v.location)
            lastDrag = v.location
        }.onEnded { _ in lastDrag = nil }
    }
    private var pinch: some Gesture {
        MagnifyGesture().onChanged { v in
            if startScale == nil { startScale = model.scale }
            model.scale = ((startScale ?? 1) * v.magnification).clamped(0.2, 1.5)
        }.onEnded { _ in startScale = nil }
    }

    private var handles: some View {
        ZStack {
            if corners.count == 4 { Path { $0.addLines(corners); $0.closeSubpath() }.stroke(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
            ForEach(corners.indices, id: \.self) { i in
                Circle().fill(Theme.sanguine.opacity(held == i ? 0.15 : 0.7)).stroke(.white, lineWidth: 2).frame(width: 26, height: 26).padding(16).contentShape(.circle)
                    .position(corners[i])
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { v in held = i; stage?.drag(corner: i, to: v.location) }.onEnded { _ in held = nil; stage?.endDrag() })
                    .accessibilityLabel(["Top left corner", "Top right corner", "Bottom right corner", "Bottom left corner"][i])
            }
        }
    }

    // MARK: Controls

    private var top: some View {
        HStack(alignment: .top) {
            Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
            Spacer()
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                VStack(spacing: 8) {
                    Text(model.hint).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                    if model.condition == .denied, let url = URL(string: UIApplication.openSettingsURLString) { Button("Open Settings") { openURL(url) }.buttonStyle(.glassProminent) }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
                .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer()
            Menu("Options", systemImage: "ellipsis") {
                Picker("Paper", selection: $model.paper) { Text("Measure it").tag(Sheet?.none); ForEach(Sheet.allCases) { Text($0.name).tag(Sheet?.some($0)) } }.pickerStyle(.menu)
                Picker("Ink", selection: $model.ink) { ForEach(OverlayModel.Ink.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.menu)
                Toggle("Show earlier steps", isOn: $model.showsEarlier)
                Toggle("Hide under my hand", isOn: $model.hidesUnderHand)
                Button("Corner marks", systemImage: "smallcircle.filled.circle") { showsMarks = true }
            }
            .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var panel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button("Previous step", systemImage: "chevron.left") { model.step -= 1 }.disabled(model.step <= 0)
                VStack(spacing: 1) {
                    Text(model.stage?.title ?? "Preparing").font(.headline)
                    if !model.stages.isEmpty { Text("Step \(model.step + 1) of \(model.stages.count)").font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                Button("Next step", systemImage: "chevron.right") { model.step += 1 }.disabled(model.step >= model.stages.count - 1)
            }
            .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            if showsSettings {
                ValueSlider(title: "Strength", value: $model.opacity, range: 0.1...1, text: "\(Int((model.opacity * 100).rounded())) %")
                ValueSlider(title: "Size", value: $model.scale, range: 0.2...1.5, text: "\(Int((model.scale * 100).rounded())) %")
                Picker("Find the paper by", selection: $model.finder) { ForEach(OverlayModel.Finder.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                if model.finder == .marks { Button("How to make the marks", systemImage: "questionmark.circle") { showsMarks = true }.font(.footnote) }
            }
            HStack(spacing: 10) {
                Button(model.isLocked ? "Unlock" : "Lock", systemImage: model.isLocked ? "lock.fill" : "lock.open") { model.isLocked.toggle() }
                    .buttonStyle(.glassProminent).disabled(model.pose == nil)
                    .sensoryFeedback(.impact, trigger: model.isLocked)
                Button("Turn", systemImage: "rotate.right") { model.turn() }.buttonStyle(.glass).disabled(model.pose == nil)
                Spacer(minLength: 0)
                if model.pose != nil, !model.isLocked, model.finder != .hand { Button("Search again", systemImage: "arrow.clockwise") { model.searchAgain() }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle) }
                Button("Settings", systemImage: showsSettings ? "chevron.down" : "slider.horizontal.3") { withAnimation(.snappy) { showsSettings.toggle() } }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            }
        }
        .padding(16)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(12)
    }
}

private struct StageHost: UIViewRepresentable {
    let stage: OverlayStage
    func makeUIView(context: Context) -> OverlayStage { stage }
    func updateUIView(_ v: OverlayStage, context: Context) {}
}

/// Explains the marks and gives a page to print.
private struct MarksHelp: View {
    @State private var sheet = Sheet.a4
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Canvas { c, size in
                        let w = size.height / 1.414, r = CGRect(x: (size.width - w) / 2, y: 0, width: w, height: size.height), a = 24.0, d = 14.0
                        c.fill(Path(r), with: .color(.white))
                        c.stroke(Path(r), with: .color(.gray.opacity(0.5)))
                        for (i, p) in [CGPoint(x: r.minX + a, y: a), CGPoint(x: r.maxX - a, y: a), CGPoint(x: r.maxX - a, y: r.maxY - a), CGPoint(x: r.minX + a, y: r.maxY - a)].enumerated() {
                            let e = Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d))
                            if i == 0 { c.stroke(e, with: .color(.black), lineWidth: 3.5) } else { c.fill(e, with: .color(.black)) }
                        }
                    }
                    .frame(height: 220)
                    .accessibilityLabel("A sheet with a ring at the top left and a dot at the three other corners")
                    Text("White paper gives the camera little to hold on to. Four small marks fix that.").font(.headline)
                    Text("Draw a ring at the top left and a filled dot at each of the other three corners. Make them about as wide as a pencil, 8 mm, and black. They need not be neat. The drawing goes between them.")
                    Text("Or print a sheet that has them. Print at 100%, so that the size is right.")
                    HStack {
                        Picker("Paper", selection: $sheet) { ForEach(Sheet.allCases) { Text($0.name).tag($0) } }.pickerStyle(.menu)
                        Spacer()
                        ShareLink(item: MarksPage(sheet: sheet), preview: SharePreview("Marks, \(sheet.name)")) { Label("Print or share", systemImage: "printer") }.buttonStyle(.glassProminent)
                    }
                }
                .padding(24)
            }
            .background(Theme.paper)
            .navigationTitle("Corner marks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

private struct MarksPage: Transferable {
    let sheet: Sheet
    enum Failure: Error { case notMade }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { p in
            guard let d = Marks.pdf(p.sheet) else { throw Failure.notMade }
            return d
        }
        .suggestedFileName { "Vellum marks \($0.sheet.name).pdf" }
    }
}
#endif

extension View {
    /// Lays an exercise over real paper. Only on devices that can follow the paper with their camera.
    @ViewBuilder func paperOverlay(_ subject: Binding<OverlaySubject?>) -> some View {
        #if os(iOS)
        fullScreenCover(item: subject) { OverlayView($0) }
        #else
        self
        #endif
    }
}

/// Whether the button for it makes sense here. Never on the Mac.
enum PaperOverlay {
    static var isAvailable: Bool {
        #if os(iOS)
        OverlayStage.isSupported
        #else
        false
        #endif
    }
}
