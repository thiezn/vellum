#if os(macOS)
import AVFoundation
import Analysis
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Receives pictures that a nearby iPhone or iPad sends to this Mac with the system's own import menu. `PhoneReceiver` brings
/// them here from whichever window or sheet is in front.
@Observable final class PhoneImport {
    static let shared = PhoneImport()
    /// The sheet that waits for a photograph. Without one, a picture opens a new sheet.
    var receiver: ((Data) -> Void)?
    /// A picture that nobody waited for yet.
    var arrived: Data?

    func take(_ data: Data) { if let receiver { receiver(data) } else { arrived = data } }

    func read(_ board: NSPasteboard) -> Bool {
        guard let d = Self.picture(on: board) else { return false }
        take(d)
        return true
    }

    static func accepts(_ type: NSPasteboard.PasteboardType?) -> Bool { type.map { NSImage.imageTypes.contains($0.rawValue) || UTType($0.rawValue)?.conforms(to: .image) == true } ?? false }
    /// The picture on a pasteboard as data, whichever kind of image it is.
    static func picture(on board: NSPasteboard) -> Data? {
        for t in [NSPasteboard.PasteboardType("public.heic"), NSPasteboard.PasteboardType("public.jpeg"), .png, .tiff] { if let d = board.data(forType: t) { return d } }
        // A scan arrives as a document. Its first page is the drawing.
        return NSImage(pasteboard: board)?.tiffRepresentation
    }
}

/// Receives pictures from an iPhone for a whole window. A window asks its first responder, so this is the first
/// responder while nothing else is. Keys go on to the views around it as before.
struct PhoneReceiver: NSViewRepresentable {
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ v: Host, context: Context) {}

    final class Host: NSView, NSServicesMenuRequestor {
        private var watch: NSKeyValueObservation?
        override var acceptsFirstResponder: Bool { true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch = nil
            guard let window else { return }
            watch = window.observe(\.firstResponder, options: [.initial]) { [weak self] _, _ in Task { @MainActor in self?.settle() } }
            #if DEBUG
            // `-checkImport YES` says who would receive a picture in this window.
            guard UserDefaults.standard.bool(forKey: "checkImport") else { return }
            Task {
                try? await Task.sleep(for: .seconds(3))
                let name = "first responder", r = window.firstResponder
                let who = r?.validRequestor(forSendType: nil, returnType: .tiff).map { "\(type(of: $0))" } ?? "nobody"
                FileHandle.standardError.write(Data("import: \(name) \(r.map { "\(type(of: $0))" } ?? "-"): \(who)\n".utf8))
            }
            #endif
        }

        private func settle() {
            guard let window else { return }
            if window.firstResponder === window { window.makeFirstResponder(self) }
        }

        override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
            PhoneImport.accepts(returnType) ? self : super.validRequestor(forSendType: sendType, returnType: returnType)
        }
        func readSelection(from pboard: NSPasteboard) -> Bool { PhoneImport.shared.read(pboard) }
    }
}

extension View {
    /// Pictures that an iPhone sends arrive here: through SwiftUI while one of its controls has the focus, otherwise through the window.
    func receivesPhonePictures() -> some View {
        background(PhoneReceiver()).importsItemProviders([.image]) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadTransferable(type: PictureFile.self) { r in if case .success(let f) = r { Task { @MainActor in PhoneImport.shared.take(f.data) } } }
            return true
        }
    }
}

extension FocusedValues { @Entry var addsDrawing: Binding<Bool>? }

/// Adding a drawing from the File menu, which works with or without an iPhone.
struct CaptureCommands: Commands {
    @FocusedValue(\.addsDrawing) private var adds
    var body: some Commands {
        CommandGroup(before: .importExport) { Button("Add a Drawing to the Journal…") { adds?.wrappedValue = true }.keyboardShortcut("d", modifiers: [.command, .shift]).disabled(adds == nil) }
    }
}

