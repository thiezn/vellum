import StageEngine
import SwiftUI

/// A switch that reads as on or off without its colour: filled with a check mark, or an empty outline.
struct OnOffStyle: ToggleStyle {
    /// Icon over a small title, for a row with little room.
    var isCompact = false

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            Group {
                if isCompact {
                    VStack(spacing: 3) {
                        configuration.label.labelStyle(.iconOnly).frame(height: 18)
                        configuration.label.labelStyle(.titleOnly).font(.system(size: 10)).lineLimit(1).fixedSize()
                    }
                    .frame(minWidth: 40)
                    .padding(.horizontal, 4)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").imageScale(.medium)
                        configuration.label.labelStyle(.titleOnly)
                    }
                    .padding(.horizontal, 12)
                }
            }
            .fontWeight(isOn ? .semibold : .regular)
            .padding(.vertical, 7)
            .foregroundStyle(isOn ? Theme.paper : Theme.ink)
            .background(isOn ? Theme.ink : Theme.paper.opacity(0.7), in: shape)
            .overlay { shape.stroke(Theme.ink.opacity(isOn ? 0 : 0.35)) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: isCompact ? 12 : 18) }
}

extension ToggleStyle where Self == OnOffStyle {
    static var onOff: OnOffStyle { OnOffStyle() }
}

/// Chooses the drawing tool and the way of hatching. Dark text on paper, so that it can be read on glass and over a picture.
struct MarksMenu: View {
    @Binding var medium: Medium
    @Binding var hatch: HatchStyle
    /// Whether tone is drawn at all, or its hatching has no meaning.
    var showsHatch = true

    var body: some View {
        HStack(spacing: 8) {
            chip(medium.name, "pencil.tip") { Picker("Medium", selection: $medium) { ForEach(Medium.all) { Text($0.name).tag($0) } } }
                .accessibilityLabel("Medium").accessibilityValue(medium.name)
            if showsHatch {
                chip(hatch.title, hatch.symbol) { Picker("Hatching", selection: $hatch) { ForEach(HatchStyle.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } } }
                    .accessibilityLabel("Hatching").accessibilityValue(hatch.title)
                    .help(hatch.effect)
            }
        }
    }

    private func chip(_ title: String, _ symbol: String, @ViewBuilder _ choices: () -> some View) -> some View {
        Menu { choices().pickerStyle(.inline) } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).opacity(0.6)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.paper, in: .capsule)
            .overlay { Capsule().stroke(Theme.ink.opacity(0.3)) }
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// The chosen tool and hatching, the same everywhere in the app and kept for the next time.
@propertyWrapper struct ChosenMarks: DynamicProperty {
    @AppStorage("medium") private var medium = Medium.pencil.id
    @AppStorage("hatch") private var hatch = HatchStyle.form.rawValue

    @MainActor struct Values {
        var medium: Medium
        var hatch: HatchStyle
    }
    @MainActor var wrappedValue: Values {
        get { Values(medium: .named(medium), hatch: HatchStyle(rawValue: hatch) ?? .form) }
        nonmutating set { medium = newValue.medium.id; hatch = newValue.hatch.rawValue }
    }
    @MainActor var projectedValue: Binding<Values> { Binding { wrappedValue } set: { wrappedValue = $0 } }
}
