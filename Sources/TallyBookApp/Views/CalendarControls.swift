import SwiftUI
import FinanceCore

/// Optional context from the same movements used in the purchase projection.
struct CalendarMark {
    let moneyIn: Bool
    let moneyOut: Bool
    let detail: String
}

/// One selection control for civil dates and months. The value stays in the
/// ledger's canonical format, including an empty value for an open filter.
struct TallyDateField: View {
    let title: String
    @Binding var value: String
    var use: DateUse = .everyday
    var bounds = BookDate.supported
    var otherEnd: String? = nil
    var clearable = false
    var placeholder = "Choose date"
    var marks: () -> [String: CalendarMark] = { [:] }
    @State private var open = false

    private var display: String {
        if value.isEmpty { return clearable ? "Any date" : placeholder }
        guard FinanceDate.date(use == .month ? value + "-01" : value) != nil else { return "Check date" }
        if use == .month { return BookDate.monthLabel(value) }
        if value == FinanceDate.today { return "Today · " + BookDate.label(value, year: false) }
        return BookDate.label(value)
    }

    var body: some View {
        HStack(spacing: 5) {
            CalendarTrigger(title: title, text: display, placeholder: value.isEmpty,
                            spoken: value.isEmpty || use == .month ? display : BookDate.spoken(value), open: $open)
                .popover(isPresented: $open) {
                    DatePanel(value: value, use: use, bounds: bounds, otherEnd: otherEnd, marks: marks()) { choice in
                        open = false
                        if let choice, choice != value { value = choice }
                    }
                }
            if clearable && !value.isEmpty {
                Button { value = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(TallyBookTheme.secondary)
                        .frame(width: 22, height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Clear " + title).help("Clear " + title)
            }
        }
    }
}

private struct CalendarTrigger: View {
    let title: String
    let text: String
    var placeholder = false
    var spoken: String?
    @Binding var open: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TallyBookTheme.forest)
                Text(text).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    .foregroundStyle(placeholder ? TallyBookTheme.secondary : TallyBookTheme.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(TallyBookTheme.secondary).rotationEffect(.degrees(open ? 180 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: open)
            }
            .padding(.horizontal, 10).frame(minWidth: 148, minHeight: 34)
            .background(open ? TallyBookTheme.mint : TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(
                open || hovered ? TallyBookTheme.forest : TallyBookTheme.line, lineWidth: open ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.5)
        .onHover { hovered = $0 }
        .accessibilityLabel(title).accessibilityValue(spoken ?? text)
        .accessibilityHint("Open calendar")
    }
}

struct MonthNavigator: View {
    let title: String
    @Binding var month: String
    var latest: String? = nil
    var showReset = true

    var body: some View {
        HStack(spacing: 6) {
            arrow(-1)
            TallyDateField(title: title, value: $month, use: .month,
                           bounds: BookDate.supported.lowerBound...(latest.map(FinanceDate.endOfMonth) ?? BookDate.supported.upperBound)).frame(width: 180)
            arrow(1)
            if showReset && month != FinanceDate.currentMonth {
                Button("This month") { month = FinanceDate.currentMonth }.buttonStyle(.link).padding(.leading, 4)
            }
        }
    }

    private func arrow(_ offset: Int) -> some View {
        let name = offset < 0 ? "Previous month" : "Next month"
        let next = BookDate.month(month, shiftedBy: offset)
        return CalendarArrow(label: name, forward: offset > 0) { month = next }
            .disabled(!BookDate.supported.contains(next + "-01") || next > (latest ?? "2200-12"))
    }
}

private struct CalendarArrow: View {
    let label: String
    let forward: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(hovered ? TallyBookTheme.raised : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .accessibilityLabel(label).help(label)
    }
}

private struct DatePanel: View {
    let value: String
    let use: DateUse
    let otherEnd: String?
    let marks: [String: CalendarMark]
    let finish: (String?) -> Void
    @State private var page: CalendarPage
    @State private var isTyping = false
    @State private var input = ""
    @State private var selection: TextSelection?
    @State private var pageBeforeTyping: CalendarPage?
    @State private var moved = false
    @State private var hover: String?
    @FocusState private var focus: Focus?
    private enum Focus { case grid, input }
    private let today = FinanceDate.today
    private let firstWeekday = Calendar.current.firstWeekday
    private let names = Calendar(identifier: .gregorian).localized

    init(value: String, use: DateUse, bounds: ClosedRange<String>, otherEnd: String?, marks: [String: CalendarMark], finish: @escaping (String?) -> Void) {
        self.value = value
        self.use = use
        self.otherEnd = otherEnd
        self.finish = finish
        self.marks = marks
        let anchor = otherEnd.flatMap { key in
            let date = use == .month ? key + "-01" : key
            return FinanceDate.date(date) == nil ? nil : date
        } ?? today
        _page = State(initialValue: CalendarPage(value: value, monthOnly: use == .month, bounds: bounds, anchor: anchor))
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            calendarGrid
            if !marks.isEmpty && !isTyping && page.level == .days { movementKey }
            Divider().overlay(TallyBookTheme.line)
            if isTyping {
                entry
                entryAction
            } else { shortcuts }
        }
        .padding(16).frame(width: 312)
        .foregroundStyle(TallyBookTheme.ink)
        .background(TallyBookTheme.surface)
        .onAppear { focus = .grid }
        .onExitCommand { finish(nil) }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button {
                isTyping = false
                page.zoomOut()
                resetFocus()
            } label: {
                HStack(spacing: 7) {
                    Text(page.displayTitle).font(.system(size: 18, weight: .semibold, design: .serif))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: page.level == .years ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(TallyBookTheme.forest)
                }.frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityHint(page.level == .months ? "Choose a year" : "Choose a month")
                .help(page.level == .months ? "Choose a year" : "Choose a month")
            Spacer(minLength: 0)
            ForEach([-1, 1], id: \.self) { step in
                CalendarArrow(label: (step > 0 ? "Next " : "Previous ") + page.pageLength, forward: step > 0) {
                    turn(step)
                }
                .disabled(page.adjacent(step) == nil)
            }
        }
    }

    private var calendarGrid: some View {
        let keys = page.keys(firstWeekday: firstWeekday)
        let selection = preview ?? value
        return VStack(spacing: 0) {
            if page.level == .days {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(names.veryShortStandaloneWeekdaySymbols[(firstWeekday + i - 1) % 7])
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TallyBookTheme.secondary).frame(width: 40, height: 24)
                    }
                }.accessibilityHidden(true)
            }
            ForEach(0..<page.rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<page.columns, id: \.self) { column in
                        let index = row * page.columns + column
                        if keys.indices.contains(index) { cell(keys[index], selection: selection, column: column) }
                    }
                }
            }
        }
        .frame(height: 228)
        .focusable().focusEffectDisabled().focused($focus, equals: .grid)
        .onMoveCommand { direction in
            switch direction {
            case .left: move(-1)
            case .right: move(1)
            case .up: move(-page.columns)
            case .down: move(page.columns)
            default: break
            }
        }
        .onKeyPress(keys: [.return, .space]) { _ in choose(page.highlighted); return .handled }
        .accessibilityHint("Move with the arrow keys or type a date. Return selects and Escape cancels.")
        .onKeyPress(.pageUp) { turn(-1); return .handled }
        .onKeyPress(.pageDown) { turn(1); return .handled }
        .onKeyPress(characters: .alphanumerics) { event in
            guard event.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
            startTyping(event.characters)
            return .handled
        }
    }

    private func cell(_ key: String, selection: String, column: Int) -> some View {
        let title: String
        let label: String
        let muted: Bool
        switch page.level {
        case .days:
            title = String(Int(key.suffix(2)) ?? 0)
            label = BookDate.spoken(key)
            muted = FinanceDate.month(key) != page.month
        case .months:
            let index = (Int(key.suffix(2)) ?? 1) - 1
            title = names.shortStandaloneMonthSymbols[index]
            label = BookDate.monthLabel(key)
            muted = false
        case .years:
            title = key
            label = key
            muted = !key.hasPrefix(String(page.decade).prefix(3))
        }
        let current = today.hasPrefix(key)
        let selected = selection.hasPrefix(key)
        let enabled = page.includes(key)
        let focused = moved && key == page.highlighted && focus == .grid
        let active = selected || (otherEnd == key)
        let mark = marks[key]
        let compact = page.level == .days
        return Button { choose(key) } label: {
            Text(title)
                .font(.system(size: compact ? 13 : 14, weight: active || current ? .bold : .regular))
                .monospacedDigit().lineLimit(1)
                .foregroundStyle(selected ? TallyBookTheme.canvas : active || current ? TallyBookTheme.forest :
                                    muted ? TallyBookTheme.secondary : TallyBookTheme.ink)
                .frame(width: compact ? 32 : 84, height: compact ? 32 : 46)
                .background(selected ? TallyBookTheme.forest : hover == key && enabled || active ?
                                TallyBookTheme.mint : Color.clear, in: RoundedRectangle(cornerRadius: compact ? 16 : 9))
                .overlay {
                    if focused || active && !selected {
                        if compact {
                            Circle().strokeBorder(TallyBookTheme.forest, lineWidth: focused ? 1.5 : 1)
                        } else {
                            RoundedRectangle(cornerRadius: 9).strokeBorder(TallyBookTheme.forest, lineWidth: 1.5)
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    if let mark {
                        HStack(spacing: 3) {
                            if mark.moneyIn { indicator(incoming: true, selected: selected) }
                            if mark.moneyOut { indicator(incoming: false, selected: selected) }
                        }.padding(.bottom, 3)
                    } else if current && !selected {
                        Capsule().fill(TallyBookTheme.forest).frame(width: 8, height: 2).padding(.bottom, 4)
                    }
                }
                .frame(width: compact ? 40 : 280 / 3, height: compact ? 34 : 57)
                .background { rangeFill(key, selection: selection, column: column) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false).disabled(!enabled)
        .opacity(enabled ? (muted && !active && mark == nil ? 0.82 : 1) : 0.48)
        .onHover { inside in
            if inside { hover = key } else if hover == key { hover = nil }
        }
        .accessibilityLabel((current ? (compact ? "Today, " : "Current, ") : "") + label + (mark.map { ", " + $0.detail } ?? ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func rangeFill(_ key: String, selection: String, column: Int) -> some View {
        if let otherEnd, selection != otherEnd, key.count == selection.count, key.count == otherEnd.count {
            let low = min(selection, otherEnd), high = max(selection, otherEnd)
            if (low...high).contains(key) {
                let left: CGFloat = column == 0 ? 8 : 0
                let right: CGFloat = column == page.columns - 1 ? 8 : 0
                let inset: CGFloat = page.level == .days ? 20 : 280 / 6
                UnevenRoundedRectangle(topLeadingRadius: left, bottomLeadingRadius: left,
                                       bottomTrailingRadius: right, topTrailingRadius: right)
                    .fill(TallyBookTheme.mint.opacity(0.78))
                    .frame(height: page.level == .days ? 28 : 38)
                    .padding(.leading, key == low ? inset : 0)
                    .padding(.trailing, key == high ? inset : 0)
            }
        }
    }

    private func indicator(incoming: Bool, selected: Bool = false) -> some View {
        Image(systemName: incoming ? "circle.fill" : "diamond.fill")
            .font(.system(size: incoming ? 5 : 6))
            .foregroundStyle(selected ? TallyBookTheme.canvas : incoming ? TallyBookTheme.forest : TallyBookTheme.ochre)
            .accessibilityHidden(true)
    }

    private var movementKey: some View {
        HStack(spacing: 6) {
            if let mark = marks[hover ?? page.highlighted] {
                if mark.moneyIn { indicator(incoming: true) }
                if mark.moneyOut { indicator(incoming: false) }
                Text(mark.detail).lineLimit(2).help(mark.detail)
            } else {
                indicator(incoming: true)
                Text("Money in")
                indicator(incoming: false).padding(.leading, 12)
                Text("Money out")
            }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.secondary)
        .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
    }

    private var shortcuts: some View {
        var seen = Set<String>()
        let options = use.shortcuts(today: today).filter { page.includes($0.key) && seen.insert($0.key).inserted }
        return HStack(spacing: 6) {
            ForEach(options, id: \.key) { option in
                Button(option.title) { finish(option.key) }
                    .buttonStyle(ShortcutStyle(selected: option.key == value))
                    .help(use == .month ? BookDate.monthLabel(option.key) : BookDate.spoken(option.key))
            }
            Spacer(minLength: 0)
            Button { startTyping("") } label: {
                Image(systemName: "keyboard").font(.system(size: 15)).frame(width: 28, height: 30)
            }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary)
                .accessibilityLabel(page.monthOnly ? "Type a month" : "Type a date")
                .help(page.monthOnly ? "Type a month and year" : "Type a date")
        }.frame(height: 32)
    }

    private var entry: some View {
        HStack {
            Image(systemName: "keyboard").foregroundStyle(TallyBookTheme.forest)
            TextField(page.monthOnly ? "Enter month and year" : "Enter a date", text: $input, selection: $selection)
                .textFieldStyle(.plain).font(.body).focused($focus, equals: .input)
                .onSubmit { if let preview { finish(preview) } }
                .onChange(of: preview) { _, choice in
                    if let choice {
                        page = CalendarPage(value: choice, monthOnly: page.monthOnly, bounds: page.bounds, anchor: today)
                    }
                }
            Button {
                isTyping = false
                if let pageBeforeTyping { page = pageBeforeTyping }
                resetFocus()
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(TallyBookTheme.secondary)
            }.buttonStyle(.plain).accessibilityLabel("Back to calendar")
        }
        .padding(.horizontal, 9).frame(height: 32)
        .background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 8))
    }

    private var parsed: String? {
        BookDate.parse(input, monthOnly: page.monthOnly, currentYear: Int(today.prefix(4)) ?? 2000)
    }

    private var preview: String? {
        guard isTyping, let parsed, page.includes(parsed) else { return nil }
        return parsed
    }

    private var entryAction: some View {
        HStack {
            if let parsed = preview {
                Text(page.monthOnly ? BookDate.monthLabel(parsed) : BookDate.spoken(parsed))
                    .font(.callout.weight(.medium)).lineLimit(2)
                Spacer()
                Button("Choose") { finish(parsed) }.buttonStyle(ShortcutStyle(selected: true))
            } else if parsed != nil {
                let start = page.bounds.lowerBound
                let end = page.bounds.upperBound
                Text("Choose " + BookDate.rangeLabel(start, end)).font(.callout).foregroundStyle(TallyBookTheme.coral)
            } else {
                Text("Try " + (page.monthOnly ? BookDate.monthLabel(today) : BookDate.label(today)) +
                     " or " + (page.monthOnly ? FinanceDate.month(today) : today))
                    .font(.callout).foregroundStyle(input.isEmpty ? TallyBookTheme.secondary : TallyBookTheme.coral)
            }
        }.frame(height: 32)
    }

    private func startTyping(_ text: String) {
        pageBeforeTyping = page
        input = text
        selection = TextSelection(insertionPoint: text.endIndex)
        isTyping = true
        focus = .input
    }

    private func resetFocus() {
        hover = nil
        moved = true
        focus = .grid
    }

    private func turn(_ step: Int) {
        isTyping = false
        page.turn(step)
        resetFocus()
    }

    private func move(_ step: Int) {
        page.move(step)
        moved = true
    }

    private func choose(_ key: String) {
        if let chosen = page.choose(key) { finish(chosen) }
        else { isTyping = false; resetFocus() }
    }
}

private extension Calendar {
    var localized: Calendar {
        var cal = self
        cal.locale = .current
        return cal
    }
}

struct ShortcutStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11, weight: .semibold)).lineLimit(1)
            .minimumScaleFactor(0.86).padding(.horizontal, 9).frame(height: 28)
            .foregroundStyle(selected ? TallyBookTheme.canvas : TallyBookTheme.forest)
            .background(selected ? TallyBookTheme.forest : TallyBookTheme.mint, in: Capsule())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// A recurring rule is a day number, not a particular month or year.
