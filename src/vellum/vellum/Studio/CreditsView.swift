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

    private static let human = [
        Item(name: "Body model", work: "Anny", link: "https://github.com/naver/anny"),
        Item(name: "Mesh and shapes", work: "MakeHuman", link: "https://static.makehumancommunity.org"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Self.props) { p in
                        if let url = URL(string: p.link) { Link(destination: url) { LabeledContent(p.name, value: p.work) } }
                    }
                } header: { Text("Objects") } footer: { Text("Models from Poly Haven, released into the public domain under CC0 1.0. All other forms are made by Vellum itself.") }
                Section {
                    ForEach(Self.human) { p in if let url = URL(string: p.link) { Link(destination: url) { LabeledContent(p.name, value: p.work) } } }
                    NavigationLink("Apache License 2.0") { LicenseText(file: "Anny-LICENSE") }
                } header: { Text("Human body") } footer: {
                    Text("The adjustable body is made with Anny, copyright © 2025 NAVER Corp., under the Apache License 2.0, and changed for this app: the measurements are kept in a compact form, and joints, limits, regions, names and drawing forms are Vellum's own. The body mesh and its shapes come from MakeHuman and are in the public domain under CC0 1.0.")
                }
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

/// A licence in full, as it came with the work.
private struct LicenseText: View {
    let file: String
    @State private var text = ""

    var body: some View {
        ScrollView { Text(text).font(.footnote.monospaced()).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading) }
            .navigationTitle("Apache License 2.0")
            .task { text = Bundle.main.url(forResource: file, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "The text could not be read. It is at apache.org/licenses/LICENSE-2.0." }
    }
}
