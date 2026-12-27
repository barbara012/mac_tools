import Foundation
import Observation

/// Manages the displayed month, selected day, and precomputed 42-day cell models.
/// All heavy date/lunar/holiday work happens ONCE per month transition, never per cell render.
@MainActor
@Observable
public final class CalendarState {
    public static let shared = CalendarState()

    public private(set) var displayedMonth: MonthKey
    public var selectedDate: Date {
        didSet {
            let newDay = DayKey(date: selectedDate, calendar: calendar)
            if newDay != selectedDayKey {
                selectedDayKey = newDay
            }
            let newMonth = MonthKey(date: selectedDate, calendar: calendar)
            if newMonth != displayedMonth {
                setDisplayedMonth(newMonth)
            }
        }
    }
    public private(set) var selectedDayKey: DayKey
    public private(set) var todayKey: DayKey
    public private(set) var cells: [DayCellModel] = []
    public private(set) var weekdaySymbols: [String] = []
    public private(set) var monthTitle: String = ""
    public var isPopoverPinned: Bool = false

    /// Cached 42-day grid span (startOfDay of first cell ..< startOfDay after last cell).
    public private(set) var gridRange: (start: Date, end: Date) = (Date(), Date())

    private let calendar: Calendar
    private let holidayEngine: LunarHolidayEngine

    private static let monthTitleFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale.autoupdatingCurrent
        df.setLocalizedDateFormatFromTemplate("yMMMM")
        return df
    }()

    public init(
        initialDate: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        holidayEngine: LunarHolidayEngine = .shared
    ) {
        self.calendar = calendar
        self.holidayEngine = holidayEngine
        let today = DayKey(date: initialDate, calendar: calendar)
        self.todayKey = today
        self.selectedDate = initialDate
        self.selectedDayKey = today
        self.displayedMonth = MonthKey(date: initialDate, calendar: calendar)
        self.weekdaySymbols = Self.buildWeekdaySymbols(calendar: calendar)
        rebuildMonthGrid()
    }

    public func selectDay(_ cell: DayCellModel) {
        selectedDate = cell.date
    }

    public func jumpToToday() {
        let now = Date()
        todayKey = DayKey(date: now, calendar: calendar)
        selectedDate = now
        let targetMonth = MonthKey(date: now, calendar: calendar)
        if displayedMonth != targetMonth {
            setDisplayedMonth(targetMonth)
        }
    }

    public func refreshTodayIfNeeded() {
        let currentToday = DayKey(date: Date(), calendar: calendar)
        if currentToday != todayKey {
            todayKey = currentToday
            jumpToToday()
        }
    }

    public func moveMonth(by delta: Int) {
        let next = displayedMonth.addingMonths(delta)
        setDisplayedMonth(next)
    }

    public func moveSelectedDay(by days: Int) {
        if let next = calendar.date(byAdding: .day, value: days, to: selectedDate) {
            selectedDate = next
        }
    }

    public func setDisplayedMonth(_ month: MonthKey) {
        guard month != displayedMonth || cells.isEmpty else { return }
        displayedMonth = month
        rebuildMonthGrid()
    }

    public func selectYearMonth(year: Int, month: Int) {
        let target = MonthKey(year: year, month: month)
        setDisplayedMonth(target)
        let first = target.firstDayDate(calendar: calendar)
        selectedDate = first
    }

    /// Computes the 42 cells (6×7) once for `displayedMonth`.
    public nonisolated static func generateMonthCells(
        for month: MonthKey,
        calendar: Calendar = .autoupdatingCurrent,
        holidayEngine: LunarHolidayEngine = .shared
    ) -> (cells: [DayCellModel], start: Date, end: Date) {
        let firstOfMonth = month.firstDayDate(calendar: calendar)
        let firstWeekday = calendar.firstWeekday // 1 = Sunday, 2 = Monday
        let weekdayOfFirst = calendar.component(.weekday, from: firstOfMonth)
        let leadingDays = (weekdayOfFirst - firstWeekday + 7) % 7

        guard let gridStartNoon = calendar.date(byAdding: .day, value: -leadingDays, to: firstOfMonth) else {
            return ([], firstOfMonth, firstOfMonth)
        }

        var result: [DayCellModel] = []
        result.reserveCapacity(42)

        for offset in 0..<42 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: gridStartNoon) else { continue }
            let comps = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
            let dayKey = DayKey(year: comps.year ?? month.year, month: comps.month ?? month.month, day: comps.day ?? 1)
            let isCurrentMonth = (dayKey.year == month.year && dayKey.month == month.month)
            let weekday = comps.weekday ?? 1
            let isWeekend = (weekday == 1 || weekday == 7)

            let lunar = holidayEngine.lunarInfo(for: date)
            let holidayName = holidayEngine.holidayName(for: date, dayKey: dayKey, lunar: lunar)
            let statutory = holidayEngine.statutoryStatus(for: dayKey)

            result.append(DayCellModel(
                id: dayKey,
                date: date,
                dayNumber: dayKey.day,
                isCurrentMonth: isCurrentMonth,
                isWeekend: isWeekend,
                lunarLabel: lunar.shortLabel,
                isLunarMonthStart: lunar.dayNumber == 1,
                holidayName: holidayName,
                statutoryStatus: statutory
            ))
        }

        let rangeStart = calendar.startOfDay(for: result.first?.date ?? firstOfMonth)
        let lastDate = result.last?.date ?? firstOfMonth
        let rangeEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDate)) ?? lastDate
        return (result, rangeStart, rangeEnd)
    }

    private func rebuildMonthGrid() {
        let built = Self.generateMonthCells(for: displayedMonth, calendar: calendar, holidayEngine: holidayEngine)
        self.cells = built.cells
        self.gridRange = (built.start, built.end)
        let anchor = displayedMonth.firstDayDate(calendar: calendar)
        self.monthTitle = Self.monthTitleFormatter.string(from: anchor)
    }

    private static func buildWeekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        guard symbols.count == 7 else { return ["日", "一", "二", "三", "四", "五", "六"] }
        let start = max(0, min(6, calendar.firstWeekday - 1))
        return Array(symbols[start...]) + Array(symbols[..<start])
    }

    private static let isoWeekCalendar: Calendar = {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .autoupdatingCurrent
        return cal
    }()

    /// Selected date detail metadata (computed on-demand only for the 1 selected day).
    public var selectedLunarInfo: LunarDateInfo {
        holidayEngine.lunarInfo(for: selectedDate)
    }

    public var selectedHolidayName: String? {
        holidayEngine.holidayName(for: selectedDate, dayKey: selectedDayKey, lunar: selectedLunarInfo)
    }

    public var selectedStatutoryStatus: StatutoryDayStatus {
        holidayEngine.statutoryStatus(for: selectedDayKey)
    }

    public var selectedWeekOfYear: Int {
        Self.isoWeekCalendar.component(.weekOfYear, from: selectedDate)
    }
}
