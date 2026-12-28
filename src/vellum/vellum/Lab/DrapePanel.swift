import Figure
import Interaction
import Geometry
import Renderer
import SceneCore
import SwiftUI
import simd

/// Lets cloths fall over what stands in the lab, and keeps each result as a form. Every form can have a cloth of its own, and a
/// figure can wear a skirt under a cape.
@Observable @MainActor final class Drapery {
    var style = DrapeStyle.cover
    var fabric = Fabric.linen
    var size = 1.0
    var colour = MaterialSpec.paper
    /// The form that gets the cloth. Nil hangs it in the empty room.
    private(set) var target: Int?
    private(set) var progress: Double?
    private(set) var problem: String?
    private var seed: UInt64 = 1
    /// What each cloth touched when it fell.
    private var touched: [Int: [Place]] = [:]
    private var task: Task<Void, Never>?

    /// A form as a cloth feels it: colour does not matter.
    private struct Place: Hashable { var id: Int, shape: FormShape, transform: Transform }
    private struct Job { var style: DrapeStyle, target: Int?, size: Double, fabric: Fabric, colour: MaterialSpec }

    static func isCloth(_ f: FormSpec) -> Bool { cloth(f) != nil }
    static func cloth(_ f: FormSpec) -> ClothSpec? { if case .cloth(let c) = f.shape { c } else { nil } }
    private static func isBody(_ f: FormSpec) -> Bool { if case .figure(let s) = f.shape { s.part == .body } else { false } }

    /// Everything that can carry a cloth: all but cloths and the hooks that hold them.
    static func solids(_ s: SceneSpec) -> [FormSpec] { s.forms.filter { !isCloth($0) && $0.name != "Hook" } }
    static func cloths(_ s: SceneSpec) -> [FormSpec] { s.forms.filter(isCloth) }

    /// What can be done with a form, or with an empty room.
    static func styles(on id: Int?, in spec: SceneSpec) -> [DrapeStyle] {
        guard let f = id.flatMap({ spec[form: $0] }) else { return [.onePoint, .twoPoints] }
        return isBody(f) ? [.skirt, .cape, .lap] : [.cover]
    }
    static func range(_ s: DrapeStyle) -> ClosedRange<Double> {
        switch s { case .cover: 0.4...1.8; case .onePoint, .twoPoints: 0.6...1.4; case .skirt: 0.3...0.85; case .cape: 0.4...1.1; case .lap: 0.6...1.1 }
    }
    private static func usual(_ s: DrapeStyle) -> Double { switch s { case .cover, .onePoint: 1; case .twoPoints: 0.9; case .skirt: 0.6; case .cape: 0.8; case .lap: 0.85 } }
    /// A cape goes over a skirt. Everything else takes the place of the cloth that was there.
    private static func isSamePlace(_ a: DrapeStyle, _ b: DrapeStyle) -> Bool { (a == .cape) == (b == .cape) }

    /// The form that carries a cloth. Scenes from before cloths knew it have only one.
    static func owner(_ c: ClothSpec, in s: SceneSpec) -> Int? {
        if let o = c.owner { return o }
        return solids(s).first { isBody($0) == [.skirt, .cape, .lap].contains(c.style) }?.id
    }
    /// The cloth that would be replaced.
    func current(_ s: SceneSpec) -> FormSpec? { Self.find(style, target, s) }
    private static func find(_ style: DrapeStyle, _ target: Int?, _ s: SceneSpec) -> FormSpec? {
        cloths(s).first { f in cloth(f).map { owner($0, in: s) == target && isSamePlace($0.style, style) } == true }
    }