struct MonthDayField: View {
    let title: String
    @Binding var day: Int
    var days: ClosedRange<Int> = 1...31
    @State private var open = false

    var body: some View {
        CalendarTrigger(title: title, text: "Day \(day)", open: $open)
            .popover(isPresented: $open) {
                MonthDayPanel(days: days, day: day) { picked in
                    open = false
                    if let picked { day = picked }
                }
            }
    }
}

private struct MonthDayPanel: View {
    let days: ClosedRange<Int>
    let day: Int
    let finish: (Int?) -> Void
    @State private var focusDay: Int?
    @State private var hover: Int?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Day of the month").font(.system(size: 18, weight: .semibold, design: .serif))
            Grid(horizontalSpacing: 0, verticalSpacing: 2) {
                ForEach(0..<((days.count + 6) / 7), id: \.self) { row in
                    GridRow {
                        ForEach(0..<7, id: \.self) { column in
                            let n = days.lowerBound + row * 7 + column
                            if days.contains(n) {
                                Button { finish(n) } label: {
                                    Text("\(n)").monospacedDigit()
                                        .font(.system(size: 13, weight: day == n ? .bold : .regular))
                                        .foregroundStyle(day == n ? TallyBookTheme.canvas : TallyBookTheme.ink)
                                        .frame(width: 32, height: 32)
                                        .background(day == n ? TallyBookTheme.forest : hover == n ? TallyBookTheme.mint : Color.clear, in: Circle())
                                        .overlay { if focusDay == n { Circle().strokeBorder(TallyBookTheme.forest, lineWidth: 1.5) } }
                                        .frame(width: 40, height: 34).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).focusable(false)
                                .onHover { if $0 { hover = n } else if hover == n { hover = nil } }
                                .accessibilityLabel("Day \(n)").accessibilityAddTraits(day == n ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .onMoveCommand { direction in
                let step: Int
                switch direction {
                case .left: step = -1
                case .right: step = 1
                case .up: step = -7
                case .down: step = 7
                default: return
                }
                focusDay = max(days.lowerBound, min(days.upperBound, (focusDay ?? day) + step))
            }
            .onKeyPress(keys: [.return, .space]) { _ in finish(focusDay ?? day); return .handled }
            if days.upperBound > 28 {
                Text("Shorter months use their last day.").font(.caption).foregroundStyle(TallyBookTheme.secondary)
            }
        }
        .padding(16).foregroundStyle(TallyBookTheme.ink).background(TallyBookTheme.surface)
        .onAppear { focused = true }.onExitCommand { finish(nil) }
    }
}

struct FilterDateFields: View {
    @Binding var start: String
    @Binding var end: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Field(title: "From") {
                    TallyDateField(title: "From", value: $start, otherEnd: end, clearable: true)
                }
                Field(title: "Through") {
                    TallyDateField(title: "Through", value: $end, otherEnd: start, clearable: true)
                }
            }
            HStack(spacing: 6) {
                ForEach(FilterPeriod.allCases, id: \.self) { period in
                    let limits = period.limits(today: FinanceDate.today)
                    let active = start == limits.start && end == limits.end
                    Button(period.rawValue) { start = limits.start; end = limits.end }
                        .buttonStyle(ShortcutStyle(selected: active))
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .help(period == .all ? "Remove date limits" : BookDate.rangeLabel(limits.start, limits.end))
                }
            }
        }
    }
}

struct HistoryMonthFields: View {
    @Binding var start: String
    @Binding var end: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Field(title: "First month") {
                    TallyDateField(title: "First month", value: $start, use: .month, otherEnd: end)
                }
                Field(title: "Last month") {
                    TallyDateField(title: "Last month", value: $end, use: .month, otherEnd: start)
                }
            }
            HStack(spacing: 6) {
                ForEach([1, 3, 6, 12], id: \.self) { count in
                    let current = FinanceDate.currentMonth
                    let first = BookDate.month(current, shiftedBy: 1 - count)
                    let active = start == first && end == current
                    Button(count == 1 ? "This month" : "Last \(count) months") { start = first; end = current }
                        .buttonStyle(ShortcutStyle(selected: active))
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .help(count == 1 ? BookDate.monthLabel(first) : BookDate.monthLabel(first) + " – " + BookDate.monthLabel(current))
                }
            }
        }
    }
}

