import Interaction
import Geometry
import SceneCore
import SwiftUI
import simd

/// Lamps, the sun and the light around them.
struct LightPanel: View {
    @Bindable var model: LabModel
    /// The dome takes a lot of room, so it sits beside the sliders where the panel is short.
    var isCompact = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private func editing(_ on: Bool) { on ? model.beginEditing() : model.endEditing() }

    private func change(_ body: (inout LightSpec) -> Void) {
        guard let id = model.selectedLight else { return }
        model.edit { s in if var l = s[light: id] { body(&l); s[light: id] = l } }
    }

    var body: some View {
        let isDay = model.spec.hasDaylight
        VStack(alignment: .leading, spacing: 12) {
            Picker("Light", selection: Binding { isDay } set: { model.setDaylight($0) }) {
                Label("Lamps", systemImage: "lightbulb").tag(false)
                Label("Daylight", systemImage: "sun.max").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if !isDay { lampRow }
            if let light = model.light {
                let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                row {
                    DomePad(model: model, light: light).frame(width: isCompact ? 108 : 124, height: isCompact ? 108 : 124).demoPlace("pad")
                    VStack(spacing: 8) {
                        switch light.kind {
                        case .lamp(let p, let r, let lumens): lamp(light, p, r, lumens)
                        case .sun(let time, let diameter, let lux): sun(light, time, diameter, lux)
                        }
                    }
                }
                .disabled(!light.isOn)
                kelvin(light)
            }
            ValueSlider(title: "Light from all around", value: Binding { model.spec.environment.ambientLux } set: { v in model.edit { $0.environment.ambientLux = v } },
                        range: isDay ? 500...30_000 : 0.5...150, text: lux(model.spec.environment.ambientLux), isLogarithmic: true, onEditing: editing)
        }
        .controlSize(.small)
    }

    private func lux(_ v: Double) -> String { v < 10 ? "\(v.formatted(.number.precision(.fractionLength(1)))) lx" : "\(v.formatted(.number.precision(.significantDigits(2)))) lx" }

    private var lampRow: some View {
        HStack(spacing: 8) {
            ForEach(model.spec.lights.filter { if case .lamp = $0.kind { true } else { false } }) { l in
                Button { model.selectedLight = l.id } label: {
                    Label(l.name, systemImage: l.isOn ? "lightbulb.fill" : "lightbulb.slash").fontWeight(l.id == model.selectedLight ? .semibold : .regular)
                }
                .tint(l.id == model.selectedLight ? Theme.sanguine : .secondary)
                .accessibilityAddTraits(l.id == model.selectedLight ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Group {
                if let l = model.light {
                    Button(l.isOn ? "Switch off" : "Switch on", systemImage: "power") { change { $0.isOn.toggle() } }
                    Button("Remove lamp", systemImage: "trash", role: .destructive) { model.deleteLight() }
                }
                Button("Add a lamp", systemImage: "plus") { model.addLamp() }.disabled(model.spec.lights.count > 3)
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder private func lamp(_ light: LightSpec, _ p: V3, _ r: Double, _ lumens: Double) -> some View {
        let target = model.spec.camera.target
        ValueSlider(title: "Brightness", value: Binding { lumens } set: { v in change { $0.kind = .lamp(position: p, radius: r, lumens: v) } },
                    range: 50...20_000, text: "\(Int(lumens)) lm", isLogarithmic: true, onEditing: editing)
        ValueSlider(title: "Size", value: Binding { r } set: { v in change { $0.kind = .lamp(position: p, radius: v, lumens: lumens) } },
                    range: 0.01...0.8, text: "\((r * 200).formatted(.number.precision(.fractionLength(0)))) cm", isLogarithmic: true, onEditing: editing)
        ValueSlider(title: "Distance", value: Binding { distance(p, target) } set: { v in change { $0.kind = .lamp(position: target + normalize(p - target) * v, radius: r, lumens: lumens) } },
                    range: 0.8...12, text: "\(distance(p, target).formatted(.number.precision(.fractionLength(1)))) m", isLogarithmic: true, onEditing: editing)
    }

    @ViewBuilder private func sun(_ light: LightSpec, _ time: SunTime, _ diameter: Double, _ strength: Double) -> some View {
        let id = light.id
        ValueSlider(title: "Time", value: Binding { time.hour } set: { v in model.edit { s in var t = time; t.hour = v; s.setSun(t, id: id) } },
                    range: 3...21, text: "\(Int(time.hour)):\(String(format: "%02d", Int(time.hour * 60) % 60))", onEditing: editing)
        Picker("Season", selection: Binding { time.dayOfYear } set: { v in model.edit { s in var t = time; t.dayOfYear = v; s.setSun(t, id: id) } }) {
            Text("Winter").tag(355)
            Text("Spring").tag(81)
            Text("Summer").tag(172)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        ValueSlider(title: "Brightness", value: Binding { strength } set: { v in change { $0.kind = .sun(time: time, angularDiameter: diameter, lux: v) } },
                    range: 100...130_000, text: time.altitudeDegrees > 0 ? lux(strength) : "Sun is down", isLogarithmic: true, onEditing: editing)
        ValueSlider(title: "Haze", value: Binding { diameter } set: { v in change { $0.kind = .sun(time: time, angularDiameter: v, lux: strength) } },
                    range: 0.53...25, text: "\(diameter.formatted(.number.precision(.fractionLength(1))))°", isLogarithmic: true, onEditing: editing)
    }

    private func kelvin(_ light: LightSpec) -> some View {
        ValueSlider(title: "Colour", value: Binding { light.kelvin } set: { v in change { $0.kelvin = v } }, range: 1800...12_000,
                    text: "\(Int((light.kelvin / 50).rounded()) * 50) K, \(light.kelvin < 3500 ? "warm" : light.kelvin < 5800 ? "neutral" : "cool")", isLogarithmic: true, onEditing: editing)
    }
}

/// The sky seen from above. Drag the light over it: overhead in the middle, the horizon at the rim, your own side at the bottom.
struct DomePad: View {
    let model: LabModel
    let light: LightSpec

    private var place: V2 {
        let c = model.spec.camera
        return switch light.kind {
        case .lamp(let p, _, _): LightDome.pad(p - c.target, c)
        case .sun(let t, _, _): LightDome.pad(simd_max(t.direction, V3(-1, 0, -1)), c)
        }
    }

    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) / 2, middle = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let at: (V2) -> CGPoint = { CGPoint(x: middle.x + $0.x * r, y: middle.y + $0.y * r) }
            Canvas { context, _ in
                let disc = Path(ellipseIn: CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r))
                context.fill(disc, with: .color(Theme.ink.opacity(0.08)))
                context.stroke(disc, with: .color(Theme.ink.opacity(0.4)), lineWidth: 1)
                for k in [1.0 / 3, 2.0 / 3] {
                    context.stroke(Path(ellipseIn: CGRect(x: middle.x - r * k, y: middle.y - r * k, width: 2 * r * k, height: 2 * r * k)), with: .color(Theme.ink.opacity(0.18)), lineWidth: 0.8)
                }
                if case .sun(let t, _, _) = light.kind {
                    context.stroke(Path { $0.addLines(LightDome.path(t, model.spec.camera).map { at($0.pad) }) }, with: .color(Theme.ochre), lineWidth: 2)
                }
                // The scene in the middle and the viewer below it.
                context.draw(Text(Image(systemName: "cube")).font(.system(size: 13)).foregroundStyle(Theme.ink.opacity(0.6)), at: middle)
                context.draw(Text(Image(systemName: "eye")).font(.system(size: 11)).foregroundStyle(Theme.ink.opacity(0.6)), at: CGPoint(x: middle.x, y: middle.y + r * 0.86))
                let p = at(place), dot = Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
                context.fill(dot, with: .color(Theme.ochre))
                context.stroke(dot, with: .color(.white), lineWidth: 2)
            }
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    model.beginEditing()
                    model.moveLight(to: V2((v.location.x - middle.x) / r, (v.location.y - middle.y) / r))
                }
                .onEnded { _ in model.endEditing() })
        }
        .accessibilityElement()
        .accessibilityLabel("Light position")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { d in
            // Walk the light around the scene at the same height.
            let a = (d == .increment ? 15.0 : -15).radians, p = place
            model.moveLight(to: V2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a)))
        }
    }

    private var spoken: String {
        let p = place, side = abs(p.x) < 0.2 ? "" : p.x < 0 ? "left, " : "right, "
        return side + (p.y < 0 ? "behind the scene, " : "on your side, ") + "\(Int((1 - length(p)) * 90)) degrees high"
    }
}

