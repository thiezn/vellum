import CoreTransferable
import Exercises
import Export
import Renderer
import SceneCore
import StageEngine
import SwiftUI
import UniformTypeIdentifiers

/// An exercise that leaves the app, as a guide on paper or as a scene.
nonisolated struct ExportSubject: Sendable {
    var title: String
    var scene: SceneSpec
    var kinds: [StageKind]
    var drill: Drill?

    private func file(_ ending: String) -> URL {
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
        let folder = URL.temporaryDirectory.appending(path: "Export-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(name).\(ending)")
    }

    @concurrent func guide() async throws -> URL {
        let concept = drill.flatMap { Course.concept($0.conceptID) }, aspect = scene.camera.frame.aspect, height = 1400 / max(aspect, 1)
        // Without the picture the guide still shows every step.
        let picture = try? await SceneRenderer().image(of: scene, width: Int(height * aspect), height: Int(height), samples: 96)
        let stages = StageBuilder(scene).stages(kinds)
        guard let data = Guide(title: title, goal: drill?.goal ?? "", task: drill?.task ?? "", lookFor: concept?.lookFor ?? [], mistakes: concept?.mistakes ?? [], scene: scene, stages: stages, kinds: kinds, subject: picture).pdf() else { throw CocoaError(.fileWriteUnknown) }
        let url = file("pdf")
        try data.write(to: url)
        return url
    }

    @concurrent func model() async throws -> URL {
        let url = file("usdz")
        try SceneFile.usdz(scene, title: title).write(to: url)
        return url
    }
}

/// Written only when a place to send it has been chosen.
nonisolated struct GuideFile: Transferable {
    let subject: ExportSubject
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(exportedContentType: .pdf) { SentTransferredFile(try await $0.subject.guide()) }.suggestedFileName { "\($0.subject.title).pdf" } }
}
nonisolated struct ModelFile: Transferable {
    let subject: ExportSubject
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(exportedContentType: .usdz) { SentTransferredFile(try await $0.subject.model()) }.suggestedFileName { "\($0.subject.title).usdz" } }
}

/// Share on iPhone and iPad, save on the Mac.
struct ExportMenu: View {
    let subject: ExportSubject
    #if os(macOS)
    @State private var made: (url: URL, type: UTType)?
    @State private var isMaking = false
    @State private var problem: String?
    #endif

    var body: some View {
        #if os(macOS)
        Menu("Export", systemImage: "square.and.arrow.up") {
            Button("Construction Guide (PDF)…", systemImage: "doc.richtext") { make(.pdf) }.keyboardShortcut("e")
            Button("3D Scene (USDZ)…", systemImage: "cube") { make(.usdz) }.keyboardShortcut("e", modifiers: [.command, .shift])
        }
        .help("Save this exercise as a printable guide or as a 3D scene")
        .disabled(isMaking)
        #if DEBUG
        .task { if let e = UserDefaults.standard.string(forKey: "export") { make(e == "pdf" ? .pdf : .usdz) } }
        #endif
        .fileMover(isPresented: Binding { made != nil } set: { if !$0 { made = nil } }, file: made?.url) { if case .failure(let e) = $0 { problem = e.localizedDescription } }
        .alert("This could not be exported", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { Text(problem ?? "") }
        #else
        Menu("Export", systemImage: "square.and.arrow.up") {
            ShareLink(item: GuideFile(subject: subject), preview: SharePreview("\(subject.title), construction guide", image: Image(systemName: "doc.richtext"))) { Label("Construction guide (PDF)", systemImage: "doc.richtext") }
            ShareLink(item: ModelFile(subject: subject), preview: SharePreview("\(subject.title), 3D scene", image: Image(systemName: "cube"))) { Label("3D scene (USDZ)", systemImage: "cube") }
        }
        #endif
    }

    #if os(macOS)
    private func make(_ type: UTType) {
        isMaking = true
        Task {
            defer { isMaking = false }
            do { made = (try await type == .pdf ? subject.guide() : subject.model(), type) } catch { problem = error.localizedDescription }
        }
    }
    #endif
}
