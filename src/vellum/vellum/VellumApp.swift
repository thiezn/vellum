import Journal
import SwiftData
import SwiftUI

@main struct VellumApp: App {
    var body: some Scene {
        WindowGroup {
            StudioView()
                .tint(Theme.sanguine)
        }
        .modelContainer(for: PlateRecord.self)
        .commands { LabCommands() }
        #if os(macOS)
        .defaultSize(width: 1280, height: 860)
        #endif
    }
}
