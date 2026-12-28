import Figure
import Interaction
import Geometry
import Renderer
import SceneCore
import SwiftUI

/// Lets a cloth fall over what stands in the lab, and keeps the result as a form.
@Observable @MainActor final class Drapery {
    var style = DrapeStyle.cover
    var fabric = Fabric.linen
    var size = 1.0
    private(set) var progress: Double?
    private(set) var problem: String?
    private var seed: UInt64 = 1
    /// What the cloth touched when it fell.
    private var base: [FormSpec]?
    private var task: Task<Void, Never>?

    /// What can be done with the scene as it stands.
    static func styles(for spec: SceneSpec) -> [DrapeStyle] {
        let solid = under(spec)
        if solid.contains(where: { if case .figure(let f) = $0.shape { f.part == .body } else { false } }) { return [.skirt, .cape, .lap] }
        return solid.isEmpty ? [.onePoint, .twoPoints] : [.cover]
    }
    static func range(_ s: DrapeStyle) -> ClosedRange<Double> {
        switch s { case .cover: 0.4...1.8; case .onePoint, .twoPoints: 0.6...1.4; case .skirt: 0.3...0.85; case .cape: 0.4...1.1; case .lap: 0.6...1.1 }
    }
    private static func usual(_ s: DrapeStyle) -> Double { switch s { case .cover, .onePoint: 1; case .twoPoints: 0.9; case .skirt: 0.6; case .cape: 0.8; case .lap: 0.85 } }

    /// Everything but cloths and the hooks that hold them.
    private static func under(_ s: SceneSpec) -> [FormSpec] { s.forms.filter { !isCloth($0) && $0.name != "Hook" } }
    static func isCloth(_ f: FormSpec) -> Bool { if case .cloth = f.shape { true } else { false } }

    func adopt(_ spec: SceneSpec) {
        let fitting = Self.styles(for: spec)
        let old = spec.forms.lazy.compactMap { f in if case .cloth(let c) = f.shape { c.style } else { nil } }.first
        if base == nil, old != nil { base = Self.under(spec) }
        if let old, fitting.contains(old), !fitting.contains(style) || progress == nil && base == nil { choose(old) } else if !fitting.contains(style) { choose(fitting[0]) }
    }
    func choose(_ s: DrapeStyle) { style = s; size = Self.usual(s); problem = nil }

    /// The cloth lies where the form was, not where it is now.
    func isOutdated(_ spec: SceneSpec) -> Bool { spec.forms.contains(where: Self.isCloth) && base.map { $0 != Self.under(spec) } == true }

    func drape(_ lab: LabModel) {
        stop()
        problem = nil
        progress = 0
        let under = Self.under(lab.spec), style = style, size = size, fabric = fabric, seed = seed
        self.seed += 1
        var scene = lab.spec
        scene.forms = under
        let target = lab.selection
        let report: @Sendable (Double) -> Void = { [weak self] p in Task { @MainActor in if self?.progress != nil { self?.progress = p } } }
        task = Task {
            defer { progress = nil }
            do {
                let (d, points) = try await Self.settle(scene, style, target, size, fabric, seed, report)
                try Task.checkCancellation()
                guard Self.under(lab.spec) == under else { problem = "The scene changed while the cloth fell. Drape it again."; return }
                base = under
                lab.edit { s in
                    let old = s.forms.first(where: Self.isCloth)
                    s.forms = under
                    for p in d.pegs { s.forms.append(FormSpec(id: s.nextFormID, name: "Hook", shape: .sphere(radius: 0.011), transform: Transform(position: p + V3(0, 0.006, 0)))) }
                    s.forms.append(d.form(id: s.nextFormID, points: points, material: old?.material ?? .paper))
                }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    func stop() { task?.cancel(); task = nil; progress = nil }

    func remove(_ lab: LabModel) {
        stop()
        base = nil
        lab.edit { $0.forms = Self.under($0) }
    }

    @concurrent private static func settle(_ s: SceneSpec, _ style: DrapeStyle, _ id: Int?, _ size: Double, _ fabric: Fabric, _ seed: UInt64, _ progress: @escaping @Sendable (Double) -> Void) async throws -> (Draping, [V3]) {
        let d = try Draping(style, in: s, on: id, size: size, fabric: fabric, seed: seed)
        return (d, try await ClothSolver().settle(d, progress: progress).points)
    }
}

struct DrapePanel: View {
    @Bindable var model: LabModel
    @Bindable var drapery: Drapery

    var body: some View {
        let styles = Drapery.styles(for: model.spec), hasCloth = model.spec.forms.contains(where: Drapery.isCloth), isOutdated = drapery.isOutdated(model.spec)
        Group {
            if styles.count > 1 {
                Picker("Hang it", selection: Binding { drapery.style } set: { drapery.choose($0) }) { ForEach(styles, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
            }
            Picker("Fabric", selection: $drapery.fabric) { ForEach(Fabric.allCases, id: \.self) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
                .labelsHidden()
            ValueSlider(title: drapery.style == .skirt || drapery.style == .cape ? "Length" : "Size", value: $drapery.size, range: Drapery.range(drapery.style), text: "\(drapery.size.formatted(.number.precision(.fractionLength(2)))) m", onEditing: { _ in })
            Text(explanation).font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            if let p = drapery.progress {
                HStack(spacing: 14) {
                    ProgressView(value: p) { Text("The cloth is falling").font(.footnote) }
                    Button("Stop") { drapery.stop() }.buttonStyle(.bordered)
                }
            } else {
                if let problem = drapery.problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.sanguine).fixedSize(horizontal: false, vertical: true) }
                else if isOutdated { Label("The scene has changed, so the cloth no longer fits it.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.sanguine).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button(hasCloth ? "Drape again" : "Drape", systemImage: "tshirt") { drapery.drape(model) }.buttonStyle(.borderedProminent)
                    Spacer()
                    if hasCloth { Button("Take it off", systemImage: "xmark") { drapery.remove(model) }.buttonStyle(.bordered) }
                }
            }
        }
        .onAppear {
            drapery.adopt(model.spec)
            #if DEBUG
            if let s = UserDefaults.standard.string(forKey: "drape").flatMap(DrapeStyle.init), drapery.progress == nil { drapery.choose(s); drapery.drape(model) }
            #endif
        }
        .onChange(of: styles) { drapery.adopt(model.spec) }
    }

    private var explanation: String {
        switch drapery.style {
        case .cover: "The cloth takes the shape of the form where it rests. Folds begin at the corners and edges, where it starts to fall."
        case .onePoint: "All folds start at one point and widen as they fall, like long cones."
        case .twoPoints: "Every fold is pulled to both points. The lower it hangs, the wider and flatter the curve."
        case .skirt: "The waist holds the cloth. It is a full circle, so it falls in folds and its hem is an ellipse."
        case .cape: "Neck and shoulders hold the cloth. Below the shoulders it hangs free."
        case .lap: "Tucked in at the waist, the cloth lies on the thighs, sags between the knees and drops from there."
        }
    }
}
