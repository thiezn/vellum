import Interaction
import Journal
import Geometry
import SceneCore
import StageEngine
import SwiftData
import SwiftUI

/// The viewfinder: a sheet of any shape, moved over the scene.
struct FramePanel: View {
    @Bindable var model: LabModel
    let group: String
    let keep: () -> Void
    @Query private var versions: [PlateRecord]

    init(model: LabModel, group: String, keep: @escaping () -> Void) {
        self.model = model
        self.group = group
        self.keep = keep
        _versions = Query(filter: #Predicate { $0.group == group })
    }

    var body: some View {
        let picture = model.spec.camera.frame.aspect
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Viewfinder", isOn: Binding { model.viewfinder != nil } set: { if $0 { model.placeViewfinder() } else { model.viewfinder = nil } })
            if let v = model.viewfinder {
                Picker("Shape", selection: Binding { Viewfinder.shapes.min { abs($0.aspect - v.aspect) < abs($1.aspect - v.aspect) }!.aspect } set: { model.viewfinder = v.reshaped($0, in: picture) }) {
                    ForEach(Viewfinder.shapes, id: \.aspect) { Text($0.name).tag($0.aspect) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle("Thirds", isOn: $model.showsThirds)
                Toggle("Diagonals", isOn: $model.showsDiagonals)
                Text("Guides help you notice where things sit. They do not decide.").font(.footnote).foregroundStyle(Theme.quiet)
            } else {
                Text("Put a frame over the scene to find your picture. Drag it, or pull a corner. Outside the frame you still turn the scene.").font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Keep version", systemImage: "plus.rectangle.on.rectangle", action: keep)
                Spacer()
                if !versions.isEmpty { NavigationLink(versions.count == 1 ? "1 version" : "Compare \(versions.count)", value: Route.compare(group)) }
            }
            .buttonStyle(.bordered)
        }
        .tint(Theme.sanguine)
    }
}

/// Dims what falls outside the frame.
struct FinderOverlay: View {
    let finder: Viewfinder
    let frame: PlateFrame
    let showsThirds: Bool
    let showsDiagonals: Bool
    let isEditing: Bool

    var body: some View {
        Canvas { context, size in
            let a = frame.view(finder.low), b = frame.view(finder.high), r = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            var outside = Path(CGRect(origin: .zero, size: size))
            outside.addRect(r)
            context.fill(outside, with: .color(Theme.paper.opacity(0.72)), style: FillStyle(eoFill: true))
            var guides = Path()
            func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
                guides.move(to: CGPoint(x: r.minX + r.width * x0, y: r.minY + r.height * y0))
                guides.addLine(to: CGPoint(x: r.minX + r.width * x1, y: r.minY + r.height * y1))
            }
            if showsThirds { for k in [1.0 / 3, 2.0 / 3] { line(k, 0, k, 1); line(0, k, 1, k) } }
            if showsDiagonals { line(0, 0, 1, 1); line(0, 1, 1, 0) }
            context.stroke(guides, with: .color(.white.opacity(0.7)), lineWidth: 2.5)
            context.stroke(guides, with: .color(Theme.ink.opacity(0.7)), lineWidth: 1)
            context.stroke(Path(r), with: .color(Theme.ink), lineWidth: 1.5)
            guard isEditing else { return }
            for (x, y) in [(r.minX, r.minY), (r.maxX, r.minY), (r.minX, r.maxY), (r.maxX, r.maxY)] {
                let knob = Path(ellipseIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14))
                context.fill(knob, with: .color(Theme.sanguine))
                context.stroke(knob, with: .color(.white), lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
