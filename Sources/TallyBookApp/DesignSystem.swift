import SwiftUI
import FinanceCore

typealias Transaction = FinanceCore.Transaction
typealias Category = FinanceCore.Category

/// Tally Book's quiet, native visual vocabulary. Dynamic colors support both appearances.
enum TallyBookTheme {
    // Saddle Ledger: parchment, espresso, and turquoise; Midnight Ranch after dark.
    static let canvas = color(LedgerTheme.canvas)
    static let sidebar = Color(red: 41/255, green: 32/255, blue: 25/255)
    static let surface = color(LedgerTheme.surface)
    static let raised = color(LedgerTheme.raised)
    static let ink = color(LedgerTheme.ink)
    static let secondary = color(LedgerTheme.secondary)
    static let forest = color(LedgerTheme.forest)
    static let mint = color(LedgerTheme.mint)
    static let line = color(LedgerTheme.line)
    static let coral = color(LedgerTheme.coral)
    static let ochre = color(LedgerTheme.ochre)
    static let chart = color(LedgerTheme.chart)
    static let saddle = color(LedgerTheme.saddle)
    static let sidebarInk = Color(red: 235/255, green: 229/255, blue: 216/255)
    static let sidebarSecondary = Color(red: 193/255, green: 181/255, blue: 166/255)
    static let sidebarSurface = Color(red: 57/255, green: 46/255, blue: 37/255)
    static let sidebarLine = Color(red: 81/255, green: 66/255, blue: 53/255)
    static let sidebarSelection = Color(red: 57/255, green: 112/255, blue: 105/255)
    static func color(_ tone: LedgerTheme.Tone) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? tone.dark : tone.light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

/// The legend carries the names and values, even when the chart is omitted for net credits.
struct SpendingBar: View {
    struct Part {
        let amount: Decimal
        let color: Color
        var remaining = false
    }
    let parts: [Part]

    var body: some View {
        let total = parts.reduce(Decimal.zero) { $0 + $1.amount }
        let positive = parts.filter { $0.amount > 0 }
        if total > 0 && parts.allSatisfy({ $0.amount >= 0 }) {
            GeometryReader { box in
                let gap = min(2, box.size.width / CGFloat(positive.count * 2))
                let space = box.size.width - gap * CGFloat(positive.count - 1)
                HStack(spacing: gap) {
                    ForEach(positive.indices, id: \.self) { index in
                        let part = positive[index]
                        part.color
                            .overlay {
                                if part.remaining {
                                    Canvas { context, size in
                                        var hatch = Path()
                                        for x in stride(from: CGFloat.zero, to: size.width + size.height, by: 6) {
                                            hatch.move(to: CGPoint(x: x, y: 0))
                                            hatch.addLine(to: CGPoint(x: x - size.height, y: size.height))
                                        }
                                        context.stroke(hatch, with: .color(TallyBookTheme.secondary), lineWidth: 1.25)
                                    }
                                }
                            }
                            .frame(width: space * CGFloat(tallyNumber(part.amount / total)))
                    }
                }
                .background(TallyBookTheme.surface)
                .clipShape(Capsule())
            }
            .frame(height: 12)
            .accessibilityHidden(true)
        }
    }
}

struct CategoryDot: View {
    let color: Color
    var remaining = false

    var body: some View {
        Circle().fill(color)
            .overlay { if remaining { Circle().strokeBorder(TallyBookTheme.secondary, lineWidth: 1.5) } }
            .frame(width: 10, height: 10).accessibilityHidden(true)
    }
}

/// Compact comparison bars are always accompanied by a readable value.
struct LedgerTrack: View {
    let fraction: Double
    let color: Color
    var remainder = TallyBookTheme.raised

    var body: some View {
        GeometryReader { box in
            let width = box.size.width * CGFloat(min(1, max(0, fraction)))
            ZStack(alignment: .leading) {
                remainder
                color.frame(width: width)
            }.clipShape(Capsule())
        }.frame(height: 6).accessibilityHidden(true)
    }
}

struct TallyBookCard<Content: View>: View {
    var padding: CGFloat = 24
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(TallyBookTheme.line.opacity(0.7), lineWidth: 1))
    }
}

struct Eyebrow: View {
    let text: String
    var color: Color = TallyBookTheme.secondary
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.7).foregroundStyle(color)
    }
}

struct PageHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 30, weight: .medium, design: .serif))
                .tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(TallyBookTheme.secondary)
        }
    }
}

struct SectionHeading: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 19, weight: .semibold, design: .serif)).foregroundStyle(TallyBookTheme.ink).accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
        }
    }
}

struct Pill: View {
    let text: String
    var color: Color = TallyBookTheme.forest
    var icon: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 9, weight: .semibold)) }
            Text(text).font(.system(size: 10, weight: .medium))
        }.foregroundStyle(color).padding(.horizontal, 9).padding(.vertical, 5)
            .background(color.opacity(0.09), in: Capsule())
    }
}

struct TallyBookButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 15).padding(.vertical, 10)
            .foregroundStyle(prominent ? TallyBookTheme.canvas : TallyBookTheme.ink)
            .background(prominent ? TallyBookTheme.forest : TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(prominent ? Color.clear : TallyBookTheme.line, lineWidth: 1))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

