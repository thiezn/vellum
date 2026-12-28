import Interaction
import Geometry
import SceneCore
import StageEngine
import SwiftUI
import simd

/// The contents of the open control panel.
struct LabPanel: View {
    let panel: LabView.Panel
    @Bindable var model: LabModel
    let guide: PerspectiveGuide
    let drapery: Drapery
    /// The height that a long panel may take before it scrolls.
    var room = 500.0
    @State private var height = 100.0

    var body: some View {
        ScrollView {
            controls.onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, max(room, 160)))
        .tint(Theme.sanguine)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch panel {
            case .figure: FigurePanel(model: model, page: Self.startPage)
            case .drape: DrapePanel(model: model, drapery: drapery)
            case .view: viewControls
            case .lens: lensControls
            case .guides: guideControls
            case .forms: formControls
            case .light: LightPanel(model: model)
            case .study: studyControls
            case .frame: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func editing(_ on: Bool) { on ? model.beginEditing() : model.endEditing() }
    private func metres(_ v: Double) -> String { "\(v.formatted(.number.precision(.fractionLength(2)))) m" }

    // MARK: View

    private static var startPage: FigurePanel.Page {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "body") ? .body : .pose
        #else
        .pose
        #endif
    }

    @ViewBuilder private var viewControls: some View {
        let camera = model.spec.camera
        Picker("Picture plane", selection: Binding { camera.picturePlane } set: { model.setPicturePlane($0) }) {
            Text("1 point").tag(CameraSpec.PicturePlane.frontal)
            Text("2 point").tag(CameraSpec.PicturePlane.vertical)
            Text("3 point").tag(CameraSpec.PicturePlane.free)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(camera.projection == .orthographic)
        Text(explanation).font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        Toggle("Horizon", isOn: $model.showsHorizon)
        Toggle("Orthographic", isOn: Binding { camera.projection == .orthographic } set: { _ in model.toggleProjection() })
        ValueSlider(title: "Eye level", value: Binding { camera.position.y } set: { y in
            model.edit { s in
                let r = s.camera.distance, limit = 0.65 * r
                let rise = (y - s.camera.target.y).clamped(-limit, limit)
                let flat = V2(s.camera.position.x - s.camera.target.x, s.camera.position.z - s.camera.target.z)
                let d = flat / max(simd.length(flat), 1e-6) * (r * r - rise * rise).squareRoot()
                s.camera.position = s.camera.target + V3(d.x, rise, d.y)
            }
        }, range: 0.05...4, text: metres(camera.position.y), onEditing: editing)
    }

    private var explanation: String {
        let c = model.spec.camera
        if c.projection == .orthographic { return "Parallel lines stay parallel and size does not change with distance. Nothing converges, so there is no horizon in the picture." }
        return switch c.picturePlane {
        case .frontal: "The picture plane is parallel to the front of the room. Width and height stay parallel; only depth converges, to one point."
        case .vertical: "The picture plane stays upright, so uprights stay parallel. Each level direction has its own vanishing point on the horizon."
        case .free: "The picture plane tilts with your gaze, so uprights converge too: below the horizon when you look down, above it when you look up."
        }
    }

    // MARK: Lens

    @ViewBuilder private var lensControls: some View {
        let camera = model.spec.camera
        ValueSlider(title: "Focal length", value: Binding { camera.focalLength } set: { model.setFocalLength($0) }, range: CameraSpec.focalRange, text: "\(Int(camera.focalLength.rounded())) mm · \(Int(camera.fieldOfView.rounded()))°", isLogarithmic: true, onEditing: editing)
        HStack {
            ForEach([24.0, 35, 50, 85, 135], id: \.self) { mm in
                Button("\(Int(mm))") { model.setFocalLength(mm) }.buttonStyle(.bordered).monospacedDigit().accessibilityLabel("\(Int(mm)) millimetres")
            }
        }
        .controlSize(.small)
        ValueSlider(title: "Distance", value: Binding { camera.distance } set: { d in model.edit { $0.camera.dolly(d / $0.camera.distance) } }, range: 0.6...20, text: metres(camera.distance), isLogarithmic: true, onEditing: editing)
        Toggle("Keep the subject the same size", isOn: $model.keepsSubjectSize)
        Text("The lens only enlarges the picture. Distance is what changes perspective: come close and lines converge steeply, step back and they flatten. Keep the size fixed and move the lens to see both at once.")
            .font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Guides

    @ViewBuilder private var guideControls: some View {
        Toggle("Horizon", isOn: $model.showsHorizon)
        Toggle("Lines to the vanishing points", isOn: $model.showsConvergence)
        Toggle("Show points outside the picture", isOn: $model.stepsBack)
        Toggle("Hidden edges", isOn: $model.showsHiddenEdges)
        if model.selection == nil {
            Text("Tap a form to see where its edges converge.").font(.footnote).foregroundStyle(Theme.quiet)
        } else {
            let found = guide.namedPoints
            Text(found.isEmpty ? "All edges are parallel to the picture plane: nothing converges." : "\(found.count) vanishing point\(found.count == 1 ? "" : "s") for this form. Red follows its width, ochre its height, blue its depth.")
                .font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Study

    @ViewBuilder private var studyControls: some View {
        Picker("Look", selection: $model.look) { ForEach(LabModel.Look.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented)
            .labelsHidden()
        if model.look != .shaded {
            HStack {
                Picker("Medium", selection: $model.medium) { ForEach(Medium.all) { Text($0.name).tag($0) } }
                    .pickerStyle(.menu)
                    .labelsHidden()
                Spacer()
                if model.look == .lines { Toggle("Tone", isOn: $model.drawsTone).toggleStyle(.button) }
            }
        }
        Picker("Values", selection: $model.valueSteps) {
            Text("All").tag(0).accessibilityLabel("All values")
            ForEach(2..<6) { Text("\($0)").tag($0).accessibilityLabel("\($0) values") }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(model.look == .lines)
        Toggle("Form lines", isOn: $model.showsCrossContours)
        Toggle("Edges", isOn: $model.showsEdges)
        if model.showsEdges { edgeKey }
        Toggle("Light rays", isOn: $model.showsLightRays)
        Toggle("Names of light and shadow", isOn: $model.showsZones)
        if (model.showsZones || model.showsLightRays) && model.selection == nil {
            Text("Tap a form to study the light on it.").font(.footnote).foregroundStyle(Theme.quiet)
        }
    }

    private var edgeKey: some View {
        HStack(spacing: 14) {
            ForEach(EdgeQuality.allCases, id: \.self) { q in
                let s = StudyOverlay.style(q)
                HStack(spacing: 5) {
                    Path { $0.move(to: CGPoint(x: 0, y: 5)); $0.addLine(to: CGPoint(x: 22, y: 5)) }.stroke(s.colour, style: s.stroke).frame(width: 22, height: 10)
                    Text(q.title).font(.caption)
                }
                .help(q.explanation)
                .accessibilityElement(children: .combine)
                .accessibilityHint(q.explanation)
            }
        }
    }

    // MARK: Forms

    @ViewBuilder private var formControls: some View {
        HStack(spacing: 10) {
            ForEach(Self.shapes, id: \.name) { s in
                Button { model.add(s.shape) } label: { Image(systemName: s.symbol).font(.title3).frame(width: 36, height: 30) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Add a \(s.name)")
                    .help("Add a \(s.name)")
            }
        }
        if let form = model.selectedForm {
            Picker("Tool", selection: $model.tool) { ForEach(LabModel.Tool.fitting(form.shape)) { Label($0.title, systemImage: $0.symbol).tag($0) } }
                .pickerStyle(.segmented)
                .labelsHidden()
            if !form.shape.isFigure { ForEach(0..<3, id: \.self) { axis in
                ValueSlider(title: ["Width", "Height", "Depth"][axis], value: Binding { form.shape.size[axis] * form.transform.scale[axis] } set: { v in
                    model.edit { s in
                        guard var f = s[form: form.id] else { return }
                        let isResting = abs(Double(f.localMesh(detail: 32).transformed(by: f.transform).bounds.min.y)) < 0.01
                        f.transform.scale[axis] = v / f.shape.size[axis]
                        if isResting { f.restOnGround() }
                        s[form: form.id] = f
                    }
                }, range: 0.05...3, text: metres(form.shape.size[axis] * form.transform.scale[axis]), isLogarithmic: true, onEditing: editing)
                    .tint(Theme.axis(axis))
            } }
            MaterialRow(model: model)
            HStack {
                Button("On the ground", systemImage: "arrow.down.to.line") { model.edit { s in s[form: form.id]?.restOnGround() } }
                Spacer()
                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateSelection() }
                Button("Delete", systemImage: "trash", role: .destructive) { model.deleteSelection() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
        } else {
            MaterialRow(model: model)
            Text("Add a form, or tap one in the scene to change it.").font(.footnote).foregroundStyle(Theme.quiet)
        }
    }

    private static let shapes: [(name: String, symbol: String, shape: FormShape)] = [
        ("box", "cube", .box(size: V3(0.5, 0.5, 0.5))),
        ("sphere", "circle.fill", .sphere(radius: 0.25)),
        ("cylinder", "cylinder", .cylinder(radius: 0.2, height: 0.6)),
        ("cone", "cone", .cone(radius: 0.25, topRadius: 0, height: 0.6)),
    ]
}