    /// Follows what is selected, and takes over the settings of the cloth that is there already.
    func adopt(_ spec: SceneSpec, selection: Int?) {
        for f in Self.cloths(spec) where touched[f.id] == nil { touched[f.id] = Self.touching(f, spec) }
        let solids = Self.solids(spec)
        if let f = selection.flatMap({ spec[form: $0] }), let c = Self.cloth(f) { choose(Self.owner(c, in: spec), c.style, spec); return }
        if let s = selection, solids.contains(where: { $0.id == s }) { if s != target { choose(s, nil, spec) } }
        else if target.map({ t in !solids.contains { $0.id == t } }) ?? !solids.isEmpty { choose((solids.first(where: Self.isBody) ?? solids.first)?.id, nil, spec) }
        else if !Self.styles(on: target, in: spec).contains(style) { choose(target, nil, spec) }
    }

    func choose(_ id: Int?, _ wanted: DrapeStyle?, _ spec: SceneSpec) {
        let fitting = Self.styles(on: id, in: spec), worn = Self.cloths(spec).compactMap(Self.cloth).filter { Self.owner($0, in: spec) == id }.map(\.style)
        target = id
        style = wanted ?? worn.first(where: fitting.contains) ?? (fitting.contains(style) ? style : fitting[0])
        problem = nil
        if let f = current(spec), let c = Self.cloth(f) {
            (fabric, colour) = (c.fabric, f.material)
            size = c.style == style ? ((c.size * 20).rounded() / 20).clamped(Self.range(style).lowerBound, Self.range(style).upperBound) : Self.usual(style)
        } else {
            // Every new cloth gets a colour that the scene does not have yet.
            size = Self.usual(style)
            let used = Self.cloths(spec).map(\.material.name)
            colour = MaterialSpec.cloths.first { !used.contains($0.name) } ?? .paper
        }
    }

    /// Colours the cloth that is there, or the next one.
    func paint(_ m: MaterialSpec, _ lab: LabModel) {
        colour = m
        if let id = current(lab.spec)?.id { lab.edit { $0[form: id]?.material = m } }
    }

    private static func touching(_ f: FormSpec, _ s: SceneSpec) -> [Place] {
        let own = f.localMesh(detail: 48).transformed(by: f.transform).bounds, near: Float = 0.03, id = cloth(f).flatMap { owner($0, in: s) }
        return solids(s).filter { o in
            let b = o.localMesh(detail: 24).transformed(by: o.transform).bounds
            return o.id == id || (0..<3).allSatisfy { b.min[$0] < own.max[$0] + near && b.max[$0] > own.min[$0] - near }
        }.map { Place(id: $0.id, shape: $0.shape, transform: $0.transform) }
    }

    /// Cloths that lie where a form was, not where it is now.
    func outdated(_ spec: SceneSpec) -> [FormSpec] { Self.cloths(spec).filter { f in touched[f.id].map { $0 != Self.touching(f, spec) } == true } }

    func drape(_ lab: LabModel) {
        var jobs = [Job(style: style, target: target, size: size, fabric: fabric, colour: colour)]
        // A new skirt goes under the cape that is worn already, so the cape has to fall again.
        if style == .skirt || style == .lap, let f = Self.find(.cape, target, lab.spec), let c = Self.cloth(f) { jobs.append(job(f, c, lab.spec)) }
        run(jobs, lab)
    }
    func refresh(_ lab: LabModel) { run(outdated(lab.spec).compactMap { f in Self.cloth(f).map { job(f, $0, lab.spec) } }, lab) }
    private func job(_ f: FormSpec, _ c: ClothSpec, _ s: SceneSpec) -> Job { Job(style: c.style, target: Self.owner(c, in: s), size: c.size, fabric: c.fabric, colour: f.material) }

