import SwiftUI

/// Colours taken from drawing materials: warm paper, graphite, and the three chalks.
enum Theme {
    static let paper = Color("Paper")
    static let ink = Color("Ink")
    /// A sheet lying on the paper-coloured background.
    static let card = Color("Ink").opacity(0.035)
    static let sanguine = Color("Sanguine")
    static let ochre = Color("Ochre")
    static let bluePencil = Color("BluePencil")

    /// The colour of a form's X, Y and Z edges, used the same way everywhere.
    static func axis(_ i: Int) -> Color { [sanguine, ochre, bluePencil][i] }
}

extension Font {
    static let studioTitle = Font.system(.largeTitle, design: .serif, weight: .semibold)
    static let studioSection = Font.system(.title2, design: .serif, weight: .semibold)
    static let cardTitle = Font.system(.title3, design: .serif, weight: .semibold)
}

/// A labelled slider with its value, used in every panel.
struct ValueSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: String
    /// Equal steps on the slider multiply the value, as for focal length and light.
    var isLogarithmic = false
    var onEditing: (Bool) -> Void = { _ in }

    private var position: Binding<Double> {
        guard isLogarithmic else { return $value }
        return Binding { log(max(value, range.lowerBound)) } set: { value = exp($0) }
    }
    private var bounds: ClosedRange<Double> { isLogarithmic ? log(range.lowerBound)...log(range.upperBound) : range }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(text).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.subheadline)
            Slider(value: position, in: bounds, onEditingChanged: onEditing) { Text(title) }
                .labelsHidden()
                .accessibilityValue(text)
        }
    }
}
