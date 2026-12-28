import AVKit
import Geometry
import Journal
import SwiftUI

/// Drawings of one kind, from old to new.
struct FilmSubject: Identifiable {
    let id = UUID()
    let title: String
    let entries: [JournalEntry]
}

/// Makes a film of them and shows it.
struct TimeLapseView: View {
    let subject: FilmSubject
    @State private var hold = 0.9
    @State private var progress: Double?
    @State private var film: URL?
    @State private var player: AVPlayer?
    @State private var problem: String?
    @State private var work: Task<Void, Never>?
    @State private var first: CGImage?
    @State private var last: CGImage?
    @Environment(\.dismiss) private var dismiss

    private var plan: TimeLapse { TimeLapse(title: subject.title, shots: subject.entries.map { .init(date: $0.created, page: $0.page) }, hold: hold) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let player {
                    VideoPlayer(player: player).clipShape(.rect(cornerRadius: 12)).frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack {
                        Button("Change", systemImage: "slider.horizontal.3") { forget() }.buttonStyle(.glass)
                        if let film { ShareLink(item: film, preview: SharePreview("\(subject.title), time-lapse")).buttonStyle(.glassProminent) }
                    }
                    .controlSize(.large)
                } else { setup }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
            .navigationTitle("Time-lapse")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.sanguine)
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 640, minHeight: 600, idealHeight: 760)
        #endif
        .task {
            first = await EntryCard.read(subject.entries.first?.thumbnail)
            last = await EntryCard.read(subject.entries.last?.thumbnail)
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "play") { make() }
            #endif
        }
        .onDisappear { work?.cancel(); forget() }
    }

    private var setup: some View {
        VStack(spacing: 22) {
            Text(subject.title).font(.studioTitle).multilineTextAlignment(.center)
            HStack(alignment: .bottom, spacing: 20) {
                thumb(first, subject.entries.first?.created)
                Image(systemName: "arrow.right").font(.title2).foregroundStyle(Theme.quiet).accessibilityHidden(true)
                thumb(last, subject.entries.last?.created)
            }
            .frame(maxHeight: 340)
            Text("\(subject.entries.count) drawings, \(Duration.seconds(plan.seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))").foregroundStyle(Theme.quiet)
            ValueSlider(title: "Time for each drawing", value: $hold, range: 0.2...3, text: "\(hold.formatted(.number.precision(.fractionLength(1)))) s", isLogarithmic: true).frame(maxWidth: 360).disabled(progress != nil)
            if let progress {
                ProgressView(value: progress) { Text("Making the video") }.frame(maxWidth: 360)
                Button("Stop") { work?.cancel() }.buttonStyle(.glass)
            } else {
                Button("Make the video", systemImage: "film") { make() }.buttonStyle(.glassProminent).controlSize(.large)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.sanguine) }
        }
        .frame(maxHeight: .infinity)
    }

    private func thumb(_ image: CGImage?, _ date: Date?) -> some View {
        VStack(spacing: 8) {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 2)).shadow(color: .black.opacity(0.18), radius: 6, y: 3) } else { Color.clear }
            if let date { Text(date, format: .dateTime.day().month().year()).font(.caption).foregroundStyle(Theme.quiet) }
        }
        .frame(maxWidth: 220)
    }

    private func make() {
        problem = nil
        progress = 0
        let plan = plan, name = subject.title.replacing("/", with: "-").replacing(":", with: "-")
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), url = folder.appending(path: "\(name).mp4")
        work = Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await plan.write(to: url) { p in await MainActor.run { progress = p } }
                film = url
                let p = AVPlayer(url: url)
                player = p
                p.play()
            } catch is CancellationError {} catch { problem = error.localizedDescription }
            progress = nil
        }
    }

    private func forget() {
        player?.pause()
        player = nil
        if let film { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
        film = nil
    }
}
