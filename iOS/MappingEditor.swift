import SwiftUI
import FinanceCore

struct MappingEditor: View {
    @EnvironmentObject var session: MobileSession
    @State var mapping: CSVMapping
    @State private var customDateFormat = false
    private let formats = ["MM/dd/yyyy", "dd/MM/yyyy", "yyyy-MM-dd"]
    var body: some View {
        Section("CSV mapping") {
            LabeledContent("Date column") { TextField("Column", text: $mapping.date) }
            LabeledContent("Description column") { TextField("Column", text: $mapping.merchant) }
            LabeledContent("Amount column") { TextField("Column", text: Binding(get: { mapping.amount ?? "" }, set: { mapping.amount = $0.isEmpty ? nil : $0 })) }
            Picker("Date order", selection: Binding(get: {
                customDateFormat || !formats.contains(mapping.dateFormat) ? "custom" : mapping.dateFormat
            }, set: { format in
                customDateFormat = format == "custom"
                if !customDateFormat { mapping.dateFormat = format }
            })) {
                Text("Month first · 12/31/2026").tag("MM/dd/yyyy")
                Text("Day first · 31/12/2026").tag("dd/MM/yyyy")
                Text("Year first · 2026-12-31").tag("yyyy-MM-dd")
                Text("Custom").tag("custom")
            }
            if customDateFormat || !formats.contains(mapping.dateFormat) {
                LabeledContent("Custom format") {
                    TextField("Date format", text: $mapping.dateFormat)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            Toggle("Invert amount sign", isOn: $mapping.invertSign)
            Button("Apply mapping and review") { session.remap(mapping) }
        }
    }
}
