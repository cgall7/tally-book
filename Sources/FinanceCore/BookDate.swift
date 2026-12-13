import Foundation

/// Ledger days are civil dates. Only "today" comes from the local clock.
/// All navigation, parsing and formatting use the same Gregorian day as FinanceCore.
public enum BookDate {
    public static let supported = "1900-01-01"..."2200-12-31"
    public static let calendar = FinanceDate.calendar

    private static func format(_ date: Date, _ style: Date.FormatStyle) -> String {
        var style = style
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    public static func label(_ day: String, year: Bool = true, locale: Locale = .current) -> String {
        guard let date = FinanceDate.date(day) else { return day }
        let style = Date.FormatStyle().locale(locale).month(.abbreviated).day()
        return format(date, year ? style.year() : style)
    }

    public static func spoken(_ day: String) -> String {
        guard let date = FinanceDate.date(day) else { return day }
        return format(date, .dateTime.weekday(.wide).month(.wide).day().year())
    }

    public static func monthLabel(_ month: String, short: Bool = false, locale: Locale = .current) -> String {
        guard let date = FinanceDate.date(String(month.prefix(7)) + "-01") else { return month }
        return format(date, .dateTime.locale(locale).month(short ? .abbreviated : .wide).year())
    }

    public static func rangeLabel(_ start: String, _ end: String, locale: Locale = .current) -> String {
        guard start != end else { return label(start, locale: locale) }
        guard let first = FinanceDate.date(start), let last = FinanceDate.date(end), first <= last else {
            return label(start) + " – " + label(end)
        }
        var style = Date.IntervalFormatStyle().locale(locale).month(.abbreviated).day().year()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return (first..<last).formatted(style)
    }

    public static func adding(_ n: Int, _ component: Calendar.Component = .day, to day: String) -> String {
        guard let date = FinanceDate.date(day), let moved = calendar.date(byAdding: component, value: n, to: date) else { return day }
        return FinanceDate.string(moved)
    }

    public static func distance(_ first: String, to last: String) -> Int {
        guard let a = FinanceDate.date(first), let b = FinanceDate.date(last) else { return 0 }
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    public static func monthStart(_ day: String) -> String { FinanceDate.month(day) + "-01" }

    public static func month(_ month: String, shiftedBy count: Int) -> String {
        FinanceDate.month(adding(count, .month, to: monthStart(month)))
    }

    /// Parse only deliberate date forms. An invalid import must never turn into today.
    public static func parse(_ input: String, monthOnly: Bool, currentYear: Int, locale: Locale = .current) -> String? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.count <= 60 else { return nil }
        // Some locales render units or extra words, for example 2028年2月29日.
        // A strict round trip allows the displayed label without accepting a
        // formatter's guesses about malformed input or a missing year.
        if raw.contains(where: { $0.isLetter || !$0.isASCII }) {
            var style = Date.FormatStyle().locale(locale).year()
            style = monthOnly ? style.month(.wide) : style.month(.abbreviated).day()
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            if let exact = try? style.parse(raw),
               raw.compare(exact.formatted(style), options: .caseInsensitive, locale: locale) == .orderedSame {
                let result = FinanceDate.string(exact)
                return monthOnly ? FinanceDate.month(result) : result
            }
        }
        let words = raw.split { $0.isWhitespace || $0 == "," || $0 == "/" || $0 == "-" || $0 == "." }
        guard words.count == (monthOnly ? 2 : 3) || (!monthOnly && words.count == 2),
              raw.first?.isNumber == true || raw.first?.isLetter == true,
              raw.last?.isNumber == true || raw.last?.isLetter == true,
              !raw.contains(where: { $0.isNewline }),
              raw.range(of: #"[-/.,]\s*[-/.,]"#, options: .regularExpression) == nil else { return nil }
        guard words.allSatisfy({ $0.allSatisfy { $0.isLetter || $0.isNumber } }) else { return nil }
        let yearFirst = words[0].count == 4 && Int(words[0]) != nil
        let explicitYear = monthOnly || words.count == 3
        let yearPart = yearFirst ? words[0] : words[words.count - 1]
        guard !yearFirst || explicitYear,
              !explicitYear || yearPart.count == 4,
              let year = explicitYear ? Int(yearPart) : Optional(currentYear),
              (1...9999).contains(year) else { return nil }

        let parts = explicitYear ? (yearFirst ? Array(words.dropFirst()) : Array(words.dropLast())) : words
        func monthNumber(_ part: Substring) -> Int? {
            if let number = Int(part) { return part.count <= 2 ? number : nil }
            var cal = calendar
            cal.locale = locale
            let name = String(part).lowercased(with: locale)
            for names in [cal.monthSymbols, cal.shortMonthSymbols, cal.standaloneMonthSymbols, cal.shortStandaloneMonthSymbols] {
                if let i = names.firstIndex(where: { $0.lowercased(with: locale).trimmingCharacters(in: .punctuationCharacters) == name }) { return i + 1 }
            }
            return nil
        }

        let month: Int?
        let day: Int?
        if monthOnly {
            month = monthNumber(parts[0])
            day = 1
        } else {
            let pattern = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "M/d"
            let dayFirst = parts[1].contains(where: \.isLetter) ||
                (!yearFirst && Int(parts[0]) != nil && pattern.first(where: { $0 == "M" || $0 == "d" }) == "d")
            let dayPart = dayFirst ? parts[0] : parts[1]
            month = monthNumber(dayFirst ? parts[1] : parts[0])
            day = dayPart.count <= 2 ? Int(dayPart) : nil
        }
        guard let m = month, let d = day else { return nil }
        let key = String(format: "%04d-%02d-%02d", year, m, d)
        guard FinanceDate.date(key) != nil else { return nil }
        return monthOnly ? FinanceDate.month(key) : key
    }
}