/// A button that opens the system's menu for taking a photo with a nearby iPhone or iPad. The system fills in the devices.
struct PhoneMenuButton: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> Button { Button(title) }
    func updateNSView(_ v: Button, context: Context) { v.title = title }

    final class Button: NSButton, NSServicesMenuRequestor {
        init(_ title: String) {
            super.init(frame: .zero)
            self.title = title
            bezelStyle = .glass
            controlSize = .large
            image = NSImage(systemSymbolName: "iphone.gen3", accessibilityDescription: nil)
            imagePosition = .imageLeading
            imageHugsTitle = true
            target = self
            action = #selector(open)
        }
        required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { true }

        @objc private func open() {
            window?.makeFirstResponder(self)
            let m = NSMenu()
            let item = NSMenuItem(title: "Import from iPhone or iPad", action: nil, keyEquivalent: "")
            item.identifier = NSMenuItem.importFromDeviceIdentifier
            m.addItem(item)
            m.addItem(.separator())
            let help = NSMenuItem(title: "No device in this list? See the note below.", action: nil, keyEquivalent: "")
            help.isEnabled = false
            m.addItem(help)
            m.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 4), in: self)
        }
        override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
            PhoneImport.accepts(returnType) ? self : super.validRequestor(forSendType: sendType, returnType: returnType)
        }
        func readSelection(from pboard: NSPasteboard) -> Bool { PhoneImport.shared.read(pboard) }
    }
}

/// What the system needs before an iPhone shows up on a Mac.
struct PhoneHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("When your iPhone does not show up").font(.headline)
            ForEach(["Both devices use the same Apple Account, with two-factor authentication.", "Wi-Fi and Bluetooth are on, on both, and the iPhone lies nearby.", "On the iPhone, Continuity Camera is on in Settings, General, AirPlay & Continuity.", "On a Mac that an organisation manages, it may be switched off. The app cannot see or change that."], id: \.self) { Label($0, systemImage: "circle.fill").labelStyle(Point()) }
            Text("You can always take the photo with the iPhone and send it here with AirDrop, or choose it from Photos when iCloud Photos is on.").foregroundStyle(Theme.quiet).wraps()
        }
        .font(.callout)
        .padding(18)
        .frame(width: 380)
    }
    private struct Point: LabelStyle {
        func makeBody(configuration: Configuration) -> some View { HStack(alignment: .firstTextBaseline, spacing: 8) { configuration.icon.font(.system(size: 5)); configuration.title.wraps() } }
    }
}

/// A camera that this Mac can see: an iPhone nearby, one on a cable, or its own. Photographs come in full size.
@Observable final class MacCamera: NSObject {
    struct Device: Identifiable, Hashable { let id: String, name: String, isPhone: Bool }

    private(set) var devices: [Device] = []
    private(set) var chosen: Device?
    private(set) var problem: String?
    private(set) var isTaking = false
    private(set) var isRunning = false
    let session: AVCaptureSession
    private let runner: Runner
    private let output = AVCapturePhotoOutput()
    private var watch: Task<Void, Never>?
    private var receivers: [Receiver] = []
    var done: (Data) -> Void = { _ in }

    /// Starts and stops the session away from the main thread, in order. A session allows that from any one queue.
    private nonisolated final class Runner: @unchecked Sendable {
        private let session: AVCaptureSession
        private let queue = DispatchQueue(label: "camera")
        init(_ s: AVCaptureSession) { session = s }
        func set(_ isOn: Bool) { queue.async { [self] in if isOn { if !session.isRunning { session.startRunning() } } else { session.stopRunning() } } }
    }

    override init() {
        let s = AVCaptureSession()
        session = s
        runner = Runner(s)
        super.init()
    }

