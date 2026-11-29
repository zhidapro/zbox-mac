import Foundation
import LunarSwift

public struct CalendarEvent: Equatable {
    public enum Kind { case festival, international, solarTerm }
    public let name: String
    public let english: String
    public let kind: Kind
    public func title(english: Bool) -> String { english ? self.english : name }
}

public struct HolidayDay: Decodable {
    public let name: String
    public let date: String
    public let isOffDay: Bool
}

public struct CalendarDay {
    public let date: Date
    public let key: String
    public let day: Int
    public let lunarLabel: String
    public let lunarDescription: String
    public let lunarNumeric: String
    public let zodiac: String
    public let events: [CalendarEvent]
    public let holiday: HolidayDay?
    public let weekend: Bool
}

public struct CalendarCountdown {
    public let date: Date
    public let events: [CalendarEvent]
    public let days: Int
}

/// Civil dates, lunar dates and countdowns all use China Standard Time, regardless of the Mac's zone.
/// Annual holiday overrides are separate from calculable festivals: missing years are never inferred.
public final class CalendarEngine {
    public static let years = 1901...2099
    public static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        value.locale = Locale(identifier: "en_US_POSIX")
        value.firstWeekday = 2
        return value
    }()
    public static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
    public static func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    public static func addingDays(_ count: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: count, to: date)!
    }
    public static func monthStart(_ date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date))!
    }
    public static func supported(_ date: Date) -> Bool { years.contains(calendar.component(.year, from: date)) }
    public static func monthGrid(_ date: Date) -> [Date] {
        let start = monthStart(date)
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        return (0..<42).map { addingDays($0 - offset, to: start) }
    }

    public private(set) var holidayYears: Set<Int> = []
    private var overrides: [String: HolidayDay] = [:]
    private var cache: [String: CalendarDay] = [:]

    public init() throws {
        struct Year: Decodable { let year: Int; let days: [HolidayDay] }
        for year in 2024...2026 {
            guard let url = Bundle.module.url(forResource: String(year), withExtension: "json", subdirectory: "Resources") else { throw CocoaError(.fileReadNoSuchFile) }
            let value = try JSONDecoder().decode(Year.self, from: Data(contentsOf: url))
            guard value.year == year, !value.days.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            holidayYears.insert(year)
            for day in value.days { overrides[day.date] = day }
        }
    }

    func replaceHolidays(_ schedule: HolidaySchedule) {
        overrides = overrides.filter { !$0.key.hasPrefix("\(schedule.year)-") }
        for day in schedule.days { overrides[day.date] = day }
        holidayYears.insert(schedule.year)
        cache.removeAll()
    }

    public func day(_ date: Date) -> CalendarDay {
        let date = Self.calendar.startOfDay(for: date), key = Self.key(date)
        if let cached = cache[key] { return cached }
        let c = Self.calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let lunar = Solar(year: c.year!, month: c.month!, day: c.day!).lunar
        var events = lunar.festivals.map { Self.event($0, kind: .festival) }
        if !lunar.jieQi.isEmpty { events.append(Self.event(lunar.jieQi, kind: .solarTerm)) }
        let fixed: [String: [CalendarEvent]] = [
            "1-1": [Self.event("元旦", kind: .festival)],
            "5-1": [Self.event("劳动节", kind: .festival)],
            "10-1": [Self.event("国庆节", kind: .festival)],
            "2-14": [Self.event("情人节", kind: .international)],
            "4-1": [Self.event("愚人节", kind: .international)],
            "10-31": [Self.event("万圣夜", kind: .international)],
            "11-1": [Self.event("诸圣节", kind: .international)],
            "12-24": [Self.event("平安夜", kind: .international)],
            "12-25": [Self.event("圣诞节", kind: .international)]
        ]
        events += fixed["\(c.month!)-\(c.day!)"] ?? []
        // Selected modern observances; these do not imply days off in China.
        if c.weekday == 1, c.month == 5, (8...14).contains(c.day!) { events.append(Self.event("母亲节（美）", kind: .international)) }
        if c.weekday == 1, c.month == 6, (15...21).contains(c.day!) { events.append(Self.event("父亲节（美）", kind: .international)) }
        if c.weekday == 5, c.month == 11, (22...28).contains(c.day!) { events.append(Self.event("感恩节（美）", kind: .international)) }
        if (3...4).contains(c.month!), date == Self.easter(c.year!) { events.append(Self.event("复活节（西方）", kind: .international)) }
        let result = CalendarDay(date: date, key: key, day: c.day!,
            lunarLabel: lunar.day == 1 ? lunar.monthInChinese + "月" : lunar.dayInChinese,
            lunarDescription: lunar.monthInChinese + "月" + lunar.dayInChinese,
            lunarNumeric: "\(abs(lunar.month))/\(lunar.day)" + (lunar.month < 0 ? " (leap)" : ""),
            zodiac: lunar.yearInGanZhi + "年 · " + lunar.yearShengXiao,
            events: events, holiday: overrides[key], weekend: c.weekday == 1 || c.weekday == 7)
        if cache.count > 1500 { cache.removeAll(keepingCapacity: true) }
        cache[key] = result
        return result
    }

    public func countdown(from today: Date, holidaysOnly: Bool) -> CalendarCountdown? {
        let start = Self.calendar.startOfDay(for: today)
        if holidaysOnly {
            // Never skip a gap in annual coverage to claim a later holiday is the next one.
            for offset in 0...370 {
                let date = Self.addingDays(offset, to: start)
                guard holidayYears.contains(Self.calendar.component(.year, from: date)) else { return nil }
                if let holiday = overrides[Self.key(date)], holiday.isOffDay {
                    return CalendarCountdown(date: date, events: [Self.event(holiday.name, kind: .festival)], days: offset)
                }
            }
        } else {
            for offset in 0...370 {
                let date = Self.addingDays(offset, to: start)
                guard Self.supported(date) else { return nil }
                // Qingming is both a solar term and a festival. Other terms are not festivals.
                let events = day(date).events.filter { $0.kind != .solarTerm || $0.name == "清明" }
                if !events.isEmpty { return CalendarCountdown(date: date, events: events, days: offset) }
            }
        }
        return nil
    }

    // Gregorian ecclesiastical Easter (Meeus/Jones/Butcher), not Orthodox Easter.
    static func easter(_ year: Int) -> Date {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25
        let g = (b - f + 1) / 3, h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451, n = h + l - 7 * m + 114
        return date(year, n / 31, n % 31 + 1)
    }
    static func event(_ name: String, kind: CalendarEvent.Kind) -> CalendarEvent {
        CalendarEvent(name: name, english: translations[name] ?? name, kind: kind)
    }
    private static let translations = [
        "春节": "Spring Festival", "元宵节": "Lantern Festival", "龙头节": "Dragon Head Festival",
        "端午节": "Dragon Boat Festival", "七夕节": "Qixi Festival", "中秋节": "Mid-Autumn Festival",
        "重阳节": "Double Ninth Festival", "腊八节": "Laba Festival", "除夕": "Lunar New Year's Eve",
        "元旦": "New Year's Day", "劳动节": "Labour Day", "国庆节": "National Day", "清明节": "Qingming Festival",
        "国庆节、中秋节": "National Day / Mid-Autumn", "中秋节、国庆节": "Mid-Autumn / National Day",
        "情人节": "Valentine's Day", "愚人节": "April Fools' Day", "万圣夜": "Halloween", "诸圣节": "All Saints' Day",
        "平安夜": "Christmas Eve", "圣诞节": "Christmas", "母亲节（美）": "Mother's Day (US)",
        "父亲节（美）": "Father's Day (US)", "感恩节（美）": "Thanksgiving (US)", "复活节（西方）": "Easter (Western)",
        "小寒": "Minor Cold", "大寒": "Major Cold", "立春": "Start of Spring", "雨水": "Rain Water",
        "惊蛰": "Awakening of Insects", "春分": "Spring Equinox", "清明": "Qingming", "谷雨": "Grain Rain",
        "立夏": "Start of Summer", "小满": "Grain Buds", "芒种": "Grain in Ear", "夏至": "Summer Solstice",
        "小暑": "Minor Heat", "大暑": "Major Heat", "立秋": "Start of Autumn", "处暑": "End of Heat",
        "白露": "White Dew", "秋分": "Autumn Equinox", "寒露": "Cold Dew", "霜降": "Frost's Descent",
        "立冬": "Start of Winter", "小雪": "Minor Snow", "大雪": "Major Snow", "冬至": "Winter Solstice"
    ]
}