/// Swatches for the selected form, or for the ground when nothing is selected.
struct MaterialRow: View {
    let model: LabModel

    var body: some View {
        let current = model.selectedForm?.material ?? model.spec.environment.ground
        VStack(alignment: .leading, spacing: 6) {
            Text(model.selectedForm == nil ? "Ground: \(current.name)" : "Material: \(current.name)").font(.subheadline)
            Swatches(materials: MaterialSpec.presets, current: current) { model.setMaterial($0) }
        }
    }
}

/// Materials to pick from, as small discs.
struct Swatches: View {
    let materials: [MaterialSpec], current: MaterialSpec
    let pick: (MaterialSpec) -> Void
    static func colour(_ m: MaterialSpec) -> Color { Color(.sRGBLinear, red: m.albedo.x, green: m.albedo.y, blue: m.albedo.z) }

    var body: some View {
        HStack(spacing: 7) {
            ForEach(materials, id: \.name) { m in
                Button { pick(m) } label: {
                    Circle().fill(Self.colour(m))
                        .overlay { if m.gloss > 0 { Circle().fill(.white).frame(width: 8, height: 6).blur(radius: 1).offset(x: -5, y: -7) } }
                        .overlay { Circle().stroke(m.name == current.name ? Theme.sanguine : Theme.ink.opacity(0.3), lineWidth: m.name == current.name ? 3 : 1) }
                        .frame(width: 29, height: 29)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(m.name)
                .accessibilityAddTraits(m.name == current.name ? .isSelected : [])
                .help(m.name)
            }
        }
    }
}
