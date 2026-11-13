import SwiftUI
import AppKit
import FinanceCore

/// A readable size for a request body.
func tallyBytes(_ count: Int) -> String {
    if count < 1024 { return "\(count) B" }
    let kb = Double(count) / 1024
    if kb < 1000 { return String(format: "%.1f KB", kb) }
    return String(format: "%.1f MB", kb / 1024)
}

/// Receipts are stored in UTC so they sort and travel correctly, but they are
/// read on this Mac, so they are shown in this Mac's clock. An evening request
/// should not appear under tomorrow's date.
func tallyLocalDay(_ stored: String) -> String {
    guard let date = FinanceDate.timestampDate(stored) else { return String(stored.prefix(10)) }
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
    return f.string(from: date)
}

func tallyLocalMoment(_ stored: String) -> String {
    guard let date = FinanceDate.timestampDate(stored) else {
        return stored.prefix(19).replacingOccurrences(of: "T", with: " ")
    }
    let f = DateFormatter(); f.dateFormat = "MMM d, h:mm a"; f.locale = Locale(identifier: "en_US_POSIX")
    return f.string(from: date)
}

/// The receipt book: every request Tally Book has sent off this Mac.
///
/// The point is not surveillance of the AI, it is that "nothing leaves this Mac
/// except what you see here" becomes something you can check.
struct EgressLedgerCard: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: EgressRecord?

    var body: some View {
        let summary = EgressLedger.summary(model.egress)
        TallyBookCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeading(title: "What left this Mac", subtitle: "A receipt for every request Tally Book sent")
                    Spacer()
                    Pill(text: destinationLabel(summary),
                         color: summary.destinations.count <= 1 ? TallyBookTheme.forest : TallyBookTheme.coral,
                         icon: "arrow.up.right")
                }
                HStack(spacing: 30) {
                    stat("Requests", "\(summary.requestCount)")
                    stat("Sent", tallyBytes(summary.bytes))
                    stat("Last", summary.lastDate.map { tallyShortDate(tallyLocalDay($0)) } ?? "—")
                    Spacer()
                }
                Text(model.egress.isEmpty
                     ? "Nothing has been sent yet. When you ask a question, the exact text Tally Book sends is recorded here."
                     : "Only loopback requests are possible: the single network path in Tally Book is the local AI app on this Mac. Each row keeps the request text and the answer until the oldest are pruned.")
                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                if !model.egress.isEmpty {
                    Divider()
                    ForEach(Array(model.egress.reversed().prefix(8))) { record in
                        row(record)
                    }
                    if model.egress.count > 8 {
                        Text("\(model.egress.count - 8) older receipts kept as summaries · full text is dropped past the newest \(EgressLedger.maximumBodies)")
                            .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                    }
                }
            }
        }
        .sheet(item: $selected) { EgressRecordDetail(record: $0) }
    }

    private func destinationLabel(_ summary: EgressLedger.Summary) -> String {
        switch summary.destinations.count {
        case 0: return "No requests"
        case 1: return "1 destination"
        default: return "\(summary.destinations.count) destinations"
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Eyebrow(text: label)
            Text(value).font(.system(size: 15, weight: .medium)).monospacedDigit()
        }
    }

    private func row(_ record: EgressRecord) -> some View {
        Button { selected = record } label: {
            HStack(spacing: 11) {
                Image(systemName: outcomeIcon(record))
                    .font(.system(size: 11)).foregroundStyle(outcomeColor(record))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.question.isEmpty ? "A request" : record.question)
                        .font(.system(size: 12)).lineLimit(1).foregroundStyle(TallyBookTheme.ink)
                    Text("\(record.provider) · \(record.model) · \(record.destination) · \(tallyBytes(record.requestBytes))")
                        .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if record.sensitiveNumbers > 0 {
                    Pill(text: "\(record.sensitiveNumbers) long number\(record.sensitiveNumbers == 1 ? "" : "s")", color: TallyBookTheme.coral, icon: "exclamationmark.triangle")
                }
                Text(tallyShortDate(tallyLocalDay(record.date))).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(TallyBookTheme.secondary)
            }
            .padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func outcomeIcon(_ record: EgressRecord) -> String {
        switch record.outcome {
        case "ok": return "paperplane"
        case "stopped": return "hand.raised"
        default: return "exclamationmark.triangle"
        }
    }

    private func outcomeColor(_ record: EgressRecord) -> Color {
        switch record.outcome {
        case "ok": return TallyBookTheme.forest
        case "stopped": return TallyBookTheme.secondary
        default: return TallyBookTheme.coral
        }
    }
}

/// One receipt in full: what left, and what came back.
struct EgressRecordDetail: View {
    let record: EgressRecord
    @Environment(\.dismiss) var dismiss
    @State private var showResponse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(record.question.isEmpty ? "A request" : record.question)
                    .font(.system(size: 20, weight: .medium)).foregroundStyle(TallyBookTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(tallyLocalMoment(record.date)) · \(record.provider) · \(record.model)")
                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }.padding(24)
            Divider().overlay(TallyBookTheme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 26) {
                        fact("Destination", record.destination)
                        fact("Sent", tallyBytes(record.requestBytes))
                        fact("Took", String(format: "%.1fs", record.seconds))
                        fact("Outcome", record.outcome)
                        fact("Long numbers", "\(record.sensitiveNumbers)")
                        Spacer()
                    }
                    if !record.detail.isEmpty {
                        sectionLabel("What went wrong")
                        Text(record.detail).font(.system(size: 11)).foregroundStyle(TallyBookTheme.coral)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    if record.bodyPruned {
                        Text("The text of this receipt was pruned once it aged past the newest \(EgressLedger.maximumBodies). The summary above is kept, so you can still see that the request happened, where it went, and how large it was.")
                            .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    } else {
                        sectionLabel("Exactly what Tally Book sent")
                        Text(record.request)
                            .font(.system(size: 10, design: .monospaced))
                            .lineSpacing(2).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(TallyBookTheme.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                        HStack {
                            sectionLabel("What came back")
                            Spacer()
                            Button(showResponse ? "Hide" : "Show") { showResponse.toggle() }
                                .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                        }
                        if showResponse {
                            Text(record.response.isEmpty ? "No text came back." : record.response)
                                .font(.system(size: 10, design: .monospaced))
                                .lineSpacing(2).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(TallyBookTheme.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }.padding(24)
            }
            Divider().overlay(TallyBookTheme.line)
            HStack {
                buttonRow
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(TallyBookButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }.padding(20)
        }
        .frame(width: 660, height: 580)
        .background(TallyBookTheme.canvas)
    }

    private var buttonRow: some View {
        HStack(spacing: 10) {
            if !record.request.isEmpty {
                Button("Copy request") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(record.request, forType: .string)
                }.buttonStyle(.plain).font(.system(size: 11, weight: .medium))
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Eyebrow(text: label)
            Text(value).font(.system(size: 11)).monospacedDigit()
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Eyebrow(text: text)
    }
}
