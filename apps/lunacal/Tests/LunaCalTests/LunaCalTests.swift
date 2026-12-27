import XCTest
@testable import LunaCal

final class LunaCalTests: XCTestCase {
    private var gregorian: Calendar!

    override func setUp() {
        super.setUp()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        cal.firstWeekday = 1 // Sunday
        gregorian = cal
    }

    private func makeDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min
        return gregorian.date(from: c)!
    }

    func testMonthGridAlwaysProduces42Days() {
        let months = [
            MonthKey(year: 2024, month: 2),  // Leap February
            MonthKey(year: 2026, month: 2),  // Non-leap February
            MonthKey(year: 2026, month: 12), // Current month
            MonthKey(year: 2027, month: 1)
        ]
        for mk in months {
            let built = CalendarState.generateMonthCells(for: mk, calendar: gregorian)
            XCTAssertEqual(built.cells.count, 42, "Grid for \(mk) must have 42 cells")
            XCTAssertTrue(built.start < built.end)
            // Verify strictly consecutive days
            for i in 1..<built.cells.count {
                let delta = built.cells[i].date.timeIntervalSince(built.cells[i - 1].date)
                XCTAssertEqual(delta, 86_400, accuracy: 3600)
            }
        }
    }

    func testChineseLunarFestivalsAndStatutoryHolidays() {
        let engine = LunarHolidayEngine.shared

        // 2026 Spring Festival is Feb 17, 2026 (丙午年 正月初一)
        let cny = makeDate(2026, 2, 17)
        let cnyKey = DayKey(year: 2026, month: 2, day: 17)
        let cnyLunar = engine.lunarInfo(for: cny)
        XCTAssertEqual(cnyLunar.monthNumber, 1)
        XCTAssertEqual(cnyLunar.dayNumber, 1)
        XCTAssertEqual(cnyLunar.ganZhiYear, "丙午")
        XCTAssertEqual(cnyLunar.zodiac, "马")
        XCTAssertEqual(engine.holidayName(for: cny, dayKey: cnyKey, lunar: cnyLunar), "春节")
        XCTAssertEqual(engine.statutoryStatus(for: cnyKey), .holiday)

        // 2026 Lunar New Year's Eve (除夕) is Feb 16, 2026
        let eve = makeDate(2026, 2, 16)
        let eveKey = DayKey(year: 2026, month: 2, day: 16)
        let eveLunar = engine.lunarInfo(for: eve)
        XCTAssertEqual(engine.holidayName(for: eve, dayKey: eveKey, lunar: eveLunar), "除夕")

        // 2026 Makeup Workday (班): Feb 14, 2026
        XCTAssertEqual(engine.statutoryStatus(for: DayKey(year: 2026, month: 2, day: 14)), .workday)

        // 2026 Qingming Festival: April 5, 2026
        let qm = makeDate(2026, 4, 5)
        let qmKey = DayKey(year: 2026, month: 4, day: 5)
        XCTAssertEqual(engine.holidayName(for: qm, dayKey: qmKey, lunar: engine.lunarInfo(for: qm)), "清明节")

        // 2026 Mid-Autumn Festival: Sep 25, 2026
        let midAutumn = makeDate(2026, 9, 25)
        let maKey = DayKey(year: 2026, month: 9, day: 25)
        XCTAssertEqual(engine.holidayName(for: midAutumn, dayKey: maKey, lunar: engine.lunarInfo(for: midAutumn)), "中秋节")
        XCTAssertEqual(engine.statutoryStatus(for: maKey), .holiday)
    }

    func testMultiDayEventBucketingAndSorting() {
        let rangeStart = makeDate(2026, 12, 1, 0, 0)
        let rangeEnd = makeDate(2027, 1, 1, 0, 0)

        let multiDay = CalendarEventItem(
            id: "1", eventIdentifier: "e1", calendarID: "c1", calendarTitle: "Work",
            title: "3-Day Summit", location: nil, notes: nil,
            startDate: makeDate(2026, 12, 10, 0, 0),
            endDate: makeDate(2026, 12, 13, 0, 0), // Ends midnight Dec 13 -> covers Dec 10, 11, 12 only!
            isAllDay: true, colorR: 0, colorG: 0.5, colorB: 1, occurrenceKey: "1"
        )
        let timed = CalendarEventItem(
            id: "2", eventIdentifier: "e2", calendarID: "c1", calendarTitle: "Work",
            title: "Standup", location: nil, notes: nil,
            startDate: makeDate(2026, 12, 11, 9, 30),
            endDate: makeDate(2026, 12, 11, 10, 0),
            isAllDay: false, colorR: 1, colorG: 0.2, colorB: 0.2, occurrenceKey: "2"
        )

        let buckets = EventBucketer.bucketEvents([timed, multiDay], rangeStart: rangeStart, rangeEnd: rangeEnd, calendar: gregorian)
        XCTAssertEqual(buckets[DayKey(year: 2026, month: 12, day: 10)]?.map(\.title), ["3-Day Summit"])
        XCTAssertEqual(buckets[DayKey(year: 2026, month: 12, day: 11)]?.map(\.title), ["3-Day Summit", "Standup"])
        XCTAssertEqual(buckets[DayKey(year: 2026, month: 12, day: 12)]?.map(\.title), ["3-Day Summit"])
        XCTAssertNil(buckets[DayKey(year: 2026, month: 12, day: 13)], "Midnight endDate must not spill into Dec 13")
    }

    func testFullYearGenerationPerformance() {
        let start = CFAbsoluteTimeGetCurrent()
        for m in 1...12 {
            let built = CalendarState.generateMonthCells(for: MonthKey(year: 2026, month: m), calendar: gregorian)
            XCTAssertEqual(built.cells.count, 42)
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        print(String(format: "[Benchmark] 12 months (504 lunar+holiday cells) built in %.2f ms (avg %.2f ms/month)", elapsedMs, elapsedMs / 12.0))
        XCTAssertLessThan(elapsedMs, 500.0, "Full year generation should be super fast")
    }

    @MainActor
    func testISOWeekNumberDoesNotWrapLateDecemberToWeekOne() {
        let state = CalendarState(initialDate: makeDate(2026, 12, 27), calendar: gregorian)
        XCTAssertEqual(state.selectedWeekOfYear, 52)
    }
}
