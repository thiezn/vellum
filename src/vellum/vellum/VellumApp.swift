import Foundation
import Journal
import SwiftData
import SwiftUI

@main struct VellumApp: App {
    private static let opened: (store: ModelContainer, problem: String?) = {
        do {
            #if DEBUG
            if SampleJournal.isAsked {
                let c = try ModelContainer(for: Schema(JournalSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                Task { @MainActor in await SampleJournal.fill(c) }
                return (c, nil)
            }
            #endif
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "brokenJournal") { throw CocoaError(.fileReadCorruptFile) }
            #endif
            return (try ModelContainer(for: Schema(JournalSchema.models)), nil)
        } catch {
            // Practice goes on without the journal. The file itself is left alone.
            guard let c = try? ModelContainer(for: Schema(JournalSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else { fatalError("No store can be made: \(error)") }
            return (c, error.localizedDescription)
        }
    }()
    @State private var problem = Self.opened.problem

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                // Windows with a sheet cannot be photographed on the Mac, so a screenshot can ask for the sheet alone.
                if UserDefaults.standard.string(forKey: "root") == "capture" { CaptureView([.free]) } else { StudioView() }
                #else
                StudioView()
                #endif
            }
            .tint(Theme.sanguine)
            .demoStage()
            .alert("Your journal cannot be opened", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("Continue") {} } message: {
                Text("You can practise, but nothing is kept until it opens again. Your drawings have not been changed. Quit Vellum and open it again; if that does not help, restart your device.\n\n\(problem ?? "")")
            }
        }
        .modelContainer(Self.opened.store)
        .commands {
            LabCommands()
            #if os(macOS)
            CaptureCommands()
            ImportFromDevicesCommands()
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 860)
        #endif
    }
}
