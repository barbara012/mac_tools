import Foundation

/// High-performance, thread-safe Chinese lunar calendar & holiday engine.
/// Reuses static Calendar instances and O(1) integer-keyed dictionaries — ZERO per-cell ICU allocation.
public final class LunarHolidayEngine: @unchecked Sendable {
    public static let shared = LunarHolidayEngine()

    private static let chineseCalendar: Calendar = {
        var cal = Calendar(identifier: .chinese)
        cal.locale = Locale(identifier: "zh_CN")
        return cal
    }()

    private static let lunarMonths = [
        "正月", "二月", "三月", "四月", "五月", "六月",
        "七月", "八月", "九月", "十月", "冬月", "腊月"
    ]

    private static let lunarDays = [
        "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
        "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"
    ]

    private static let heavenlyStems = ["甲", "乙", "丙", "丁", "戊", "己", "庚", "辛", "壬", "癸"]
    private static let earthlyBranches = ["子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥"]
    private static let zodiacAnimals = ["鼠", "牛", "虎", "兔", "龙", "蛇", "马", "羊", "猴", "鸡", "狗", "猪"]

    /// Solar holidays keyed by month * 100 + day.
    private static let solarHolidays: [Int: String] = [
        101: "元旦节",
        214: "情人节",
        308: "妇女节",
        401: "愚人节",
        501: "劳动节",
        504: "青年节",
        601: "儿童节",
        701: "建党节",
        801: "建军节",
        910: "教师节",
        1001: "国庆节",
        1031: "万圣节",
        1224: "平安夜",
        1225: "圣诞节"
    ]

    /// Lunar holidays keyed by month * 100 + day (non-leap months).
    private static let lunarHolidays: [Int: String] = [
        101: "春节",
        115: "元宵节",
        202: "龙抬头",
        505: "端午节",
        707: "七夕节",
        715: "中元节",
        815: "中秋节",
        909: "重阳节",
        1208: "腊八节"
    ]

    /// China statutory holiday/workday data: [year: [monthDayCode: StatutoryDayStatus]]
    private let statutoryByYear: [Int: [Int: StatutoryDayStatus]]

    /// Serial lock guarding Calendar(identifier: .chinese) ICU calls for thread safety.
    private let lock = NSLock()

    public init(bundle: Bundle? = nil) {
        self.statutoryByYear = Self.loadStatutoryData(bundle: bundle)
    }

    private static func loadStatutoryData(bundle: Bundle?) -> [Int: [Int: StatutoryDayStatus]] {
        if let bundle, let url = bundle.url(forResource: "china_holidays", withExtension: "json"),
           let parsed = decodeStatutoryData(at: url) {
            return parsed
        }
        if let url = Bundle.main.url(forResource: "china_holidays", withExtension: "json"),
           let parsed = decodeStatutoryData(at: url) {
            return parsed
        }
        #if SWIFT_PACKAGE
        // Only evaluate Bundle.module when running under `swift test` (outside a packaged .app).
        // SwiftPM's generated Bundle.module calls fatalError if the .bundle directory was omitted.
        if let url = Bundle.module.url(forResource: "china_holidays", withExtension: "json"),
           let parsed = decodeStatutoryData(at: url) {
            return parsed
        }
        #endif
        return [:]
    }

    private static func decodeStatutoryData(at url: URL) -> [Int: [Int: StatutoryDayStatus]]? {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [String: Int]].self, from: data) else {
            return nil
        }
        var parsed: [Int: [Int: StatutoryDayStatus]] = [:]
        for (yearStr, entries) in raw {
            guard let year = Int(yearStr) else { continue }
            var yearMap: [Int: StatutoryDayStatus] = [:]
            yearMap.reserveCapacity(entries.count)
            for (mmddStr, code) in entries {
                if let mmdd = Int(mmddStr), let status = StatutoryDayStatus(rawValue: code) {
                    yearMap[mmdd] = status
                }
            }
            parsed[year] = yearMap
        }
        return parsed
    }

    /// Computes full lunar information for `date` in a single ICU lookup.
    public func lunarInfo(for date: Date) -> LunarDateInfo {
        lock.lock()
        var cal = Self.chineseCalendar
        cal.timeZone = .autoupdatingCurrent
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        lock.unlock()

        let cycleYear = max(1, comps.year ?? 1) // 1..60 in sexagenary cycle
        let stem = Self.heavenlyStems[(cycleYear - 1) % 10]
        let branch = Self.earthlyBranches[(cycleYear - 1) % 12]
        let zodiac = Self.zodiacAnimals[(cycleYear - 1) % 12]

        let monthNum = min(max(comps.month ?? 1, 1), 12)
        let dayNum = min(max(comps.day ?? 1, 1), 30)
        let isLeap = comps.isLeapMonth ?? false

        return LunarDateInfo(
            ganZhiYear: "\(stem)\(branch)",
            zodiac: zodiac,
            monthName: Self.lunarMonths[monthNum - 1],
            dayName: Self.lunarDays[dayNum - 1],
            isLeapMonth: isLeap,
            monthNumber: monthNum,
            dayNumber: dayNum
        )
    }

    /// Returns holiday name (checking Qingming, Lunar Eve, Lunar festivals, Solar festivals).
    public func holidayName(for date: Date, dayKey: DayKey, lunar: LunarDateInfo) -> String? {
        // Check Lunar New Year's Eve (除夕): next day is Lunar Jan 1
        if !lunar.isLeapMonth && lunar.monthNumber == 12 && lunar.dayNumber >= 29 {
            let nextDay = date.addingTimeInterval(86_400)
            let nextLunar = lunarInfo(for: nextDay)
            if !nextLunar.isLeapMonth && nextLunar.monthNumber == 1 && nextLunar.dayNumber == 1 {
                return "除夕"
            }
        }

        // Lunar festivals (non-leap)
        if !lunar.isLeapMonth {
            if let lunarFest = Self.lunarHolidays[lunar.monthNumber * 100 + lunar.dayNumber] {
                return lunarFest
            }
        }

        // Qingming Festival (清明): exact solar-term approximation for 1900-2099
        if dayKey.month == 4 && dayKey.day == Self.qingmingDay(forYear: dayKey.year) {
            return "清明节"
        }

        // Solar festivals
        if let solarFest = Self.solarHolidays[dayKey.monthDayCode] {
            return solarFest
        }

        return nil
    }

    /// Returns China statutory holiday/workday badge (休 / 班) in O(1).
    public func statutoryStatus(for dayKey: DayKey) -> StatutoryDayStatus {
        statutoryByYear[dayKey.year]?[dayKey.monthDayCode] ?? .normal
    }

    /// Computes Qingming day in April (typically Apr 4 or Apr 5).
    private static func qingmingDay(forYear year: Int) -> Int {
        let y = year % 100
        let c = year >= 2000 ? 4.81 : 5.59
        return Int(Double(y) * 0.2422 + c) - (y / 4)
    }
}
