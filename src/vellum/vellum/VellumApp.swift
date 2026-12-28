import Journal
import SwiftData
import SwiftUI

@main struct VellumApp: App {
    private let store: ModelContainer = {
        do {
            #if DEBUG
            if SampleJournal.isAsked {
                let c = try ModelContainer(for: Schema(JournalSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                Task { @MainActor in await SampleJournal.fill(c) }
                return c
            }
            #endif
            return try ModelContainer(for: Schema(JournalSchema.models))
        } catch { fatalError("The journal cannot be opened: \(error)") }
    }()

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
        }
        .modelContainer(store)
        .commands {
            LabCommands()
            #if os(macOS)
            ImportFromDevicesCommands()
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 860)
        #endif
    }
}
