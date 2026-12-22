import Foundation

public enum HabitError: LocalizedError {
    case invalid(String), storage(String)
    public var errorDescription: String? { switch self { case .invalid(let s), .storage(let s): return s } }
}
public struct HabitGroup: Codable, Identifiable, Equatable {
    public var id: String, name: String
    public init(id: String = UUID().uuidString, name: String) { self.id = id; self.name = name }
    public static let defaults = [HabitGroup(id: "health", name: "身心健康"), HabitGroup(id: "growth", name: "学习成长"), HabitGroup(id: "life", name: "生活日常")]
}
public struct HabitReminderWindow: Codable, Equatable {
    public var start: String, end: String, minutes: Int
    public init(start: String = "09:00", end: String = "18:00", minutes: Int = 60) { self.start = start; self.end = end; self.minutes = minutes }
}
public struct Habit: Codable, Identifiable, Equatable {
    public var id = UUID().uuidString, name = "", kind = "water", group = "health"
    public var frequency = "daily", weekdays = [1, 2, 3, 4, 5], interval = 2, weeklyDays = 3
    public var startDay = HabitCalendar.day(Date()), duration = 0
    public var goal = "amount", target = 2000.0, increment = 250.0, unit = "ml"
    public var reminderMode = "times", windowStart = "09:00", windowEnd = "18:00", windowMinutes = 60
    public var windows: [HabitReminderWindow]?
    public var times = ["08:30", "10:30", "14:30", "16:30"], note = ""
    public var paused = false, archived = false, revision = 1
    public var effectiveAt = Date.distantPast
    public init() {}
    public var reminderWindows: [HabitReminderWindow] { windows ?? [HabitReminderWindow(start: windowStart, end: windowEnd, minutes: windowMinutes)] }
    public func sharesProgress(with other: Habit) -> Bool {
        id == other.id && kind == other.kind && goal == other.goal && (goal == "each" || unit == other.unit)
    }
    public func intervalTimes() throws -> [String] {
        let ranges = reminderWindows
        guard !ranges.isEmpty, ranges.count <= 48 else { throw HabitError.invalid("请至少添加一个时间段，每天最多48个提醒时间。 / Add a time window; up to 48 reminder times per day.") }
        for (index, range) in ranges.enumerated() {
            guard HabitCalendar.validTime(range.start), HabitCalendar.validTime(range.end), range.start < range.end, (15...720).contains(range.minutes) else {
                throw HabitError.invalid("时间段\(index+1)：结束须晚于开始，间隔为15–720分钟，不支持跨日。 / Window \(index+1): end must follow start on the same day; interval must be 15–720 minutes.")
            }
        }
        let sorted = ranges.sorted { $0.start < $1.start }
        for (previous, next) in zip(sorted, sorted.dropFirst()) where previous.end > next.start {
            throw HabitError.invalid("时间段 \(previous.start)–\(previous.end) 与 \(next.start)–\(next.end) 重叠，请调整。 / These time windows overlap. Adjust their start or end times.")
        }
        func minute(_ time: String) -> Int { let parts = time.split(separator: ":").compactMap { Int($0) }; return parts[0]*60+parts[1] }
        let values = Array(Set(sorted.flatMap { range in
            stride(from: minute(range.start), through: minute(range.end), by: range.minutes).map { String(format: "%02d:%02d", $0/60, $0%60) }
        })).sorted()
        guard values.count <= 48 else { throw HabitError.invalid("每天最多48个提醒时间，请增大间隔或缩短时间段。 / Up to 48 reminder times per day. Increase intervals or shorten windows.") }
        return values
    }
    public func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 40,
              ["water", "stand", "run", "meditate", "book", "words"].contains(kind),
              ["daily", "weekdays", "days", "weekly", "interval"].contains(frequency),
              ["times", "interval"].contains(reminderMode), HabitCalendar.validTime(windowStart), HabitCalendar.validTime(windowEnd), (15...720).contains(windowMinutes),
              !id.isEmpty, id.count <= 64, !group.isEmpty, group.count <= 64,
              ["amount", "each"].contains(goal), target.isFinite, increment.isFinite,
              target > 0, target <= 100000, increment > 0, increment <= 100000,
              !unit.isEmpty, unit.count <= 8, note.count <= 160,
              (1...365).contains(interval), (1...7).contains(weeklyDays),
              weekdays.allSatisfy({ (1...7).contains($0) }), frequency != "days" || !weekdays.isEmpty,
              duration >= 0, duration <= 36600, HabitCalendar.date(startDay) != nil,
              !times.isEmpty, times.count <= 48, Set(times).count == times.count, times.allSatisfy(HabitCalendar.validTime) else {
            throw HabitError.invalid("请检查习惯名称、目标、重复规则和提醒时间。 / Check the habit name, goal, repeat rule and times.")
        }
        if reminderMode == "interval" { _ = try intervalTimes() }
    }
    public func scheduled(on day: String, calendar: Calendar = .current) -> Bool {
        guard !paused, !archived, day >= startDay, let date = HabitCalendar.date(day, calendar: calendar),
              let start = HabitCalendar.date(startDay, calendar: calendar) else { return false }
        let offset = calendar.dateComponents([.day], from: start, to: date).day ?? 0
        guard duration == 0 || offset < duration else { return false }
        let weekday = calendar.component(.weekday, from: date)
        switch frequency {
        case "weekdays": return weekday != 1 && weekday != 7
        case "days": return weekdays.contains(weekday)
        case "interval": return offset % interval == 0
        default: return true
        }
    }
}
public enum HabitCalendar {
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    public static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        let pieces = day.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3, (1...12).contains(pieces[1]), (1...31).contains(pieces[2]),
              let date = calendar.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2])), Self.day(date, calendar: calendar) == day else { return nil }
        return date
    }
    public static func validTime(_ time: String) -> Bool { time.range(of: "^([01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil }
    public static func adding(_ count: Int, to day: String, calendar: Calendar = .current) -> String {
        Self.day(calendar.date(byAdding: .day, value: count, to: date(day, calendar: calendar)!)!, calendar: calendar)
    }
    public static func instant(day: String, time: String, calendar: Calendar = .current) -> Date? {
        guard let date = date(day, calendar: calendar), validTime(time) else { return nil }
        let hm = time.split(separator: ":").compactMap { Int($0) }
        // The first occurrence in a repeated hour; nonexistent local times advance to the next valid time.
        return calendar.nextDate(after: date.addingTimeInterval(-1), matching: DateComponents(hour: hm[0], minute: hm[1], second: 0), matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
    }
    public static func days(from: String, through: String, calendar: Calendar = .current) -> [String] {
        guard date(from, calendar: calendar) != nil, date(through, calendar: calendar) != nil, from <= through else { return [] }
        var result: [String] = [], day = from
        while day <= through, result.count < 3661 { result.append(day); day = adding(1, to: day, calendar: calendar) }
        return result
    }
}
public struct HabitOccurrence: Codable, Identifiable, Equatable {
    public var id: String, habit: Habit, day: String, time: String, zone: String
    public var scheduledAt: Date, nextAt: Date
    public var status = "pending", amount = 0.0, note = "", snoozes = 0
    public var firstShownAt: Date?, lastShownAt: Date?, completedAt: Date?
    public init(habit: Habit, day: String, time: String, at: Date, zone: String) {
        self.habit = habit; self.day = day; self.time = time; self.zone = zone
        id = "\(habit.id):\(habit.revision):\(day):\(time)"; scheduledAt = at; nextAt = at
    }
    public func state(now: Date) -> String { status == "pending" && nextAt < now ? "expired" : status }
    public var needsDelivery: Bool { status == "pending" && (lastShownAt == nil || nextAt > lastShownAt!) }
}
public struct HabitStatistics: Equatable {
    public var reminders = 0, completed = 0, ignored = 0, snoozed = 0
    public init(_ occurrences: [HabitOccurrence]) {
        for o in occurrences { if o.firstShownAt != nil { reminders += 1 }; if o.status == "completed" { completed += 1 }; if o.status == "ignored" { ignored += 1 }; snoozed += o.snoozes }
    }

    public static func currentStreak(for habit: Habit, metDays: Set<String>, today: String, calendar: Calendar) -> Int {
        guard !metDays.isEmpty else { return 0 }
        var schedule = habit
        schedule.paused = false
        schedule.archived = false
        var day = metDays.contains(today) ? today : HabitCalendar.adding(-1, to: today, calendar: calendar)
        var count = 0
        for _ in 0..<3661 {
            guard day >= schedule.startDay else { break }
            if schedule.scheduled(on: day, calendar: calendar) {
                guard metDays.contains(day) else { break }
                count += 1
            }
            day = HabitCalendar.adding(-1, to: day, calendar: calendar)
        }
        return count
    }
}
public struct HabitPreferences {
    public var background: Bool, quiet: Bool, quietStart: String, quietEnd: String, sound: Bool, closeReminder: Bool
    public var soundName: String
    public init(_ values: [String: String]) {
        background = values["backgroundReminders"] == "true"; quiet = values["quietEnabled"] != "false"
        quietStart = HabitCalendar.validTime(values["quietStart"] ?? "") ? values["quietStart"]! : "22:00"
        quietEnd = HabitCalendar.validTime(values["quietEnd"] ?? "") ? values["quietEnd"]! : "08:00"
        sound = values["sound"] != "false"; closeReminder = values["closeReminder"] == "true"
        soundName = ["Glass", "Ping", "Pop", "Bottle"].contains(values["soundName"] ?? "") ? values["soundName"]! : "Glass"
    }
    public func isQuiet(_ now: Date, calendar: Calendar = .current) -> Bool {
        guard quiet else { return false }; let time = String(format: "%02d:%02d", calendar.component(.hour, from: now), calendar.component(.minute, from: now))
        return quietStart <= quietEnd ? time >= quietStart && time < quietEnd : time >= quietStart || time < quietEnd
    }
}