    private var found: [AVCaptureDevice] {
        // An iPhone can be listed as itself or as an external camera.
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera, .external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices
        return all.reduce(into: []) { out, d in if !out.contains(where: { $0.uniqueID == d.uniqueID }) { out.append(d) } }
    }

    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else { problem = "Vellum may not use the camera. You can allow it in System Settings, under Privacy & Security."; return }
        refresh()
        watch = Task { [weak self] in
            // An iPhone comes and goes.
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(1.5)); self?.refresh() }
        }
    }
    func stop() {
        watch?.cancel()
        isRunning = false
        runner.set(false)
    }

    private func refresh() {
        let now = found.map { Device(id: $0.uniqueID, name: $0.localizedName, isPhone: $0.isContinuityCamera) }.sorted { $0.isPhone && !$1.isPhone }
        if now != devices { devices = now }
        // The iPhone as soon as it is there, unless something else was picked.
        if chosen.map({ c in !now.contains(c) }) ?? true {
            if let d = now.first { choose(d) } else { chosen = nil; isRunning = false }
        }
    }

    func choose(_ d: Device) {
        guard let device = found.first(where: { $0.uniqueID == d.id }) else { return }
        chosen = d
        problem = nil
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) { session.addInput(input) }
            if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
            if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
            if let largest = device.activeFormat.supportedMaxPhotoDimensions.max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) { output.maxPhotoDimensions = largest }
        } catch { problem = "This camera cannot be opened. \(error.localizedDescription)" }
        session.commitConfiguration()
        isRunning = problem == nil
        if isRunning { runner.set(true) }
    }

    func take() {
        guard isRunning, !isTaking, output.connection(with: .video)?.isActive == true else { return }
        isTaking = true
        let settings = AVCapturePhotoSettings()
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        let r = Receiver { [weak self] result in
            guard let self else { return }
            isTaking = false
            receivers = []
            switch result {
            case .success(let d): done(d)
            case .failure(let e): problem = "The photo could not be taken. \(e.localizedDescription)"
            }
        }
        receivers = [r]
        output.capturePhoto(with: settings, delegate: r)
    }

    /// Called on a queue of the camera.
    private nonisolated final class Receiver: NSObject, AVCapturePhotoCaptureDelegate {
        private let give: @MainActor @Sendable (Result<Data, any Error>) -> Void
        init(_ give: @escaping @MainActor @Sendable (Result<Data, any Error>) -> Void) { self.give = give }
        func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
            let r: Result<Data, any Error> = if let error { .failure(error) } else if let d = photo.fileDataRepresentation() { .success(d) } else { .failure(CocoaError(.fileReadUnknown)) }
            let give = give
            Task { @MainActor in give(r) }
        }
    }
}

/// The picture of the camera with a button to take a photograph.
struct MacCameraView: View {
    let done: (Data) -> Void
    @State private var camera = MacCamera()
    @State private var showsHelp = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Color.black
                if camera.isRunning { CameraPicture(session: camera.session) } else { VStack(spacing: 10) { Image(systemName: "video.slash").font(.largeTitle); Text(camera.problem ?? "Looking for a camera") }.foregroundStyle(.white.opacity(0.8)).padding() }
            }
            .clipShape(.rect(cornerRadius: 10))
            if let p = camera.problem, camera.isRunning { Text(p).font(.footnote).foregroundStyle(Theme.sanguine) }
            if !camera.devices.isEmpty, !camera.devices.contains(where: \.isPhone) { Text("No iPhone is in reach. The camera of this Mac looks at you, so hold the drawing up to it, or connect your iPhone.").font(.footnote).foregroundStyle(Theme.quiet).multilineTextAlignment(.center) }
            HStack(spacing: 16) {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("No iPhone?") { showsHelp = true }.popover(isPresented: $showsHelp) { PhoneHelp() }
                Spacer()
                if camera.devices.count > 1 {
                    Picker("Camera", selection: Binding { camera.chosen } set: { if let d = $0 { camera.choose(d) } }) { ForEach(camera.devices) { Text($0.name).tag(Optional($0)) } }.fixedSize()
                } else if let d = camera.chosen { Text(d.name).foregroundStyle(Theme.quiet) }
                Button("Take the photo", systemImage: "camera") { camera.take() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(!camera.isRunning || camera.isTaking)
            }
            .controlSize(.large)
        }
        .padding(18)
        .frame(minWidth: 760, idealWidth: 900, minHeight: 600, idealHeight: 720)
        .background(Theme.paper)
        .task { camera.done = { done($0); dismiss() }; await camera.start() }
        .onDisappear { camera.stop() }
    }
}

private struct CameraPicture: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let v = NSView(), l = AVCaptureVideoPreviewLayer(session: session)
        l.videoGravity = .resizeAspect
        v.layer = l
        v.wantsLayer = true
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}
#endif