/// The date is the title on Home. Reuse the same keyboard-accessible calendar
/// as the compact fields on the other pages.
struct HomeMonthPicker: View {
    @Binding var month: String
    let latest: String
    @State private var open = false

    var body: some View {
        HStack(spacing: 4) {
            Button { open.toggle() } label: {
                HStack(spacing: 10) {
                    Text(BookDate.monthLabel(month))
                        .font(.system(size: 32, weight: .medium, design: .serif)).tracking(-0.7)
                        .lineLimit(1).minimumScaleFactor(0.65)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TallyBookTheme.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Spending month").accessibilityValue(BookDate.monthLabel(month))
                .accessibilityAddTraits(.isHeader).help("Choose spending month")
                .popover(isPresented: $open) {
                    DatePanel(value: month, use: .month,
                              bounds: BookDate.supported.lowerBound...FinanceDate.endOfMonth(latest),
                              otherEnd: nil, marks: [:]) { choice in
                        open = false
                        if let choice { month = choice }
                    }
                }
            Spacer(minLength: 4)
            if month != latest { Button("This month") { month = latest }.buttonStyle(.link) }
            CalendarArrow(label: "Previous month", forward: false) { month = BookDate.month(month, shiftedBy: -1) }
                .disabled(month + "-01" <= BookDate.supported.lowerBound)
            CalendarArrow(label: "Next month", forward: true) { month = BookDate.month(month, shiftedBy: 1) }
                .disabled(month >= latest)
        }
    }
}
