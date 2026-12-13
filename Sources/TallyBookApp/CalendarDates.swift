import Foundation
import FinanceCore

enum DateUse: Equatable {
    case everyday, recorded, purchase, goal, statementEnd, statementStart(String), month

    func shortcuts(today: String) -> [(title: String, key: String)] {
        let first = BookDate.monthStart(today)
        let yesterday = BookDate.adding(-1, to: today)
        let tomorrow = BookDate.adding(1, to: today)
        let lastDay = BookDate.adding(-1, to: first)
        switch self {
        case .everyday: return [("Today", today), ("Yesterday", yesterday), ("Tomorrow", tomorrow)]
        case .recorded: return [("Today", today), ("Yesterday", yesterday), ("Month start", first)]
        case .purchase: return [("Today", today), ("Tomorrow", tomorrow), ("In a week", BookDate.adding(7, to: today))]
        case .goal:
            return [1, 3, 5].map { ("In \($0) " + ($0 == 1 ? "year" : "years"), BookDate.adding($0, .year, to: today)) }
        case .statementEnd: return [("Today", today), ("Yesterday", yesterday), ("Last month end", lastDay)]
        case .statementStart(let end):
            return [("Month start", BookDate.monthStart(end)), ("Prior month", BookDate.adding(-1, .month, to: BookDate.monthStart(end))),
                    ("30 days", BookDate.adding(-29, to: end))]
        case .month:
            return [("This month", FinanceDate.month(today)), ("Last month", FinanceDate.month(lastDay))]
        }
    }
}

enum FilterPeriod: String, CaseIterable {
    case all = "All dates", current = "Month to date", previous = "Last month", thirty = "Last 30 days", year = "Year to date"

    func limits(today: String) -> (start: String, end: String) {
        let first = BookDate.monthStart(today)
        switch self {
        case .all: return ("", "")
        case .current: return (first, today)
        case .previous:
            return (BookDate.adding(-1, .month, to: first), BookDate.adding(-1, to: first))
        case .thirty: return (BookDate.adding(-29, to: today), today)
        case .year: return (String(today.prefix(4)) + "-01-01", today)
        }
    }
}

/// A popover owns its cursor. Browsing never mutates the enclosing form.
struct CalendarPage {
    enum Level { case days, months, years }
    let monthOnly: Bool
    let bounds: ClosedRange<String>
    private(set) var cursor: String
    private(set) var level: Level
    private var preferredDay: String

    init(value: String, monthOnly: Bool, bounds: ClosedRange<String>, anchor: String) {
        self.monthOnly = monthOnly
        self.bounds = bounds
        let initial = monthOnly ? value + "-01" : value
        let day = FinanceDate.date(initial) != nil ? initial : anchor
        cursor = min(max(day, bounds.lowerBound), bounds.upperBound)
        preferredDay = String(cursor.suffix(2))
        level = monthOnly ? .months : .days
    }

    var month: String { FinanceDate.month(cursor) }
    var year: Int { Int(cursor.prefix(4)) ?? 2000 }
    var decade: Int { year / 10 * 10 }
    var columns: Int { level == .days ? 7 : 3 }
    var rows: Int { level == .days ? 6 : 4 }
    var unit: Calendar.Component {
        switch level { case .days: .day; case .months: .month; case .years: .year }
    }
    var pageLength: String {
        switch level { case .days: "month"; case .months: "year"; case .years: "decade" }
    }
    var displayTitle: String {
        switch level {
        case .days: BookDate.monthLabel(month)
        case .months: String(year)
        case .years: "\(decade) – \(decade + 9)"
        }
    }

    func keys(firstWeekday: Int) -> [String] {
        switch level {
        case .days:
            let start = BookDate.monthStart(cursor)
            guard let first = FinanceDate.date(start) else { return [] }
            let skip = (BookDate.calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
            return (0..<42).map { BookDate.adding($0 - skip, to: start) }
        case .months:
            return (1...12).map { String(format: "%04d-%02d", year, $0) }
        case .years:
            return ((decade - 1)...(decade + 10)).map { String($0) }
        }
    }

    func includes(_ key: String) -> Bool {
        let count = key.count
        return key >= String(bounds.lowerBound.prefix(count)) && key <= String(bounds.upperBound.prefix(count))
    }

    mutating func zoomOut() {
        switch level { case .days: level = .months; case .months: level = .years; case .years: level = .months }
    }

    /// Keep a 29th, 30th or 31st as the cursor when paging over a shorter
    /// month. Browsing from March to February and back should be reversible.
    private func preferredDate(in month: String) -> String {
        let key = month + "-" + preferredDay
        return FinanceDate.date(key) == nil ? FinanceDate.endOfMonth(month) : key
    }

    func adjacent(_ direction: Int) -> String? {
        let next: String
        switch level {
        case .days: next = BookDate.adding(direction, .month, to: cursor)
        case .months: next = BookDate.adding(direction, .year, to: cursor)
        case .years: next = BookDate.adding(direction * 10, .year, to: cursor)
        }
        let clamped = min(max(preferredDate(in: FinanceDate.month(next)), bounds.lowerBound), bounds.upperBound)
        if level == .days && FinanceDate.month(clamped) == month { return nil }
        if level == .months && clamped.prefix(4) == cursor.prefix(4) { return nil }
        if level == .years && clamped.prefix(3) == cursor.prefix(3) { return nil }
        return clamped
    }

    mutating func turn(_ direction: Int) {
        if let next = adjacent(direction) { cursor = next }
    }

    mutating func move(_ offset: Int) {
        let step = BookDate.adding(offset, unit, to: cursor)
        let candidate = level == .days ? step : preferredDate(in: FinanceDate.month(step))
        cursor = min(max(candidate, bounds.lowerBound), bounds.upperBound)
        if level == .days { preferredDay = String(cursor.suffix(2)) }
    }

    var highlighted: String {
        switch level { case .days: cursor; case .months: month; case .years: String(year) }
    }

    /// Higher-level clicks are navigation until a day (or requested month) is selected.
    mutating func choose(_ key: String) -> String? {
        guard includes(key) else { return nil }
        switch level {
        case .days: return FinanceDate.date(key) == nil ? nil : key
        case .months:
            guard FinanceDate.date(key + "-01") != nil else { return nil }
            if monthOnly { return key }
            cursor = min(max(preferredDate(in: key), bounds.lowerBound), bounds.upperBound)
            level = .days
        case .years:
            guard key.count == 4, Int(key) != nil else { return nil }
            let target = key + "-" + month.suffix(2)
            cursor = min(max(preferredDate(in: target), bounds.lowerBound), bounds.upperBound)
            level = .months
        }
        return nil
    }
}
