import XCTest
import FinanceCore
@testable import TallyBookApp

final class CalendarControlTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let uk = Locale(identifier: "en_GB")
    private let today = "2028-02-29"

    private func page(_ value: String, monthOnly: Bool = false, bounds: ClosedRange<String> = BookDate.supported) -> CalendarPage {
        CalendarPage(value: value, monthOnly: monthOnly, bounds: bounds, anchor: today)
    }

    func testLocalDayUsesLocalClockWhileSavedDatesKeepTheirExactDay() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let instant = try XCTUnwrap(FinanceDate.timestampDate("2028-01-01T02:30:00Z"))
        XCTAssertEqual(FinanceDate.localDay(instant, timeZone: newYork), "2027-12-31")
        XCTAssertEqual(FinanceDate.localDay(instant, timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))), "2028-01-01")
        let fallBack = try XCTUnwrap(FinanceDate.timestampDate("2026-11-01T05:30:00Z"))
        XCTAssertEqual(FinanceDate.localDay(fallBack, timeZone: newYork), "2026-11-01")
        XCTAssertEqual(FinanceDate.localDay(fallBack.addingTimeInterval(3600), timeZone: newYork), "2026-11-01")
        XCTAssertEqual(BookDate.label(today, locale: us), "Feb 29, 2028")
        XCTAssertEqual(BookDate.label(today, locale: uk), "29 Feb 2028")
        XCTAssertEqual(BookDate.adding(1, to: "2026-03-08"), "2026-03-09")
        XCTAssertEqual(BookDate.distance("2026-11-01", to: "2026-11-30"), 29)
    }

    func testTypedDatesRespectLocalOrderAndISOIsUnambiguous() {
        func parse(_ input: String, _ locale: Locale) -> String? {
            BookDate.parse(input, monthOnly: false, currentYear: 2028, locale: locale)
        }
        XCTAssertEqual(parse("2/3/2028", us), "2028-02-03")
        XCTAssertEqual(parse("2/3/2028", uk), "2028-03-02")
        for locale in [us, uk] {
            XCTAssertEqual(parse("2028-02-03", locale), "2028-02-03")
            XCTAssertEqual(parse("2028-2-3", locale), "2028-02-03")
            XCTAssertEqual(parse("29 Feb", locale), today)
            XCTAssertEqual(parse("  FEBRUARY 29, 2028  ", locale), today)
            XCTAssertEqual(parse(BookDate.label(today, locale: locale), locale), today)
        }
        XCTAssertEqual(parse("2/29", us), today)
        XCTAssertEqual(parse("29/2", uk), today)
        XCTAssertEqual(parse("29 févr. 2028", Locale(identifier: "fr_FR")), today)
    }

    func testVisibleDaysAndMonthsCanBePastedBackInOtherWritingSystems() {
        for identifier in ["ja_JP", "zh_CN", "ko_KR", "ru_RU", "pt_BR", "ar_EG", "he_IL", "vi_VN"] {
            let locale = Locale(identifier: identifier)
            let rendered = BookDate.label(today, locale: locale)
            XCTAssertEqual(BookDate.parse(rendered, monthOnly: false, currentYear: 2026, locale: locale), today, identifier)
            let month = BookDate.monthLabel("2028-02", locale: locale)
            XCTAssertEqual(BookDate.parse(month, monthOnly: true, currentYear: 2026, locale: locale), "2028-02", identifier)
        }
    }

    func testRejectBadTypedDatesWithoutRolloverOrImplicitToday() {
        for input in ["", " ", "2027-02-29", "2028-04-31", "13/12/2026", "2028/0/1", "2028-07-00",
                      "2026", "2026-11", "10/12/25", "2028-12-01 extra", "2,,9", "1/-2/2026",
                      "12//3/2027", "+1/3/2026", "2/29/2028\n1/10/2001", "0000-01-01", "2028-1-0009"] {
            XCTAssertNil(BookDate.parse(input, monthOnly: false, currentYear: 2028, locale: us), input)
        }
        for input in ["12", "2028-13", "2028-01-02", "Feb 99", "2028-0", "2028/"] {
            XCTAssertNil(BookDate.parse(input, monthOnly: true, currentYear: 2028, locale: us), input)
        }
    }

    func testCorrectingImportedDayOnlyResolvesTheDateWarning() {
        let other = "Column count differs from the header."
        for prompt in ["Correct the transaction date: 02/29/2027.", "Correct the posted date.",
                       "The date is incomplete or invalid. Enter a full date including year.",
                       "Enter the date of this holdings snapshot.", "Enter the transaction date."] {
            let source = [prompt, other]
            XCTAssertEqual(ImportEngine.reviewIssues(source, date: ""), source)
            XCTAssertEqual(ImportEngine.reviewIssues(source, date: "2027-02-29"), source)
            XCTAssertEqual(ImportEngine.reviewIssues(source, date: today), [other])
        }
    }

    func testMonthInputDoesNotNeedAnInventedDay() {
        for input in ["Feb 2028", "February 2028", "2028-2", "02/2028"] {
            XCTAssertEqual(BookDate.parse(input, monthOnly: true, currentYear: 2026, locale: us), "2028-02")
        }
    }

    func testGridAdaptsToStartOfWeekAndHasAllAdjacentDays() {
        let leap = page(today)
        let sunday = leap.keys(firstWeekday: 1)
        let monday = leap.keys(firstWeekday: 2)
        XCTAssertEqual(sunday.count, 42)
        XCTAssertEqual(Set(sunday).count, 42)
        XCTAssertEqual(sunday.first, "2028-01-30")
        XCTAssertEqual(monday.first, "2028-01-31")
        XCTAssertEqual(sunday.filter { $0.hasPrefix("2028-02") }.count, 29)
        XCTAssertEqual(monday.last, "2028-03-12")
        let sixWeeks = page("2026-08-31").keys(firstWeekday: 1)
        XCTAssertEqual(sixWeeks[36], "2026-08-31")
        XCTAssertEqual(page("2023-02-01").keys(firstWeekday: 1).filter { $0.hasPrefix("2023-02") }.count, 28)
    }

    func testMovingAcrossYearsAndChoosingLeapMonthDoesNotCommitUntilTheFinalDay() {
        var control = page("2026-12-31")
        control.move(1)
        XCTAssertEqual(control.highlighted, "2027-01-01")
        control.move(-7)
        XCTAssertEqual(control.highlighted, "2026-12-25")
        control.zoomOut()
        XCTAssertEqual(control.level, .months)
        XCTAssertEqual(control.keys(firstWeekday: 1).count, 12)
        control.zoomOut()
        XCTAssertEqual(control.level, .years)
        XCTAssertEqual(control.decade, 2020)
        control.turn(1)
        XCTAssertEqual(control.decade, 2030)
        control.turn(-1)
        XCTAssertNil(control.choose("2028"))
        XCTAssertEqual(control.level, .months)
        XCTAssertNil(control.choose("2028-02"))
        XCTAssertEqual(control.level, .days)
        XCTAssertEqual(control.choose(today), today)
        XCTAssertNil(control.choose("2028-02-30"))
    }

    func testPartialMonthsClampBrowsingKeyboardAndSelectionToThePurchaseWindow() {
        var control = page("2028-01-01", bounds: "2028-02-17"..."2028-03-18")
        XCTAssertEqual(control.cursor, "2028-02-17")
        XCTAssertNil(control.adjacent(-1))
        XCTAssertTrue(control.includes("2028-02"))
        XCTAssertTrue(control.includes("2028-03"))
        XCTAssertFalse(control.includes("2028-04"))
        XCTAssertFalse(control.includes("2027"))
        XCTAssertNil(control.choose("2028-02-16"))
        control.move(-7)
        XCTAssertEqual(control.cursor, "2028-02-17")
        control.move(30)
        XCTAssertEqual(control.cursor, "2028-03-18")
        control.move(1)
        XCTAssertEqual(control.cursor, "2028-03-18")
        XCTAssertNil(control.adjacent(1))
        XCTAssertNil(control.choose("2028-03-19"))
        XCTAssertEqual(control.choose("2028-03-18"), "2028-03-18")
        control.zoomOut()
        XCTAssertNil(control.choose("2028-02"))
        XCTAssertEqual(control.cursor, "2028-02-18")
    }

    func testPagingOverShortMonthsRetainsTheIntendedDay() {
        var page = page("2028-03-31")
        page.turn(-1)
        XCTAssertEqual(page.cursor, "2028-02-29")
        page.turn(-1)
        XCTAssertEqual(page.cursor, "2028-01-31")
        page.turn(1)
        page.turn(1)
        XCTAssertEqual(page.cursor, "2028-03-31")
        page.move(-4)
        page.turn(-1)
        XCTAssertEqual(page.cursor, "2028-02-27")
    }

    func testMonthOnlyNavigationAndBlankFieldsKeepTheirOwnGranularity() {
        var picker = page("2026-11", monthOnly: true)
        XCTAssertEqual(picker.highlighted, "2026-11")
        picker.move(2)
        XCTAssertEqual(picker.highlighted, "2027-01")
        picker.zoomOut()
        XCTAssertNil(picker.choose("2028"))
        XCTAssertEqual(picker.choose("2028-12"), "2028-12")
        XCTAssertNil(picker.choose("2029-13"))
        XCTAssertEqual(page("").cursor, today)
        XCTAssertEqual(page("bad").cursor, today)
        XCTAssertEqual(page("2028-01-31").adjacent(1), today)
        XCTAssertNil(page("2200-12-31").adjacent(1))
        XCTAssertNil(page("1900-01-01").adjacent(-1))
    }

    func testFinancialShortcutsUseTheRightAnchor() {
        XCTAssertEqual(DateUse.recorded.shortcuts(today: "2028-01-01").map(\.key), ["2028-01-01", "2027-12-31", "2028-01-01"])
        XCTAssertEqual(DateUse.statementEnd.shortcuts(today: "2028-03-02").last?.key, today)
        XCTAssertEqual(DateUse.statementStart(today).shortcuts(today: "2029-03-01").map(\.key),
                       ["2028-02-01", "2028-01-01", "2028-01-31"])
        XCTAssertEqual(DateUse.purchase.shortcuts(today: today).map(\.key), [today, "2028-03-01", "2028-03-07"])
        XCTAssertEqual(DateUse.goal.shortcuts(today: today).map(\.key), ["2029-02-28", "2031-02-28", "2033-02-28"])
        XCTAssertEqual(DateUse.month.shortcuts(today: "2028-01-01").map(\.key), ["2028-01", "2027-12"])
    }

    func testRangesAreInclusiveAcrossLeapDaysAndYearBoundaries() {
        let previous = FilterPeriod.previous.limits(today: "2028-03-01")
        XCTAssertEqual(previous.start, "2028-02-01")
        XCTAssertEqual(previous.end, today)
        let month = FilterPeriod.current.limits(today: "2028-03-23")
        XCTAssertEqual(month.end, "2028-03-23")
        let last30 = FilterPeriod.thirty.limits(today: "2028-01-03")
        XCTAssertEqual(last30.start, "2027-12-05")
        XCTAssertEqual(BookDate.distance(last30.start, to: last30.end), 29)
        XCTAssertEqual(FilterPeriod.year.limits(today: today).start, "2028-01-01")
        XCTAssertEqual(FilterPeriod.all.limits(today: today).start, "")
        XCTAssertEqual(FilterPeriod.all.limits(today: today).end, "")
        let label = BookDate.rangeLabel("2028-02-01", today, locale: us)
        XCTAssertTrue(label.contains("Feb") && label.contains("29") && label.contains("2028"), label)
        XCTAssertEqual(BookDate.rangeLabel(today, today, locale: us), "Feb 29, 2028")
    }
}