    private func run(_ jobs: [Job], _ lab: LabModel) {
        stop()
        problem = nil
        // A cloth whose form is gone has nothing left to lie on.
        let jobs = jobs.filter { j in j.target.map { lab.spec[form: $0] != nil } ?? Self.solids(lab.spec).isEmpty }
        guard !jobs.isEmpty else { problem = "The form under this cloth is gone. Take the cloth off."; return }
        progress = 0
        task = Task {
            defer { progress = nil }
            do {
                for (i, j) in jobs.enumerated() { try await fall(j, lab, Double(i), of: Double(jobs.count)) }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    private func fall(_ j: Job, _ lab: LabModel, _ part: Double, of parts: Double) async throws {
        let report: @Sendable (Double) -> Void = { [weak self] p in Task { @MainActor in if self?.progress != nil { self?.progress = (part + p) / parts } } }
        let solids = Self.solids(lab.spec).map { Place(id: $0.id, shape: $0.shape, transform: $0.transform) }, old = Self.find(j.style, j.target, lab.spec)?.id
        var scene = lab.spec
        // The cloth falls over all others, but not over the one it replaces, nor a skirt over the cape above it.
        scene.forms.removeAll { f in f.id == old || Self.cloth(f).map { c in c.style == .cape && Self.owner(c, in: lab.spec) == j.target && j.style != .cape } == true }
        seed += 1
        let (d, points) = try await Self.settle(scene, j.style, j.target, j.size, j.fabric, seed, report)
        try Task.checkCancellation()
        guard Self.solids(lab.spec).map({ Place(id: $0.id, shape: $0.shape, transform: $0.transform) }) == solids else { problem = "The scene changed while the cloth fell. Drape it again."; return }
        var id = 0
        lab.edit { s in
            if d.style == .onePoint || d.style == .twoPoints { s.forms.removeAll { $0.name == "Hook" } }
            id = old ?? s.nextFormID
            var f = d.form(id: id, points: points, material: j.colour, owner: j.target)
            f.name = j.target.flatMap { s[form: $0] }.map { "\(d.style.title) on \($0.name.lowercased())" } ?? "Hanging cloth"
            if s[form: id] != nil { s[form: id] = f } else { s.forms.append(f) }
            for p in d.pegs { s.forms.append(FormSpec(id: s.nextFormID, name: "Hook", shape: .sphere(radius: 0.011), transform: Transform(position: p + V3(0, 0.006, 0)))) }
        }
        if let f = lab.spec[form: id] { touched[id] = Self.touching(f, lab.spec) }
    }

    func stop() { task?.cancel(); task = nil; progress = nil }

    func remove(_ id: Int, _ lab: LabModel) {
        stop()
        problem = nil
        if lab.selection == id { lab.selection = target }
        touched[id] = nil
        lab.edit { s in
            let hangs = s[form: id].flatMap(Self.cloth).map { $0.style == .onePoint || $0.style == .twoPoints } == true
            s.forms.removeAll { $0.id == id || hangs && $0.name == "Hook" }
        }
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
        let spec = model.spec, solids = Drapery.solids(spec), styles = Drapery.styles(on: drapery.target, in: spec), current = drapery.current(spec), outdated = drapery.outdated(spec)
        Group {
            if solids.count > 1 {
                LabeledContent("Cloth for") {
                    Picker("Cloth for", selection: Binding { drapery.target } set: { model.selection = $0; drapery.choose($0, nil, spec) }) {
                        ForEach(solids) { f in Text(name(f, among: solids)).tag(Int?.some(f.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            if styles.count > 1 {
                Picker("Hang it", selection: Binding { drapery.style } set: { drapery.choose(drapery.target, $0, spec) }) { ForEach(styles, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
            }
            Picker("Fabric", selection: $drapery.fabric) { ForEach(Fabric.allCases, id: \.self) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 6) {
                Text("Colour: \(drapery.colour.name)").font(.subheadline)
                Swatches(materials: MaterialSpec.cloths, current: drapery.colour) { drapery.paint($0, model) }
            }
            ValueSlider(title: drapery.style == .skirt || drapery.style == .cape ? "Length" : "Size", value: $drapery.size, range: Drapery.range(drapery.style), text: "\(drapery.size.formatted(.number.precision(.fractionLength(2)))) m", onEditing: { _ in })
            Text(explanation).font(.footnote).foregroundStyle(Theme.quiet).wraps()
            if let p = drapery.progress {
                HStack(spacing: 14) {
                    ProgressView(value: p) { Text("The cloth is falling").font(.footnote) }
                    Button("Stop") { drapery.stop() }.buttonStyle(.bordered)
                }
            } else {
                if let problem = drapery.problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.sanguine).wraps() }
                Button(current == nil ? "Drape" : "Drape again", systemImage: "tshirt") { drapery.drape(model) }.buttonStyle(.borderedProminent)
                if !outdated.isEmpty {
                    HStack {
                        Label(outdated.count == 1 ? "Something moved, so one cloth no longer fits." : "Something moved, so \(outdated.count) cloths no longer fit.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.sanguine).wraps()
                        Spacer(minLength: 8)
                        Button("Let them fall again") { drapery.refresh(model) }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
            cloths(spec, solids)
        }
        .onAppear {
            drapery.adopt(spec, selection: model.selection)
            #if DEBUG
            if let s = UserDefaults.standard.string(forKey: "drape").flatMap(DrapeStyle.init), drapery.progress == nil { drapery.choose(drapery.target, s, spec); drapery.drape(model) }
            if UserDefaults.standard.bool(forKey: "drapeAll") { drapeAll() }
            #endif
        }
        .onChange(of: model.selection) { drapery.adopt(model.spec, selection: model.selection) }
        .onChange(of: solids.map(\.id)) { drapery.adopt(model.spec, selection: model.selection) }
    }

    #if DEBUG
    /// A cloth on every form, one after another, for screenshots.
    private func drapeAll() {
        Task {
            for f in Drapery.solids(model.spec) {
                drapery.choose(f.id, nil, model.spec)
                drapery.drape(model)
                while drapery.progress != nil { try? await Task.sleep(for: .milliseconds(50)) }
            }
        }
    }
    #endif

    /// Everything that is draped now. A tap brings its settings back.
    @ViewBuilder private func cloths(_ spec: SceneSpec, _ solids: [FormSpec]) -> some View {
        let all = Drapery.cloths(spec), chosen = drapery.current(spec)?.id
        if !all.isEmpty {
            VStack(spacing: 2) {
                ForEach(all) { f in
                    HStack(spacing: 10) {
                        Button { model.selection = f.id; drapery.adopt(spec, selection: f.id) } label: {
                            HStack(spacing: 10) {
                                Circle().fill(Swatches.colour(f.material)).frame(width: 18, height: 18).overlay { Circle().stroke(Theme.ink.opacity(0.3)) }
                                Text(title(f, spec, solids)).font(.subheadline.weight(f.id == chosen ? .semibold : .regular)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(f.id == chosen ? .isSelected : [])
                        Button("Take it off", systemImage: "xmark") { drapery.remove(f.id, model) }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(Theme.quiet).help("Take it off")
                    }
                    .padding(.horizontal, 10).frame(minHeight: 34)
                    .background(f.id == chosen ? Theme.ink.opacity(0.08) : .clear, in: .rect(cornerRadius: 9))
                }
            }
        }
    }
    private func title(_ f: FormSpec, _ spec: SceneSpec, _ solids: [FormSpec]) -> String {
        guard let c = Drapery.cloth(f) else { return f.name }
        guard let o = Drapery.owner(c, in: spec).flatMap({ spec[form: $0] }) else { return "Hanging cloth" }
        return "\(c.style == .cover ? "Cloth" : c.style.title) on \(name(o, among: solids).lowercased())"
    }
    /// Forms of the same kind are told apart by a number.
    private func name(_ f: FormSpec, among all: [FormSpec]) -> String {
        let same = all.filter { $0.name == f.name }
        return same.count < 2 ? f.name.capitalized : "\(f.name.capitalized) \((same.firstIndex { $0.id == f.id } ?? 0) + 1)"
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
