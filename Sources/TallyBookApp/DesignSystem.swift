import SwiftUI
import FinanceCore

typealias Transaction = FinanceCore.Transaction
typealias Category = FinanceCore.Category

/// Tally Book's quiet, native visual vocabulary. Dynamic colors support both appearances.
enum TallyBookTheme {
    static let canvas = adaptive(light: 0xF7F6F2, dark: 0x171B19)
    static let sidebar = adaptive(light: 0xEFEFE8, dark: 0x111613)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x202723)
    static let raised = adaptive(light: 0xF0F3EC, dark: 0x29332C)
    static let ink = adaptive(light: 0x20362D, dark: 0xE5EBE4)
    static let secondary = adaptive(light: 0x778078, dark: 0xA2AEA4)
    static let forest = adaptive(light: 0x274B3B, dark: 0xA3C9AA)
    static let mint = adaptive(light: 0xDCE9DB, dark: 0x304937)
    static let line = adaptive(light: 0xE1E5DC, dark: 0x354039)
    static let coral = adaptive(light: 0xB86F54, dark: 0xE3A286)
    static let ochre = adaptive(light: 0xB59458, dark: 0xD5BB82)
    static let chart = Color(red: 0.30, green: 0.48, blue: 0.36)
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
    static let palette: [Color] = [chart, .init(red: 0.60, green: 0.70, blue: 0.51), ochre, coral, .init(red: 0.58, green: 0.65, blue: 0.73), .init(red: 0.67, green: 0.59, blue: 0.68)]
}

struct TallyBookCard<Content: View>: View {
    var padding: CGFloat = 24
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(TallyBookTheme.line.opacity(0.7), lineWidth: 1))
    }
}

struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.7).foregroundStyle(TallyBookTheme.secondary)
    }
}

struct SectionHeading: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 19, weight: .semibold)).foregroundStyle(TallyBookTheme.ink)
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

/// Shared artwork for the sidebar and welcome screen.
struct TallyBookBrandMark: View {
    var size: CGFloat = 40
    static let artwork: NSImage = {
        let url = Bundle.main.url(forResource: "TallyBookBrand", withExtension: "png")
        return url.flatMap { NSImage(contentsOf: $0) } ?? NSImage()
    }()
    var body: some View {
        Image(nsImage: Self.artwork).resizable().interpolation(.high)
            .aspectRatio(contentMode: .fit).frame(width: size, height: size)
            .accessibilityLabel("Tally Book")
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
                TallyBookBrandMark(size: 96)
            } else {
                Image(systemName: icon).font(.system(size: 31, weight: .light)).foregroundStyle(TallyBookTheme.forest)
                    .frame(width: 74, height: 74).background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 23))
            }
            Text(title).font(.system(size: 23, weight: .semibold)).foregroundStyle(TallyBookTheme.ink)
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
    var body: some View { Text(tallyMoney(amount, currency: currency)).font(.system(size: size, weight: weight)).monospacedDigit() }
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
func tallyDecimal(_ value: String) -> Decimal? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "")
    guard text.count <= 40, text.range(of: #"^-?\d+(\.\d{0,18})?$"#, options: .regularExpression) != nil,
          let result = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), !result.isNaN else { return nil }
    return result
}
func tallyNumber(_ amount: Decimal) -> Double { NSDecimalNumber(decimal: amount).doubleValue }
func tallyShortDate(_ value: String) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
    guard let date = f.date(from: value) else { return value }; f.dateFormat = "MMM d"; return f.string(from: date)
}
func tallyMonthLabel(_ value: String) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM"
    guard let date = f.date(from: String(value.prefix(7))) else { return value }; f.dateFormat = "MMMM yyyy"; return f.string(from: date)
}
func tallyToday() -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: Date()) }
func tallyDate(_ value: String) -> Date { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.date(from: value) ?? Date() }
func tallyISODate(_ value: Date) -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: value) }

struct EditorFrame<Content: View>: View {
    let title: String
    var subtitle: String = ""
    var saveTitle: String = "Save changes"
    var canSave: Bool = true
    let cancel: () -> Void
    let save: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 25, weight: .semibold)).foregroundStyle(TallyBookTheme.ink)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
            }.padding(28)
            Divider().overlay(TallyBookTheme.line)
            ScrollView { content.padding(28) }.frame(maxHeight: 510)
            Divider().overlay(TallyBookTheme.line)
            HStack {
                Text("Saved only on this Mac").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(TallyBookButtonStyle()).keyboardShortcut(.cancelAction)
                Button(saveTitle, action: save).buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(!canSave).keyboardShortcut(.defaultAction)
            }.padding(20)
        }.frame(width: 560).background(TallyBookTheme.canvas)
    }
}

struct Field<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(TallyBookTheme.secondary)
            content.textFieldStyle(.roundedBorder).font(.system(size: 13))
        }
    }
}
