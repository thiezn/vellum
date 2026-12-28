import Figure
import Geometry
import Interaction
import SceneCore
import SwiftUI
import simd

/// Posing and shaping of the selected figure.
struct FigurePanel: View {
    @Bindable var model: LabModel
    enum Page: String, CaseIterable { case pose = "Pose", body = "Body" }
    @State private var page = Page.pose
    @State private var showsLocal = false

    init(model: LabModel, page: Page = .pose) {
        self.model = model
        _page = State(initialValue: page)
    }

    private func editing(_ on: Bool) { on ? model.beginEditing() : model.endEditing() }

    var body: some View {
        if let figure = model.selectedFigure {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Figure", selection: $page) { ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                switch page {
                case .pose: pose(figure)
                case .body: shape(figure.shape)
                }
            }
        } else {
            Text("Tap a figure to pose it.").font(.footnote).foregroundStyle(Theme.quiet)
        }
    }

    // MARK: Pose

    private func presets(_ part: FigureSpec.Part) -> [PosePreset] { switch part { case .body: PosePreset.bodies; case .hand: PosePreset.hands; case .bust: PosePreset.heads } }

    @ViewBuilder private func pose(_ f: FigureSpec) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(presets(f.part)) { p in
                    Button { model.setPose(p) } label: {
                        VStack(spacing: 2) {
                            if f.part != .bust { PoseGlyph(preset: p, part: f.part).frame(width: 62, height: 62) }
                            Text(p.name).font(.caption).lineLimit(2, reservesSpace: f.part != .bust).multilineTextAlignment(.center).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        }
                        .frame(width: 86)
                        .padding(.vertical, 6)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink)
                    .background(Theme.ink.opacity(0.06), in: .rect(cornerRadius: 12))
                    .help(p.idea)
                    .accessibilityHint(p.idea)
                }
            }
        }
        .scrollIndicators(.hidden)
        Picker("Drag to", selection: $model.tool) { ForEach(LabModel.Tool.fitting(model.selectedForm?.shape)) { Label($0.title, systemImage: $0.symbol).tag($0) } }
            .pickerStyle(.segmented)
            .labelsHidden()
        switch f.part {
        case .body:
            Text(model.tool == .pose ? "Drag a dot to pull that part. Tap a dot to lock it in place: with a hand locked, an elbow moves without it." : model.tool == .turn ? "Drag the figure to turn it." : "Drag the figure across the ground.")
                .font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            locks
            balance
        case .hand(let side): hand(f, side)
        case .bust: head(f)
        }
        HStack {
            Button("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { model.mirrorPose() }
            Spacer()
            if f.part == .body { Toggle("Balance", systemImage: "scalemass", isOn: $model.showsBalance).toggleStyle(.onOff) }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    /// Every point that can be held, for those who cannot or do not want to hit a dot.
    private var locks: some View {
        HStack {
            Menu {
                Button("Lock hands and feet") { model.locked.formUnion(Side.allCases.flatMap { [.hand($0), .foot($0)] }) }
                Button("Let go of everything") { model.locked = [] }.disabled(model.locked.isEmpty)
                Divider()
                ForEach(PoseHandle.allCases) { h in
                    Toggle(h.name.prefix(1).capitalized + h.name.dropFirst(), isOn: Binding { model.locked.contains(h) } set: { if $0 { model.locked.insert(h) } else { model.locked.remove(h) } })
                }
            } label: { Label(model.locked.isEmpty ? "Lock points" : "\(model.locked.count) locked", systemImage: model.locked.isEmpty ? "lock.open" : "lock.fill") }
                .fixedSize()
            if !model.locked.isEmpty { Button("Let go") { model.locked = [] } }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    @ViewBuilder private var balance: some View {
        if let b = model.balance {
            Label(b.isBalanced ? "In balance" : "Would fall", systemImage: b.isBalanced ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(b.isBalanced ? Theme.ink : Theme.sanguine)
                .help("The centre of mass must stay above the area between the points that carry the body.")
                .accessibilityHint("The centre of mass must stay above the area between the points that carry the body.")
        }
    }

    private func angle(_ title: LocalizedStringKey, _ parts: [(Joint.Part, Side?)], _ axis: Int, _ share: [Double] = []) -> some View {
        let first = parts[0], limits = JointLimits.of(first.0)[axis], value = model.selectedFigure?.pose[first.0, first.1][axis] ?? 0
        return ValueSlider(title: title, value: Binding { value } set: { v in
            model.setPose { pose in
                for (i, p) in parts.enumerated() {
                    var a = pose[p.0, p.1]
                    a[axis] = v * (share.isEmpty ? 1 : share[i])
                    pose[p.0, p.1] = a
                }
            }
        }, range: limits, text: "\(Int(value.rounded()))°", onEditing: editing)
    }

    @ViewBuilder private func hand(_ f: FigureSpec, _ side: Side) -> some View {
        let fingers: [(LocalizedStringKey, [Joint.Part])] = [("Index finger", [.index1, .index2]), ("Middle finger", [.middle1, .middle2]), ("Ring finger", [.ring1, .ring2]), ("Little finger", [.little1, .little2]), ("Thumb", [.thumb1, .thumb2])]
        VStack(spacing: 6) {
            ForEach(Array(fingers.enumerated()), id: \.offset) { _, item in angle(item.0, item.1.map { ($0, side) }, 0) }
            angle("Wrist", [(.wrist, side)], 0)
        }
        .controlSize(.small)
        Text("The last joint of a finger follows the middle one, as tendons make it do.").font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func head(_ f: FigureSpec) -> some View {
        // Neck and head share every movement.
        angle("Down and up", [(.head, nil), (.neck, nil)], 0)
        angle("Turn", [(.head, nil), (.neck, nil)], 2)
        angle("Lean", [(.head, nil), (.neck, nil)], 1)
    }

    // MARK: Body

    private func slider(_ title: LocalizedStringKey, _ low: String, _ high: String, _ path: WritableKeyPath<BodyShape, Double>) -> some View {
        let v = model.selectedFigure?.shape[keyPath: path] ?? 0
        return ValueSlider(title: title, value: Binding { v } set: { x in
            guard var s = model.selectedFigure?.shape else { return }
            s[keyPath: path] = x
            model.setShape(s)
        }, range: 0...1, text: v < 0.33 ? low : v > 0.67 ? high : "", onEditing: editing)
    }

    /// A change from the average, in both directions.
    private func local(_ title: LocalizedStringKey, _ c: BodyControl, _ low: String, _ high: String) -> some View {
        let v = model.selectedFigure?.shape.controls[c] ?? 0
        return ValueSlider(title: title, value: Binding { v } set: { x in
            guard var t = model.selectedFigure?.shape else { return }
            t.controls[c] = abs(x) < 0.03 ? nil : x
            model.setShape(t)
        }, range: -1...1, text: v == 0 ? "average" : v < 0 ? low : high, onEditing: editing)
    }

    @ViewBuilder private func shape(_ s: BodyShape) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(BodyPreset.all) { b in
                    Button(b.name) { model.setShape(b.shape) }
                        .buttonStyle(.bordered)
                        .tint(b.shape == s ? Theme.sanguine : Theme.ink)
                        .accessibilityAddTraits(b.shape == s ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        if let m = model.measures {
            Text("\(m.height.formatted(.number.precision(.fractionLength(2)))) m, \(m.heads.formatted(.number.precision(.fractionLength(1)))) heads tall, waist \(Int((m.waist * 100).rounded())) cm, hips \(Int((m.seat * 100).rounded())) cm").font(.subheadline).foregroundStyle(Theme.quiet)
        }
        VStack(spacing: 6) {
            slider("Height", "short", "tall", \.height)
            slider("Build", "lean", "heavy", \.build)
            slider("Muscle", "soft", "strong", \.muscle)
            local("Definition", .tone, "soft", "toned")
            local("Hips", .hips, "narrow", "wide")
            if s.sex > 0.15 { local("Breasts", .breasts, "small", "large") }
            slider("Sex characteristics", "male", "female", \.sex)
            slider("Age", "young adult", "old", \.age)
        }
        .controlSize(.small)
        DisclosureGroup("Local proportions", isExpanded: $showsLocal) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach([BodyControl.shoulders, .chest, .waist, .torso, .legs, .arms, .neck, .head, .hands, .feet, .jaw]) { c in
                        local(LocalizedStringKey(c.rawValue.capitalized), c, "smaller", "larger")
                    }
                }
                .controlSize(.small)
            }
            .frame(height: 170)
        }
        .font(.subheadline)
    }
}

/// A pose as a few lines, for choosing one.
private struct PoseGlyph: View {
    let preset: PosePreset
    let part: FigureSpec.Part
    private static var made: [String: [[V2]]] = [:]

    private var lines: [[V2]] {
        let key = "\(part).\(preset.id)"
        if let l = Self.made[key] { return l }
        let isHand = part != .body
        let r = ResolvedFigure(FigureSpec(shape: BodyPreset.all[0].shape, pose: preset.pose)), view = Transform.yaw(isHand ? 105 : -28)
        func at(_ b: String) -> V2 { let p = view.act(r.segment(b).origin); return V2(p.x, -p.y) }
        var out: [[V2]] = []
        if isHand {
            out = (1...5).map { f in [at("lowerarm02.R"), at("wrist.R")] + (f == 1 ? 1...3 : 1...3).map { at("finger\(f)-\($0).R") } }
        } else {
            let crown = view.act(r.segment("head").point(V3(0, 0.17, 0))), top = V2(crown.x, -crown.y)
            out = [[top, at("head"), at("neck01"), at("spine03"), at("root")], [at("upperarm01.L"), at("neck01"), at("upperarm01.R")], [at("upperleg01.L"), at("root"), at("upperleg01.R")]]
            for s in ["L", "R"] { out += [["upperarm01", "lowerarm01", "wrist", "finger3-1"].map { at("\($0).\(s)") }, ["upperleg01", "lowerleg01", "foot", "toe3-1"].map { at("\($0).\(s)") }] }
        }
        Self.made[key] = out
        return out
    }

    var body: some View {
        Canvas { context, size in
            let lines = lines, all = lines.flatMap(\.self)
            guard let first = all.first else { return }
            let lo = all.reduce(first, simd_min), hi = all.reduce(first, simd_max), k = min((size.width - 8) / max(hi.x - lo.x, 0.01), (size.height - 8) / max(hi.y - lo.y, 0.01), part == .body ? 34 : 400), mid = (lo + hi) / 2
            func p(_ q: V2) -> CGPoint { CGPoint(x: size.width / 2 + (q.x - mid.x) * k, y: size.height / 2 + (q.y - mid.y) * k) }
            for l in lines { context.stroke(Path { $0.addLines(l.map(p)) }, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)) }
            if part == .body, let head = lines.first { let c = p((head[0] + head[1]) / 2); context.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 5, width: 8, height: 10)), with: .color(Theme.ink)) }
        }
        .accessibilityHidden(true)
    }
}

