import SwiftUI

/// Where the objects in the app come from.
struct CreditsView: View {
    @Environment(\.dismiss) private var dismiss
    private struct Item: Identifiable { let name: String, work: String, link: String; var id: String { link } }
    private static let props = [
        Item(name: "Chair", work: "Painted Wooden Chair 01", link: "https://polyhaven.com/a/painted_wooden_chair_01"),
        Item(name: "Jug", work: "Jug 01", link: "https://polyhaven.com/a/jug_01"),
        Item(name: "Vase", work: "Ceramic Vase 01", link: "https://polyhaven.com/a/ceramic_vase_01"),
        Item(name: "Alarm clock", work: "Alarm Clock 01", link: "https://polyhaven.com/a/alarm_clock_01"),
        Item(name: "Books", work: "Decorative Book Set 01", link: "https://polyhaven.com/a/decorative_book_set_01"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Self.props) { p in
                        if let url = URL(string: p.link) { Link(destination: url) { LabeledContent(p.name, value: p.work) } }
                    }
                } header: { Text("Objects") } footer: { Text("Models from Poly Haven, released into the public domain under CC0 1.0. All other forms are made by Vellum itself.") }
            }
            .formStyle(.grouped)
            .navigationTitle("Credits")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 440, height: 380)
        #endif
    }
}
