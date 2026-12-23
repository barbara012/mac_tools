import Foundation

/// Lightweight, hashable calendar day identifier (YYYY-MM-DD) for O(1) dictionary lookups.
public struct DayKey: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(date: Date, calendar: Calendar = .autoupdatingCurrent) {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = comps.year ?? 1970
        self.month = comps.month ?? 1
        self.day = comps.day ?? 1
    }

    public static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }

    /// Packed integer key for fast holiday map lookup (MMDD, e.g. 1001).
    @inline(__always)
    public var monthDayCode: Int {
        month * 100 + day
    }
}

/// Lightweight identifier for a displayed month (YYYY-MM).
public struct MonthKey: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(date: Date, calendar: Calendar = .autoupdatingCurrent) {
        let comps = calendar.dateComponents([.year, .month], from: date)
        self.year = comps.year ?? 1970
        self.month = comps.month ?? 1
    }

    public func addingMonths(_ delta: Int) -> MonthKey {
        let total = year * 12 + (month - 1) + delta
        let newYear = Int(floor(Double(total) / 12.0))
        let newMonth = ((total % 12) + 12) % 12 + 1
        return MonthKey(year: newYear, month: newMonth)
    }

    public func firstDayDate(calendar: Calendar = .autoupdatingCurrent) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = 1
        comps.hour = 12 // Noon avoids DST boundary shifts when stepping by days
        return calendar.date(from: comps) ?? Date()
    }

    public static func < (lhs: MonthKey, rhs: MonthKey) -> Bool {
        lhs.year != rhs.year ? lhs.year < rhs.year : lhs.month < rhs.month
    }
}

/// Statutory China holiday marker: rest day (休) or adjusted workday (班).
public enum StatutoryDayStatus: Int, Sendable {
    case normal = 0
    case workday = 1 // 班
    case holiday = 2 // 休

    public var badgeText: String? {
        switch self {
        case .normal: return nil
        case .workday: return "班"
        case .holiday: return "休"
        }
    }
}

/// Precomputed immutable model for one cell in the 42-day calendar grid.
/// Computing this once per month eliminates hundreds of ICU Calendar allocations during SwiftUI redraws.
public struct DayCellModel: Identifiable, Equatable, Sendable {
    public let id: DayKey
    public let date: Date
    public let dayNumber: Int
    public let isCurrentMonth: Bool
    public let isWeekend: Bool
    public let lunarLabel: String
    public let isLunarMonthStart: Bool
    public let holidayName: String?
    public let statutoryStatus: StatutoryDayStatus

    public init(
        id: DayKey,
        date: Date,
        dayNumber: Int,
        isCurrentMonth: Bool,
        isWeekend: Bool,
        lunarLabel: String,
        isLunarMonthStart: Bool,
        holidayName: String?,
        statutoryStatus: StatutoryDayStatus
    ) {
        self.id = id
        self.date = date
        self.dayNumber = dayNumber
        self.isCurrentMonth = isCurrentMonth
        self.isWeekend = isWeekend
        self.lunarLabel = lunarLabel
        self.isLunarMonthStart = isLunarMonthStart
        self.holidayName = holidayName
        self.statutoryStatus = statutoryStatus
    }
}

/// Full lunar date description for the DateDetailView header.
public struct LunarDateInfo: Equatable, Sendable {
    public let ganZhiYear: String
    public let zodiac: String
    public let monthName: String
    public let dayName: String
    public let isLeapMonth: Bool
    public let monthNumber: Int
    public let dayNumber: Int

    public var shortLabel: String {
        dayNumber == 1 ? (isLeapMonth ? "闰\(monthName)" : monthName) : dayName
    }

    public var fullDescription: String {
        let m = isLeapMonth ? "闰\(monthName)" : monthName
        return "\(ganZhiYear)年（\(zodiac)年）\(m)\(dayName)"
    }
}
