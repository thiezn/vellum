import AVFoundation
import Analysis
import Geometry
import Journal
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import simd

/// Photograph a drawing, set the corners of the page, keep it.
struct CaptureView: View {
    @State private var model: CaptureModel
    @State private var picked: PhotosPickerItem?
    @State private var showsFiles = false
    @State private var showsCamera = false
    @State private var cameraIsOff = false
    @State private var showsHelp = false
    @Environment(\.openURL) private var openURL
    private var mayUseCamera: Bool { ![.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) }
    @State private var isWide = false
    @AppStorage("journalKeepsPlace") private var keepsPlace = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// Called for every drawing that is kept.
    private let onKept: () -> Void

    /// `picture` is a photograph that is already there.
    init(_ subjects: [CaptureSubject], picture: Data? = nil, onKept: @escaping () -> Void = {}) {
        let m = CaptureModel(subjects)
        if let picture { m.take(picture) }
        _model = State(initialValue: m)
        self.onKept = onKept
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.step {
                case .source: source
                case .corners: corners
                case .page: page
                case .feedback: if let e = model.kept { FeedbackPane(entry: e, page: model.page).padding(12) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
            .navigationTitle(model.step == .feedback ? "Feedback" : model.subjects.count > 1 ? "Drawing \(model.index + 1) of \(model.subjects.count)" : "Add to journal")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
        }
        .tint(Theme.sanguine)
        .interactiveDismissDisabled(model.step != .source)
        .onChange(of: model.keptCount) { onKept() }
        #if os(macOS)
        .frame(minWidth: model.step == .feedback ? 900 : 640, idealWidth: model.step == .feedback ? 1100 : 780, minHeight: model.step == .feedback ? 680 : 560, idealHeight: model.step == .feedback ? 860 : 720)
        #endif
        #if DEBUG
        .task { if UserDefaults.standard.string(forKey: "capture") != nil, let s = SampleJournal.photo { model.take(s); if UserDefaults.standard.string(forKey: "capture") == "page" { try? await Task.sleep(for: .seconds(1.5)); model.flatten() } } }
        #endif
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.step != .feedback { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        switch model.step {
        case .feedback:
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        case .source:
            if model.subjects.count > 1 { ToolbarItem(placement: .primaryAction) { Button("Skip") { if model.skip() { dismiss() } } } }
        case .corners:
            ToolbarItem(placement: .confirmationAction) { Button("Straighten") { model.flatten() }.disabled(model.isBusy) }
        case .page:
            ToolbarItem(placement: .confirmationAction) { Button("Keep") { Task { if await model.keep(in: context) { dismiss() } } }.disabled(model.isBusy || model.page == nil) }
        }
    }

    // MARK: The photograph

    private var source: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            Image(systemName: "text.page.badge.magnifyingglass").font(.system(size: 52, weight: .light)).foregroundStyle(Theme.sanguine).accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(model.subject.title).font(.studioSection).multilineTextAlignment(.center)
                Text("Lay the page flat with some table showing around it. Keep your own shadow off it. The camera may stand at an angle.")
                    .foregroundStyle(Theme.quiet).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
            VStack(spacing: 12) {
                #if os(iOS)
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { if mayUseCamera { showsCamera = true } else { cameraIsOff = true } } label: { Label("Take a photo", systemImage: "camera").frame(maxWidth: .infinity) }.buttonStyle(.glassProminent)
                    if cameraIsOff {
                        // Without this the camera would open and stay black.
                        Text("Vellum may not use the camera. You can allow it in Settings, or choose a photo that you have.").font(.footnote).foregroundStyle(Theme.sanguine).multilineTextAlignment(.center).wraps()
                        if let url = URL(string: UIApplication.openSettingsURLString) { Button("Open Settings") { openURL(url) }.font(.footnote) }
                    }
                }
                #endif
                #if os(macOS)
                PhoneMenuButton(title: "Take a photo with iPhone").frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                Button { showsCamera = true } label: { Label("Use a camera live", systemImage: "camera").frame(maxWidth: .infinity) }.buttonStyle(.glass)
                #endif
                PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .current) { Label("Choose from Photos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity) }.buttonStyle(.glass)
                Button { showsFiles = true } label: { Label("Choose a file", systemImage: "folder").frame(maxWidth: .infinity) }.buttonStyle(.glass)
            }
            .controlSize(.large)
            .frame(maxWidth: 300)
            #if os(macOS)
            HStack(spacing: 6) {
                Text("You can also drop a picture here.").foregroundStyle(Theme.quiet)
                Button("My iPhone is not listed") { showsHelp = true }.buttonStyle(.link).popover(isPresented: $showsHelp) { PhoneHelp() }
            }
            .font(.footnote)
            #endif
            if let p = model.problem { Text(p).font(.footnote).foregroundStyle(Theme.sanguine).multilineTextAlignment(.center) }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .dropDestination(for: PictureFile.self) { files, _ in
            if let f = files.first { model.take(f.data) }
        }
        #if os(macOS)
        .receivesPhonePictures()
        .sheet(isPresented: $showsCamera) { MacCameraView { model.take($0) } }
        .onAppear { PhoneImport.shared.receiver = { model.take($0) } }
        .onDisappear { PhoneImport.shared.receiver = nil }
        #else
        .fullScreenCover(isPresented: $showsCamera) { CameraPicker { model.take($0) }.ignoresSafeArea() }
        #endif
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            do { model.take(try Data(contentsOf: url)) } catch { model.problem = error.localizedDescription }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                do {
                    if let f = try await item.loadTransferable(type: PictureFile.self) { model.take(f.data) } else { model.problem = "This picture could not be loaded." }
                } catch { model.problem = "This picture could not be loaded. \(error.localizedDescription)" }
            }
        }
    }

    // MARK: Corners

    private var corners: some View {
        VStack(spacing: 14) {
            if let photo = model.photo {
                CornerEditor(image: photo.image, quad: $model.corners).opacity(model.isBusy ? 0.5 : 1).overlay { if model.isBusy { ProgressView("Looking for the page") } }
            }
            Text(model.problem ?? (model.isBusy ? " " : model.foundPage ? "Check that each corner lies on a corner of the page." : "No page stands out in this photo. Put the four corners on it yourself."))
                .font(.subheadline).foregroundStyle(model.problem == nil ? Theme.ink.opacity(0.7) : Theme.sanguine).multilineTextAlignment(.center)
            HStack {
                Button("Other photo", systemImage: "arrow.uturn.backward") { model.back() }
                Button("Whole photo", systemImage: "rectangle.dashed") { model.useWholePhoto() }
            }
            .buttonStyle(.glass)
        }
        .padding()
    }

    // MARK: Result

    private var page: some View {
        Group {
            if isWide { HStack(spacing: 24) { sheet; details.frame(width: 300) }.padding(24) } else { ScrollView { VStack(spacing: 20) { sheet.frame(height: 380); details }.padding(20) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width > 660 } action: { isWide = $0 }
    }

    private var sheet: some View {
        ZStack {
            if let p = model.page { Image(p, scale: 1, label: Text("The straightened page")).resizable().scaledToFit().clipShape(.rect(cornerRadius: 3)).shadow(color: .black.opacity(0.18), radius: 8, y: 3) }
            if model.isBusy { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let p = model.problem { Text(p).font(.footnote).foregroundStyle(Theme.sanguine) }
            TextField("Title", text: $model.title).font(.cardTitle)
            DatePicker("Drawn on", selection: $model.date, in: ...Date.now)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Even out the light", isOn: $model.evensLight)
                Text("Takes the lamp's fall-off out of the paper. Your tones keep their place.").font(.footnote).foregroundStyle(Theme.quiet)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Keep the place", isOn: $keepsPlace)
                Group {
                    if model.isLocating { Text("Finding the place") } else if let p = model.spotProblem { Text(p) } else if model.spot != nil { Text("The place is kept with this drawing, on your device.") } else { Text("Lets you browse your drawings by where you made them.") }
                }
                .font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .task(id: keepsPlace) { if keepsPlace { await model.locate() } else { model.forgetPlace() } }
            TextField("Note: what worked, what next", text: $model.note, axis: .vertical).lineLimit(2...5)
            Button("Back to the corners", systemImage: "arrow.uturn.backward") { model.back() }.buttonStyle(.glass)
        }
        .textFieldStyle(.roundedBorder)
    }
}

/// The photograph with four corners to drag, and a loupe above the finger that hides the corner.
struct CornerEditor: View {
    let image: CGImage
    @Binding var quad: Quad
    @State private var held: Int?
    @State private var start: V2?
    @FocusState private var focused: Int?

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width / Double(image.width), g.size.height / Double(image.height)), size = CGSize(width: Double(image.width) * k, height: Double(image.height) * k)
            let origin = CGPoint(x: (g.size.width - size.width) / 2, y: (g.size.height - size.height) / 2)
            ZStack(alignment: .topLeading) {
                Image(image, scale: 1, label: Text("Your photo")).resizable().frame(width: size.width, height: size.height)
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: size))
                    p.addLines(quad.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                    p.closeSubpath()
                }
                .fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
                Path { p in p.addLines(quad.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }); p.closeSubpath() }.stroke(quad.isConvex ? .white : .red, lineWidth: 2)
                ForEach(0..<4, id: \.self) { i in
                    let at = CGPoint(x: quad[i].x * size.width, y: quad[i].y * size.height)
                    Circle().fill(Theme.sanguine.opacity(held == i ? 0.2 : 0.8)).stroke(.white, lineWidth: 2)
                        .frame(width: 22, height: 22)
                        .padding(14).contentShape(.circle)
                        .position(at)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            if held != i { held = i; start = quad[i] }
                            guard let start else { return }
                            quad[i] = simd_clamp(start + V2(v.translation.width / size.width, v.translation.height / size.height), V2(0, 0), V2(1, 1))
                        }.onEnded { _ in held = nil; start = nil })
                        .focusable()
                        .focused($focused, equals: i)
                        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in nudge(i, press, size); return .handled }
                        .accessibilityElement()
                        .accessibilityLabel(["Top left corner", "Top right corner", "Bottom right corner", "Bottom left corner"][i])
                        .accessibilityValue("\(Int(quad[i].x * 100)) percent across, \(Int(quad[i].y * 100)) percent down")
                        .accessibilityAction(named: "Move left") { quad[i].x = max(quad[i].x - 0.01, 0) }
                        .accessibilityAction(named: "Move right") { quad[i].x = min(quad[i].x + 0.01, 1) }
                        .accessibilityAction(named: "Move up") { quad[i].y = max(quad[i].y - 0.01, 0) }
                        .accessibilityAction(named: "Move down") { quad[i].y = min(quad[i].y + 0.01, 1) }
                }
                if let held { loupe(quad[held], size) }
            }
            .frame(width: size.width, height: size.height)
            .offset(x: origin.x, y: origin.y)
        }
    }

    private func nudge(_ i: Int, _ press: KeyPress, _ size: CGSize) {
        let step = press.modifiers.contains(.shift) ? 10.0 : 1, d = switch press.key { case .leftArrow: V2(-1, 0); case .rightArrow: V2(1, 0); case .upArrow: V2(0, -1); default: V2(0, 1) }
        quad[i] = simd_clamp(quad[i] + d * step / V2(size.width, size.height), V2(0, 0), V2(1, 1))
    }

    private func loupe(_ p: V2, _ size: CGSize) -> some View {
        let r = 56.0, zoom = 2.5, x = p.x * size.width, y = p.y * size.height
        return Image(decorative: image, scale: 1).resizable()
            .frame(width: size.width * zoom, height: size.height * zoom)
            .offset(x: r - x * zoom, y: r - y * zoom)
            .frame(width: 2 * r, height: 2 * r, alignment: .topLeading)
            .background(.black)
            .clipShape(.circle)
            .overlay { Circle().stroke(.white, lineWidth: 2); Path { p in p.move(to: CGPoint(x: r - 9, y: r)); p.addLine(to: CGPoint(x: r + 9, y: r)); p.move(to: CGPoint(x: r, y: r - 9)); p.addLine(to: CGPoint(x: r, y: r + 9)) }.stroke(Theme.sanguine, lineWidth: 1.5) }
            .position(x: (x).clamped(r, max(size.width - r, r)), y: y > 2 * r + 40 ? y - r - 40 : y + r + 40)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#if os(iOS)
/// The system camera. It asks for permission itself.
private struct CameraPicker: UIViewControllerRepresentable {
    let done: (PagePhoto) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let picker: CameraPicker
        init(_ p: CameraPicker) { picker = p }
        func imagePickerController(_ c: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.95), var photo = PagePhoto(data: data) {
                photo.taken = .now
                let exif = (info[.mediaMetadata] as? [String: Any])?["{Exif}"] as? [String: Any]
                photo.focalLength35 = exif?["FocalLenIn35mmFilm"] as? Double
                picker.done(photo)
            }
            picker.dismiss()
        }
        func imagePickerControllerDidCancel(_ c: UIImagePickerController) { picker.dismiss() }
    }
}
#endif
