import Analysis
import Exercises
import Geometry
import Interaction
import Journal
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// One drawing from the journal, beside the exercise it was made from.
struct EntryView: View {
    @Bindable var entry: JournalEntry
    enum Show: String, CaseIterable { case drawing = "Drawing", both = "Both", exercise = "Exercise", feedback = "Feedback" }
    @AppStorage("entryShows") private var show = Show.drawing
    @State private var page: CGImage?
    @State private var isEditing = false
    @State private var isCropping = false
    @State private var asksToDelete = false
    @State private var isTall = true
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let scene = entry.scene, isPage = Course.drill(entry.drillID)?.page != nil, options: [Show] = scene != nil ? Show.allCases : isPage ? [.drawing, .feedback] : [], shown = options.contains(show) ? show : .drawing
        VStack(spacing: shown == .feedback ? 10 : 16) {
            if !options.isEmpty { Picker("Show", selection: Binding { shown } set: { show = $0 }) { ForEach(options, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: isPage ? 260 : 440) }
            if shown == .feedback { Feedback(entry: entry, page: page) } else {
                let layout = isTall ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 24))
                layout {
                    if shown != .exercise || scene == nil { ZoomablePage(image: page, title: entry.title) }
                    if shown != .drawing, let scene { ExercisePicture(scene: scene, drill: Course.drill(entry.drillID)).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: { isTall = $0 }
                VStack(spacing: 4) {
                    Text(entry.created, format: .dateTime.weekday(.wide).day().month(.wide).year().hour().minute()).font(.subheadline).foregroundStyle(Theme.quiet)
                    if !entry.note.isEmpty { Text(entry.note).multilineTextAlignment(.center).frame(maxWidth: 560).textSelection(.enabled) }
                }
            }
        }
        .padding(shown == .feedback ? 10 : 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(entry.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: entry.page) { page = await EntryCard.read(entry.page) }
        .toolbar { toolbar }
        .sheet(isPresented: $isEditing) { EntryDetails(entry: entry) }
        .sheet(isPresented: $isCropping) { RecropView(entry: entry) }
        .confirmationDialog("Delete this drawing from the journal?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { dismiss(); context.delete(entry) }
        } message: { Text("The photo in it is deleted too.") }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            if let page { ShareLink(item: Image(page, scale: 1, label: Text(entry.title)), preview: SharePreview(entry.title, image: Image(page, scale: 1, label: Text(entry.title)))) }
            Menu("More", systemImage: "ellipsis") {
                if let d = Course.drill(entry.drillID) {
                    NavigationLink("Draw it again", value: Route.drill(DrillItem(again: entry, drill: d)))
                }
                Button("Edit details", systemImage: "pencil") { isEditing = true }
                if entry.photo != nil { Button("Crop again", systemImage: "crop") { isCropping = true } }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { asksToDelete = true }
            }
        }
    }
}

extension DrillItem {
    /// The same exercise as on the day of the drawing.
    init(again e: JournalEntry, drill: Drill) {
        self.init(drill, seed: UInt64(bitPattern: e.seed))
        if let s = e.scene, s != Generator.scene(drill, seed: seed) { self = DrillItem(own: e.title, scene: s, basedOn: drill) }
    }
}

/// A drawing that can be looked at up close, or as large as it is on paper.
struct ZoomablePage: View {
    let image: CGImage?
    let title: String
    @State private var zoom = Zoom(isKept: false)

    var body: some View {
        if let image {
            ZoomStage(aspect: Double(image.width) / Double(image.height), zoom: zoom) { frame, _ in
                Image(image, scale: 1, label: Text("Your drawing, \(title)")).resizable().placed(over: frame)
            } labels: { _ in }
            .overlay(alignment: .bottomLeading) { ZoomMenu(zoom: zoom).padding(8).environment(\.colorScheme, .light) }
        } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

/// The finished exercise, drawn from its stored scene.
struct ExercisePicture: View {
    let scene: SceneSpec
    let drill: Drill?
    @State private var strokes: [Stroke] = []

    var body: some View {
        GeometryReader { g in
            let aspect = scene.camera.frame.aspect, height = min(g.size.height, g.size.width / aspect)
            StrokeCanvas(strokes: strokes, frame: PlateFrame(rect: CGRect(x: 0, y: 0, width: height * aspect, height: height)))
                .frame(width: height * aspect, height: height)
                .sheetOfPaper()
                .clipShape(.rect(cornerRadius: 3))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .overlay { if strokes.isEmpty { ProgressView() } }
                .frame(width: g.size.width, height: g.size.height)
        }
        .task(id: scene) { strokes = await Self.make(scene, drill) }
        .accessibilityElement()
        .accessibilityLabel("The exercise")
    }

    @concurrent private static func make(_ s: SceneSpec, _ d: Drill?) async -> [Stroke] { if let d { DrillPreview.finished(d, s) } else { PlateThumbnail.strokes(s, showsGuide: false) } }
}

private struct EntryDetails: View {
    @Bindable var entry: JournalEntry
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                DatePicker("Drawn on", selection: $entry.created, in: ...Date.now)
                TextField("Note", text: $entry.note, axis: .vertical).lineLimit(3...8)
                if entry.place != nil { Button("Remove the place", role: .destructive) { (entry.latitude, entry.longitude) = (nil, nil) } }
            }
            .formStyle(.grouped)
            .navigationTitle("Details")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { let t = title.trimmingCharacters(in: .whitespaces); if !t.isEmpty { entry.title = t }; dismiss() } } }
        }
        .onAppear { title = entry.title }
        #if os(macOS)
        .frame(width: 440, height: 340)
        #endif
        .presentationDetents([.medium, .large])
    }
}

/// Sets the corners of a stored photograph again.
private struct RecropView: View {
    let entry: JournalEntry
    @State private var photo: PagePhoto?
    @State private var quad = Quad.unit
    @State private var evens = true
    @State private var problem: String?
    @State private var isBusy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if let photo { CornerEditor(image: photo.image, quad: $quad) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                Toggle("Even out the light", isOn: $evens).frame(maxWidth: 320)
                if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.sanguine) }
            }
            .padding()
            .background(Theme.paper)
            .navigationTitle("Crop again")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Keep") { Task { await keep() } }.disabled(isBusy || photo == nil) }
            }
        }
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 620)
        #endif
        .task {
            (quad, evens) = (entry.quad, entry.evensLight)
            if let image = await EntryCard.read(entry.photo) { photo = PagePhoto(image: image) } else { problem = "The photo cannot be read." }
        }
    }

    private func keep() async {
        guard let photo else { return }
        isBusy = true
        defer { isBusy = false }
        guard let page = await PageFlattener.flatten(photo, page: quad, evensLight: evens), let made = await CaptureModel.encode(page, nil) else { problem = "The corners cross. Put each on its own corner of the page."; return }
        (entry.quad, entry.evensLight, entry.page, entry.thumbnail) = (quad, evens, made.page, made.small)
        dismiss()
    }
}
