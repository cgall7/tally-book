import SwiftUI
import FinanceCore

struct MappingEditor: View {
    @EnvironmentObject var session: MobileSession
    @State var mapping: CSVMapping
    var body: some View {
        Section("CSV mapping") {
            LabeledContent("Date column") { TextField("Column", text: $mapping.date) }
            LabeledContent("Description column") { TextField("Column", text: $mapping.merchant) }
            LabeledContent("Amount column") { TextField("Column", text: Binding(get: { mapping.amount ?? "" }, set: { mapping.amount = $0.isEmpty ? nil : $0 })) }
            LabeledContent("Date format") { TextField("Format", text: $mapping.dateFormat) }
            Toggle("Invert amount sign", isOn: $mapping.invertSign)
            Button("Apply mapping and review") { session.remap(mapping) }
        }
    }
}