/// The flat ranch brand remains crisp in the sidebar, independently of the leather icon.
struct TallyBookRanchBrand: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        p.move(to: point(0.12, 0.22)); p.addLine(to: point(0.12, 0.15))
        p.addLine(to: point(0.80, 0.15)); p.addLine(to: point(0.80, 0.22))
        p.move(to: point(0.43, 0.15)); p.addLine(to: point(0.43, 0.85))
        p.move(to: point(0.43, 0.39)); p.addLine(to: point(0.68, 0.39))
        p.addCurve(to: point(0.68, 0.61), control1: point(0.91, 0.39), control2: point(0.91, 0.61))
        p.addLine(to: point(0.43, 0.61))
        p.move(to: point(0.68, 0.61))
        p.addCurve(to: point(0.68, 0.85), control1: point(0.94, 0.61), control2: point(0.94, 0.85))
        p.addLine(to: point(0.37, 0.85))
        return p
    }
}
struct TallyBookBrandMark: View {
    var size: CGFloat = 40
    var body: some View {
        TallyBookRanchBrand().stroke(style: StrokeStyle(lineWidth: size * 0.095, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size).accessibilityLabel("Tally Book")
    }
}
struct TallyBookBookIcon: View {
    var size: CGFloat = 96
    static let artwork: NSImage = {
        let url = Bundle.main.url(forResource: "TallyBookBrand", withExtension: "png")
        return url.flatMap { NSImage(contentsOf: $0) } ?? NSImage()
    }()
    var body: some View {
        Image(nsImage: Self.artwork).resizable().interpolation(.high)
            .aspectRatio(contentMode: .fit).frame(width: size, height: size)
            .accessibilityLabel("Tally Book leather ledger")
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let detail: String
    var brandMark: Bool = false
    var action: String? = nil
    var perform: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 14) {
            if brandMark {
                TallyBookBookIcon(size: 96)
            } else {
                Image(systemName: icon).font(.system(size: 31, weight: .light)).foregroundStyle(TallyBookTheme.forest)
                    .frame(width: 74, height: 74).background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 23))
            }
            Text(title).font(.system(size: 23, weight: .semibold, design: .serif)).foregroundStyle(TallyBookTheme.ink)
            Text(detail).font(.system(size: 13)).foregroundStyle(TallyBookTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 370)
            if let action, let perform { Button(action, action: perform).buttonStyle(TallyBookButtonStyle(prominent: true)).padding(.top, 6) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

struct AmountText: View {
    let amount: Decimal
    var size: CGFloat = 14
    var weight: Font.Weight = .medium
    var currency: String = "USD"
    var body: some View { Text(tallyMoney(amount, currency: currency, decimals: amount == amount.rounded(scale: 0) ? 0 : 2)).font(.system(size: size, weight: weight)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).help(tallyMoney(amount, currency: currency, decimals: 2)) }
}

func tallyMoney(_ amount: Decimal, currency: String = "USD", decimals: Int = 0) -> String {
    let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = currency
    f.minimumFractionDigits = decimals; f.maximumFractionDigits = decimals
    return f.string(from: amount as NSDecimalNumber) ?? "—"
}
func tallyUnitPrice(_ amount: Decimal, currency: String = "USD") -> String {
    let formatter=NumberFormatter();formatter.numberStyle = .currency;formatter.currencyCode=currency
    formatter.minimumFractionDigits=2;formatter.maximumFractionDigits=18
    return formatter.string(from:amount as NSDecimalNumber) ?? "—"
}
let amountExample = "Use a decimal point and optional thousands separators, like 1,234.56."

func tallyDecimal(_ value: String) -> Decimal? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    // Check the original grouping before removing any separators. A misplaced comma
    // must never turn the fractional part of a payment into hundreds of dollars.
    let pattern = #"^(?:[+-]?\$?|\$[+-])(?:[0-9]+|[1-9][0-9]{0,2}(?:,[0-9]{3})+)(?:\.[0-9]{1,18})?$"#
    guard text.count <= 56, text.range(of: pattern, options: .regularExpression) != nil else { return nil }
    let number = text.filter { $0 != "," && $0 != "$" && $0 != "+" }
    guard number.filter(\.isNumber).count <= 38,
          let result = Decimal(string: number, locale: Locale(identifier: "en_US_POSIX")), !result.isNaN else { return nil }
    return result
}

func tallyNumber(_ amount: Decimal) -> Double { NSDecimalNumber(decimal: amount).doubleValue }
func tallyShortDate(_ value: String) -> String { BookDate.label(value, year: value.prefix(4) != FinanceDate.today.prefix(4)) }
func tallyMonthLabel(_ value: String) -> String { BookDate.monthLabel(value) }
func tallyToday() -> String { FinanceDate.today }
func tallyDate(_ value: String) -> Date { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.date(from: value) ?? Date() }

struct SheetHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 25, weight: .medium, design: .serif))
            .foregroundStyle(TallyBookTheme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

struct EditorFrame<Content: View>: View {
    let title: String
    var subtitle: String = ""
    var saveTitle: String = "Save changes"
    var canSave: Bool = true
    var guidance: String? = nil
    let cancel: () -> Void
    let save: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                SheetHeading(title: title)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
            }.padding(.horizontal, 24).padding(.vertical, 18)
            Divider().overlay(TallyBookTheme.line)
            ScrollView {
                content.padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(TallyBookTheme.line.opacity(0.75)))
                    .padding(16)
            }.frame(maxHeight: 500)
            Divider().overlay(TallyBookTheme.line)
            HStack {
                if let guidance {
                    Text(guidance).font(.callout).foregroundStyle(TallyBookTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(TallyBookButtonStyle()).keyboardShortcut(.cancelAction)
                Button(saveTitle, action: save).buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(!canSave).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }.frame(width: 560).background(TallyBookTheme.canvas)
    }
}

struct Field<Content: View>: View {
    @Namespace private var fieldLabel
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(TallyBookTheme.ink)
                .accessibilityLabeledPair(role: .label, id: title, in: fieldLabel)
            content.accessibilityLabeledPair(role: .content, id: title, in: fieldLabel)
                .textFieldStyle(.roundedBorder).font(.body)
                .controlSize(.large)
        }
    }
}
