import Exercises
import Interaction
import Journal
import Geometry
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// Versions of one arrangement, side by side.
struct CompareView: View {
    @Query private var versions: [PlateRecord]
    @State private var showsValues = true
    @State private var showsThirds = false
    @State private var left: PersistentIdentifier?
    @State private var right: PersistentIdentifier?
    @Environment(\.horizontalSizeClass) private var width

    init(group: String) { _versions = Query(filter: #Predicate { $0.group == group }, sort: \.created) }

    var body: some View {
        let a = versions.first { $0.persistentModelID == left } ?? versions.dropLast().last, b = versions.first { $0.persistentModelID == right } ?? versions.last
        VStack(spacing: 16) {
            if versions.count < 2 {
                ContentUnavailableView("Nothing to compare yet", systemImage: "rectangle.split.2x1", description: Text("Keep at least two versions of an arrangement in the lab, under Frame."))
            } else {
                let layout = width == .compact ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
                layout {
                    side(a, $left)
                    side(b, $right)
                }
                HStack {
                    Toggle("Three values", isOn: $showsValues)
                    Toggle("Thirds", isOn: $showsThirds)
                }
                .toggleStyle(.button)
                .buttonStyle(.glass)
                Text("Look at both from a distance, or squint. Which one shows its subject first?").font(.subheadline).foregroundStyle(Theme.quiet)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Compare versions")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func side(_ r: PlateRecord?, _ choice: Binding<PersistentIdentifier?>) -> some View {
        VStack(spacing: 10) {
            if let r, let scene = r.scene {
                ValueSketch(scene: scene, showsValues: showsValues, showsThirds: showsThirds)
                Picker("Version", selection: Binding { r.persistentModelID } set: { choice.wrappedValue = $0 }) {
                    ForEach(Array(versions.enumerated()), id: \.element.persistentModelID) { i, v in Text("Version \(i + 1), \(v.created.formatted(date: .omitted, time: .shortened))").tag(v.persistentModelID) }
                }
                .labelsHidden()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A sheet with the outline and, if wanted, three values.
private struct ValueSketch: View {
    let scene: SceneSpec
    let showsValues: Bool
    let showsThirds: Bool
    @State private var strokes: (lines: [Stroke], values: [Stroke], thirds: [Stroke]) = ([], [], [])

    var body: some View {
        GeometryReader { g in
            let aspect = scene.camera.frame.aspect, height = min(g.size.height, g.size.width / aspect)
            StrokeCanvas(strokes: (showsValues ? strokes.values : []) + strokes.lines + (showsThirds ? strokes.thirds : []), frame: PlateFrame(rect: CGRect(x: 0, y: 0, width: height * aspect, height: height)), scale: 1.2)
                .frame(width: height * aspect, height: height)
                .overlay { Rectangle().stroke(Theme.ink.opacity(0.4)) }
                .sheetOfPaper()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: scene) { strokes = await Self.make(scene) }
        .accessibilityElement()
        .accessibilityLabel("Version with \(scene.forms.map(\.name).formatted(.list(type: .and)))")
    }

    @concurrent private static func make(_ s: SceneSpec) async -> (lines: [Stroke], values: [Stroke], thirds: [Stroke]) {
        let b = StageBuilder(s)
        return (b.stage(.contour).strokes, b.stage(.masses).strokes, b.stage(.guides).strokes)
    }
}