/// Handles to pull on, and the centre of mass over the points that carry the body.
struct FigureOverlay: View {
    let model: LabModel
    let pulled: PoseHandle?
    let frame: PlateFrame

    var body: some View {
        let c = Projector(model.spec.camera), handles = model.poseHandles, balance = model.showsBalance ? model.balance : nil, form = model.selectedForm
        Canvas { context, _ in
            func at(_ p: V3) -> CGPoint? { c.project(p).map(frame.view) }
            if let b = balance, let form {
                let colour = b.isBalanced ? Theme.ink : Theme.sanguine
                func ground(_ p: V2) -> CGPoint? { at(LabModel.floor(form, V3(p.x, 0.002, p.y))) }
                let outline = b.support.compactMap(ground)
                if outline.count > 2 {
                    let path = Path { $0.addLines(outline); $0.closeSubpath() }
                    context.fill(path, with: .color(colour.opacity(0.16)))
                    context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 1.4, dash: [5, 4]))
                }
                if let top = at(LabModel.floor(form, b.centre)), let foot = ground(V2(b.centre.x, b.centre.z)) {
                    context.stroke(Path { $0.move(to: top); $0.addLine(to: foot) }, with: .color(colour), style: StrokeStyle(lineWidth: 1.4, dash: [2, 3]))
                    for (p, r) in [(top, 5.0), (foot, 3.5)] { context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(colour)) }
                }
            }
            // Small on a small figure, so that the dots do not hide what they move.
            let places = handles.compactMap { at($0.place)?.y }, tall = (places.max() ?? 0) - (places.min() ?? 0), k = min(max(tall / 420, 0.55), 1)
            for h in handles where pulled == nil || pulled == h.handle || model.locked.contains(h.handle) {
                guard let p = at(h.place) else { continue }
                // Elbows and knees only steer, so they are smaller.
                let full = switch h.handle { case .elbow, .knee: 5.0; default: pulled == h.handle ? 11.0 : 8.0 }, r = full * k
                if model.locked.contains(h.handle) {
                    // A locked point is a dark square with a lock, so that it differs by more than its colour.
                    let q = max(9 * k, 7), square = Path(roundedRect: CGRect(x: p.x - q, y: p.y - q, width: 2 * q, height: 2 * q), cornerRadius: q * 0.35)
                    context.fill(square, with: .color(pulled == h.handle ? Theme.sanguine : Theme.ink))
                    context.stroke(square, with: .color(.white), lineWidth: 1.8)
                    context.draw(Text(Image(systemName: "lock.fill")).font(.system(size: q * 1.05, weight: .bold)).foregroundStyle(.white), at: p)
                    continue
                }
                let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                context.fill(dot, with: .color(Theme.sanguine.opacity(pulled == h.handle ? 0.9 : 0.55)))
                context.stroke(dot, with: .color(.white), lineWidth: 1.8)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The name of the part that was tapped.
struct PartCard: View {
    let title: String, path: String, note: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                if path != title { Text(path).font(.caption).foregroundStyle(Theme.quiet) }
                Text(note).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Close", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Theme.quiet).keyboardShortcut(.cancelAction)
        }
        .foregroundStyle(Theme.ink)
        .padding(14)
        .frame(maxWidth: 340)
        .background(Theme.paper, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(Theme.ink.opacity(0.2)) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}
